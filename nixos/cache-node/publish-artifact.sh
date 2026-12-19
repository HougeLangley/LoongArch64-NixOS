#!/usr/bin/env bash
# 自定义产物通用发布：把 chromium / 内核 / electron / DSH 等「非 unstable 队列包」的
# store 路径签名写入 stable / unstable 文件缓存并同步到 VPS。
#
# 背景：本脚本把此前的 ch82-publish.sh（chromium 双缓存发布）与 publish-kernel-demo.sh
# （内核签名发布）的做法通用化：产物构建成功后，一条命令完成「签名 → 写缓存 → 同步 VPS →
# 公网 narinfo 验证」。unstable 队列包（nixpkgs loong-master）仍走 unstable-build/run.py，
# 本脚本只管仓库/专项卡构建出的自定义产物。
#
# 用法：
#   publish-artifact.sh [--cache stable|unstable|both] [--bw KBPS] [--dry-run] [--no-verify]
#                       [--eval-inputs-only] [--closure PATH]... PATH...
#   publish-artifact.sh --cache both --paths-file /root/paths.txt
#
# 参数：
#   --cache        目标缓存：stable（/srv/http/cache）、unstable（/srv/http/cache-unstable）、
#                  both（默认，先 stable 后 unstable——chromium 先例）
#   --bw           rsync 限速 KB/s（默认 450；VPS 入站带宽实测 ~0.4–0.5 MB/s，docs/13 §13.4）
#   --paths-file   从文件读路径清单（一行一个 store 路径，# 开头为注释）
#   --dry-run      只做校验并打印执行计划，不签名、不同步、**不记台账**（测试/演练用）
#   --eval-inputs-only  只发布闭包内派生的固定输出输入（求值输入）到稳定缓存并校验
#   --list-eval-inputs  只列出求值输入路径（供 publish.sh 接进 nix copy），不签名/不同步
#   --closure PATH 指定求值输入收集的闭包 toplevel（可重复；不传时用位置参数路径）
#   --no-verify    跳过发布后的公网 narinfo 验证（离线演练用）
#   --keep-until   YYYY-MM-DD 或 never（默认 never=长期保留；给临时性产物一个到期日，
#                  到期后才会被保留演练列为「可议回收」——不开启手工产物删除）
#   --version      源码版本号（默认从 store 路径名解析：取最后一个以数字开头的 `-` 段）
#   PATH...        要发布的 store 路径（/nix/store/<hash>-<name>，可为 result 符号链接）
#
# 台账：完整成功后往 $UNSTABLE_BASE/manual.jsonl（默认 /srv/unstable-build/manual.jsonl）
# 追加一条手工发布记录（路径/版本/字节/时间/keep_until），retention.py --report 据此把手工产物
# 纳入保留视野。dry-run 与失败不写。
#
# 注意（内核等多输出包）：nix copy 只带给定路径的运行时闭包，modules/dev 等非运行时引用
# 的输出必须显式逐个列出（见 publish-kernel-demo.sh 的教训）。
#
# 前置：在持有签名私钥的机器上运行（正常为笔记本 192.168.50.244；两个私钥均 0600）。
# 环境变量覆盖（测试用）：STABLE_CACHE / UNSTABLE_CACHE / STABLE_KEY / UNSTABLE_KEY /
#   VPS / STABLE_VPS_DIR / UNSTABLE_VPS_DIR / STABLE_URL / UNSTABLE_URL /
#   UNSTABLE_MAX_BYTES / UNSTABLE_FORCE=1（超配额强制）/ PUBLISH_ARTIFACT_NO_NOTIFY=1（关告警钩子）
set -euo pipefail

STABLE_CACHE=${STABLE_CACHE:-/srv/loongarch64nix-cache}
UNSTABLE_CACHE=${UNSTABLE_CACHE:-/srv/loongarch64nix-cache-unstable}
STABLE_KEY=${STABLE_KEY:-/etc/nix/loongarch64nix.secret}
UNSTABLE_KEY=${UNSTABLE_KEY:-/etc/nix/loongarch64nix-unstable.secret}
STABLE_KEYNAME=${STABLE_KEYNAME:-loongarch64nix-cache-1}
UNSTABLE_KEYNAME=${UNSTABLE_KEYNAME:-loongarch64nix-unstable-cache-1}
VPS=${VPS:-root@43.132.149.98}
STABLE_VPS_DIR=${STABLE_VPS_DIR:-/srv/http/cache/}
UNSTABLE_VPS_DIR=${UNSTABLE_VPS_DIR:-/srv/http/cache-unstable/}
STABLE_URL=${STABLE_URL:-https://loongarch64nix.homebrewloongarch64.site/cache}
UNSTABLE_URL=${UNSTABLE_URL:-https://loongarch64nix.homebrewloongarch64.site/cache-unstable}
UNSTABLE_MAX_BYTES=${UNSTABLE_MAX_BYTES:-21474836480}   # 20 GiB 配额（纪律）
STORE_PREFIX=${STORE_PREFIX:-/nix/store}   # store 前缀校验（夹具测试可覆盖；真实运行勿改）
BW=450
TARGET=both
DO_VERIFY=1
DRY_RUN=0
EVAL_INPUTS_ONLY=0
LIST_EVAL_INPUTS=0
PATHS_FILE=""
KEEP_UNTIL=never
VERSION_OVERRIDE=""
MANUAL_LEDGER=${MANUAL_LEDGER:-${UNSTABLE_BASE:-/srv/unstable-build}/manual.jsonl}
declare -a CLOSURE_ROOTS=()

# 拒绝名单（docs/13「公网缓存不得包含带个人凭证的产物」一节）：分发服务器的两套公网缓存不得包含
# 带个人凭证的产物。名单里的 store 路径一律拒绝发布；按路径的 32 位哈希比对（narinfo 文件名就是它）。
# 三处发布脚本（cache-node/publish-artifact.sh、cache-node/publish.sh、unstable-build/publish.sh）各带一份同样的名单，
# test-publish-artifact.sh 会校验三份一致；增删条目三处同改。名单里只有路径，不写任何凭证值。
PUBLISH_DENY=(
  # 带 Google 凭证的 chromium 158（2026-12-11 Human 决定：只在台式机编译维护，永不发布到分发服务器）
  "/nix/store/qf3px2hywhi0gdfldvljwpdz1ssby134-chromium-unwrapped-158.0.8127.107"
  "/nix/store/rzvfq9fz63jkcxp80k9mvj83vnyfqg4v-chromium-unwrapped-158.0.8127.107-sandbox"
)

log() { echo "[$(date -u +%FT%TZ)] $*"; }

# 收集闭包内派生的 inputDrvs 中固定输出（outputHash 类）派生的已实现输出。
# 保守口径：收集闭包内派生直接 inputDrvs 里的固定输出输入（运行时闭包已有的也保留去重）。
collect_eval_inputs() {
  python3 - "$STORE_PREFIX" "$@" <<'PY'
import json, os, subprocess, sys

store = sys.argv[1].rstrip("/")
roots = sys.argv[2:]

def run(args):
    try:
        p = subprocess.run(args, text=True, capture_output=True)
    except FileNotFoundError:
        return None
    if p.returncode != 0:
        return None
    return p.stdout

def full(p):
    if not isinstance(p, str):
        return p
    return p if p.startswith(store + "/") else store + "/" + p

if not roots:
    sys.exit(0)
paths = set()
for root in roots:
    out = run(["nix-store", "-qR", root])
    if out is None:
        continue
    for line in out.splitlines():
        line = line.strip()
        if line.startswith(store + "/") and not line.endswith(".drv"):
            paths.add(line)

drvs = set()
plist = sorted(paths)
for i in range(0, len(plist), 100):
    out = run(["nix-store", "-q", "--deriver", *plist[i:i + 100]])
    if out is None:
        continue
    for line in out.splitlines():
        line = line.strip()
        if line.startswith(store + "/") and line.endswith(".drv"):
            drvs.add(line)

def show(ds):
    result = {}
    ds = sorted({full(d) for d in ds if os.path.exists(full(d))})
    for i in range(0, len(ds), 100):
        out = run(["nix", "derivation", "show", *ds[i:i + 100]])
        if not out:
            continue
        try:
            data = json.loads(out)
        except Exception:
            continue
        if not isinstance(data, dict):
            continue
        items = data.get("derivations") if isinstance(data.get("derivations"), dict) else data
        for k, v in items.items():
            if not isinstance(v, dict):
                continue
            outputs = v.get("outputs") or {}
            for o in outputs.values():
                if isinstance(o, dict) and isinstance(o.get("path"), str):
                    o["path"] = full(o["path"])
            result[full(k)] = v
    return result

closure_derivs = show(drvs)
input_drvs = set()
for d in closure_derivs.values():
    if isinstance(d, dict):
        input_drvs.update(full(k) for k in (d.get("inputDrvs") or {}).keys())
        input_drvs.update(full(k) for k in ((d.get("inputs") or {}).get("drvs") or {}).keys())
input_derivs = show(input_drvs)
found = set()
for drv, d in input_derivs.items():
    if not isinstance(d, dict):
        continue
    env = d.get("env") or {}
    outputs = d.get("outputs") or {}
    fixed = "outputHash" in env or "outputHashAlgo" in env or any(
        isinstance(o, dict) and ("hash" in o or "hashAlgo" in o) for o in outputs.values()
    )
    if not fixed:
        continue
    for o in outputs.values():
        p = o.get("path") if isinstance(o, dict) else o
        p = full(p)
        if isinstance(p, str) and p.startswith(store + "/") and not p.endswith(".drv") and os.path.exists(p):
            found.add(p)
    # 固定输出派生在新版 Nix 的 JSON 里可能只给 hash、不给 path；用已实现输出查询补齐。
    out = run(["nix-store", "-q", "--outputs", drv])
    if out:
        for line in out.splitlines():
            p = full(line.strip())
            if p.startswith(store + "/") and not p.endswith(".drv") and os.path.exists(p):
                found.add(p)
for p in sorted(found):
    print(p)
PY
}

# 失败告警钩子：复用统一入口，只用脚本旁 unstable-build/ 里那份（仓库目录运行时必在；
# 不再找 /srv 下的旧副本；找不到就明确报错并以非零退出，不静默跳过，
# 调用点对返回值做了保护，绝不因告警失败而掩盖原始错误）
notify() { # notify <错误首行> <退出码>
  [ "${PUBLISH_ARTIFACT_NO_NOTIFY:-0}" = "1" ] && return 0
  local nf
  nf="$(dirname "$(readlink -f "$0")")/../unstable-build/notify-failure.sh"
  if [ ! -x "$nf" ]; then
    log "告警脚本不存在：$nf（请从仓库目录运行本脚本，使脚本旁的 unstable-build/ 目录可见）"
    return 1
  fi
  UNSTABLE_BASE=${UNSTABLE_BASE:-/srv/unstable-build} "$nf" --stage publish --pkg publish-artifact \
    --error "$1" --exit "$2" || true
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --cache) TARGET="${2:-}"; shift 2 ;;
    --bw) BW="${2:-}"; shift 2 ;;
    --paths-file) PATHS_FILE="${2:-}"; shift 2 ;;
    --dry-run) DRY_RUN=1; shift ;;
    --eval-inputs-only) EVAL_INPUTS_ONLY=1; shift ;;
    --list-eval-inputs) LIST_EVAL_INPUTS=1; shift ;;
    --closure) CLOSURE_ROOTS+=("${2:?--closure 需要 store 路径}"); shift 2 ;;
    --no-verify) DO_VERIFY=0; shift ;;
    --keep-until) KEEP_UNTIL="${2:-}"; shift 2 ;;
    --version) VERSION_OVERRIDE="${2:-}"; shift 2 ;;
    -h|--help) sed -n '2,40p' "$0"; exit 0 ;;
    --*) echo "未知参数：$1" >&2; exit 2 ;;
    *) break ;;
  esac
done

case "$TARGET" in stable|unstable|both) ;; *) echo "--cache 只接受 stable|unstable|both：$TARGET" >&2; exit 2 ;; esac
[[ "$BW" =~ ^[0-9]+$ ]] || { echo "--bw 必须是整数 KB/s：$BW" >&2; exit 2; }
# keep-until：never 或 YYYY-MM-DD（简单形态校验，不验证日期是否真实存在）
if [ "$KEEP_UNTIL" != "never" ]; then
  [[ "$KEEP_UNTIL" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || { echo "--keep-until 只接受 never 或 YYYY-MM-DD：$KEEP_UNTIL" >&2; exit 2; }
fi

# 收集路径清单（位置参数 + --paths-file），解引用符号链接，去重
declare -a RAW_PATHS=("$@")
if [ -n "$PATHS_FILE" ]; then
  [ -r "$PATHS_FILE" ] || { echo "paths-file 不可读：$PATHS_FILE" >&2; exit 2; }
  while IFS= read -r line; do
    line="${line%%#*}"; line="$(echo "$line" | xargs)"
    [ -n "$line" ] && RAW_PATHS+=("$line")
  done < "$PATHS_FILE"
fi
[ "${#RAW_PATHS[@]}" -gt 0 ] || [ "${#CLOSURE_ROOTS[@]}" -gt 0 ] || { echo "没有要发布的路径（PATH... 或 --paths-file）" >&2; exit 2; }

declare -a PATHS=()
declare -A SEEN=()
for p in "${RAW_PATHS[@]}"; do
  rp=$(readlink -f "$p")
  case "$rp" in
    "$STORE_PREFIX"/*) ;;
    *) echo "不是 store 路径：$p（解析后 $rp，期望前缀 $STORE_PREFIX）" >&2; exit 2 ;;
  esac
  if [ "$DRY_RUN" = "0" ]; then
    [ -e "$rp" ] || { echo "路径不存在于本机 store：$rp" >&2; exit 2; }
  fi
  [ -n "${SEEN[$rp]:-}" ] || { SEEN[$rp]=1; PATHS+=("$rp"); }
done


# 拒绝名单：按路径发布的在这里逐个比对（dry-run 也查，便于演练）；命中就以退出码 2 中止，不签名不同步
deny_hit=""
for p in "${PATHS[@]}"; do
  h=$(basename "$p"); h=${h:0:32}
  for d in "${PUBLISH_DENY[@]}"; do
    [ "$h" = "$(basename "$d" | cut -c1-32)" ] && deny_hit="$p"
  done
done
[ -z "$deny_hit" ] || { echo "拒绝发布：$deny_hit 在拒绝名单里——带个人凭证的产物不得发布到公网缓存（docs/13）；从发布清单里去掉它" >&2; exit 2; }

# 求值输入：闭包内派生的固定输出 inputDrvs（如 IFD 引用的 fetchgit 源码）。
declare -a EVAL_ROOTS=()
if [ "${#CLOSURE_ROOTS[@]}" -gt 0 ]; then
  EVAL_ROOTS=("${CLOSURE_ROOTS[@]}")
else
  EVAL_ROOTS=("${PATHS[@]}")
fi
declare -a EVAL_INPUTS=()
if [ "${#EVAL_ROOTS[@]}" -gt 0 ]; then
  mapfile -t EVAL_INPUTS < <(collect_eval_inputs "${EVAL_ROOTS[@]}" | sed '/^[[:space:]]*$/d')
fi

for p in "${EVAL_INPUTS[@]}"; do
  h=$(basename "$p"); h=${h:0:32}
  for d in "${PUBLISH_DENY[@]}"; do
    [ "$h" = "$(basename "$d" | cut -c1-32)" ] && {
      echo "拒绝发布：求值输入 $p 在拒绝名单里——带个人凭证的产物不得发布到公网缓存（docs/13）" >&2
      exit 2
    }
  done
done

if [ "$LIST_EVAL_INPUTS" = 1 ]; then
  [ "${#EVAL_INPUTS[@]}" -gt 0 ] && printf '%s\n' "${EVAL_INPUTS[@]}"
  exit 0
fi

declare -a RUNTIME_PATHS=("${PATHS[@]}")
declare -a STABLE_PATHS=()
declare -a UNSTABLE_PATHS=("${PATHS[@]}")
if [ "$EVAL_INPUTS_ONLY" = 1 ]; then
  if [ "${#EVAL_INPUTS[@]}" -eq 0 ]; then
    log "没有需要单独发布的求值输入（固定输出 inputDrvs）"
    exit 0
  fi
  if [ "$TARGET" = unstable ]; then
    log "提示：--eval-inputs-only 只写稳定缓存（求值输入属于稳定侧），忽略 unstable 目标"
  fi
  TARGET=stable
  RUNTIME_PATHS=()
  PATHS=("${EVAL_INPUTS[@]}")
  STABLE_PATHS=("${EVAL_INPUTS[@]}")
else
  STABLE_PATHS=("${PATHS[@]}" "${EVAL_INPUTS[@]}")
fi
if [ "$EVAL_INPUTS_ONLY" = 0 ] && [ "${#PATHS[@]}" -eq 0 ]; then
  echo "没有要发布的运行时路径（PATH... 或 --paths-file）" >&2; exit 2
fi

log "发布计划：目标=$TARGET 运行时路径数=${#RUNTIME_PATHS[@]} 求值输入数=${#EVAL_INPUTS[@]} bwlimit=${BW}KB/s dry_run=$DRY_RUN"
for p in "${PATHS[@]}"; do log "  路径: $p"; done
for p in "${EVAL_INPUTS[@]}"; do log "  求值输入: $p"; done

# 单条缓存的发布腿：sign_leg <stable|unstable> <路径...>
sign_leg() {
  local leg="$1"
  shift
  local -a copy_paths=("$@")
  local cache key keyname vpsdir url
  case "$leg" in
    stable)   cache="$STABLE_CACHE";   key="$STABLE_KEY";   keyname="$STABLE_KEYNAME";   vpsdir="$STABLE_VPS_DIR";   url="$STABLE_URL" ;;
    unstable) cache="$UNSTABLE_CACHE"; key="$UNSTABLE_KEY"; keyname="$UNSTABLE_KEYNAME"; vpsdir="$UNSTABLE_VPS_DIR"; url="$UNSTABLE_URL" ;;
  esac

  if [ "$DRY_RUN" = "0" ]; then
    [ -s "$key" ] || { log "[$leg] 缺少签名私钥 $key"; return 11; }
    [ -d "$cache" ] || { log "[$leg] 缓存目录不存在：$cache"; return 12; }
    [ -f "$cache/nix-cache-info" ] || { log "[$leg] 缓存目录缺 nix-cache-info：$cache"; return 12; }
  fi

  log "[$leg] ① 签名写入 $cache（key=$keyname，${#copy_paths[@]} 个路径：运行时+求值输入）"
  if [ "$DRY_RUN" = "0" ]; then
    nix copy --to "file://$cache?compression=zstd&compression-level=5&secret-key=$key" "${copy_paths[@]}"
    find "$cache" ! -perm -o=r -exec chmod a+r {} +
  else
    log "[$leg]   (dry-run) nix copy --to file://$cache?…&secret-key=$key ${copy_paths[*]}"
  fi

  # 配额闸门：unstable 20 GiB（签名后、同步前检查，超限拒绝发布）
  if [ "$leg" = "unstable" ] && [ "$DRY_RUN" = "0" ]; then
    local bytes
    bytes=$(du -sb "$cache" | cut -f1)
    log "[$leg] 缓存容量：$((bytes/1024/1024)) MiB / 上限 $((UNSTABLE_MAX_BYTES/1024/1024)) MiB"
    if [ "$bytes" -gt "$UNSTABLE_MAX_BYTES" ] && [ "${UNSTABLE_FORCE:-0}" != "1" ]; then
      log "[$leg] 超出 20G 配额，拒绝同步；先跑 retention.py 或设 UNSTABLE_FORCE=1"
      return 13
    fi
  fi

  log "[$leg] ② rsync → $VPS:$vpsdir（bwlimit ${BW}KB/s，只增不删；先数据后索引）"
  if [ "$DRY_RUN" = "0" ]; then
    # 顺序纪律：先推 nar/ 数据文件，再推 narinfo 索引——消除「索引在、数据不在」的窗口
    # （客户端先拿到 narinfo 却拉不到 nar 会报下载失败；先 nar 后 narinfo 则最坏只是索引晚到几秒）。
    if [ -d "$cache/nar" ]; then
      rsync -aW --partial --bwlimit="$BW" "$cache/nar/" "$VPS:${vpsdir}nar/"
    fi
    rsync -aW --partial --bwlimit="$BW" --exclude 'nar/' "$cache/" "$VPS:$vpsdir"
  else
    log "[$leg]   (dry-run) rsync ① $cache/nar/ → $VPS:${vpsdir}nar/  ② --exclude nar/ $cache/ → $VPS:$vpsdir"
  fi

  # ③ 公网验证：每个顶层路径的 narinfo 必须 HTTP 200 且带本缓存密钥的签名行
  if [ "$DO_VERIFY" = "1" ]; then
    local h rc body
    for p in "${copy_paths[@]}"; do
      h=$(basename "$p" | cut -d- -f1)
      if [ "$DRY_RUN" = "1" ]; then
        log "[$leg]   (dry-run) curl $url/$h.narinfo 期望 200 + Sig: $keyname"
        continue
      fi
      rc=$(curl -sS -o /tmp/pubart-narinfo.$$ -w '%{http_code}' --max-time 30 "$url/$h.narinfo" || true)
      if [ "$rc" != "200" ]; then
        rm -f /tmp/pubart-narinfo.$$
        log "[$leg] 验证失败：$url/$h.narinfo HTTP $rc（rsync 大文件可能仍在途中，可稍后重跑本脚本只验证）"
        return 14
      fi
      body=$(cat /tmp/pubart-narinfo.$$); rm -f /tmp/pubart-narinfo.$$
      echo "$body" | grep -q "^Sig: $keyname:" || { log "[$leg] 验证失败：$h.narinfo 缺少 $keyname 签名行"; return 14; }
      log "[$leg]   ✓ $h.narinfo HTTP 200，签名 $keyname"
    done
  fi
  log "[$leg] 完成：$(ls "$cache"/*.narinfo 2>/dev/null | wc -l) narinfo"
  return 0
}

rc=0
case "$TARGET" in
  stable)   sign_leg stable "${STABLE_PATHS[@]}" || rc=$? ;;
  unstable) sign_leg unstable "${UNSTABLE_PATHS[@]}" || rc=$? ;;
  both)     sign_leg stable "${STABLE_PATHS[@]}" || rc=$?
            if [ "$rc" = "0" ]; then sign_leg unstable "${UNSTABLE_PATHS[@]}" || rc=$?; else log "stable 腿失败（rc=$rc），跳过 unstable 腿"; fi ;;
esac

if [ "$rc" != "0" ]; then
  log "发布失败：rc=$rc"
  notify "publish-artifact 目标=$TARGET 路径数=${#PATHS[@]} 失败" "$rc" \
    || log "告警未能发出（不影响原发布错误：仍按 rc=$rc 退出）"
  exit "$rc"
fi

# 手工产物台账：完整成功后追加一条记录；dry-run/失败不写
if [ "$DRY_RUN" = "0" ]; then
  python3 - "$MANUAL_LEDGER" "$TARGET" "$KEEP_UNTIL" "$VERSION_OVERRIDE" "$STABLE_CACHE" "$UNSTABLE_CACHE" "${PATHS[@]}" <<'PY'
import json, os, re, sys, datetime
ledger, target, keep_until, ver_override, stable_cache, unstable_cache = sys.argv[1:7]
paths = sys.argv[7:]
def parse_ver(p):
    name = os.path.basename(p).split("-", 1)[1] if "-" in os.path.basename(p) else os.path.basename(p)
    parts = name.split("-")
    for i in range(len(parts) - 1, -1, -1):
        if re.match(r"^\d", parts[i]):
            return "-".join(parts[i:])
    return ""
versions = [ver_override or parse_ver(p) for p in paths]
# 占用字节：读第一条发布腿缓存里各顶层路径 narinfo 的 FileSize（压缩后真实入库字节；
# 与白砚的口径纪律一致，不用未压缩的 narSize）。读不到记 -1 并说明，不阻断发布结果。
cache_dir = stable_cache if target in ("stable", "both") else unstable_cache
nbytes = 0
bad = False
for p in paths:
    h = os.path.basename(p).split("-", 1)[0]
    try:
        for line in open(os.path.join(cache_dir, h + ".narinfo")):
            if line.startswith("FileSize:"):
                nbytes += int(line.split(":", 1)[1].strip())
                break
        else:
            bad = True
    except OSError:
        bad = True
if bad:
    print("台账警告：有路径的 FileSize 读不到，bytes 可能偏小（-1 标记见各行）", file=sys.stderr)
if nbytes <= 0:
    nbytes = -1
rec = {
    "ts": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
    "batch": "manual", "caches": target, "paths": paths, "versions": versions,
    "bytes": nbytes, "keep_until": None if keep_until == "never" else keep_until,
}
os.makedirs(os.path.dirname(ledger), exist_ok=True)
with open(ledger, "a") as f:
    f.write(json.dumps(rec, ensure_ascii=False) + "\n")
print(f"台账：{ledger} +1（{len(paths)} 路径，bytes={nbytes}，keep_until={keep_until}）")
PY
fi
if [ "$DRY_RUN" = "1" ]; then
  # 演练也要让人一眼看出「没有真的发布」（预检提醒：撤下这类敏感操作前后会反复跑演练）
  log "（演练）核对完成，未发布：目标=$TARGET，${#PATHS[@]} 个顶层路径（去掉 --dry-run 才会真正签名与同步）"
else
  log "全部完成：目标=$TARGET，${#PATHS[@]} 个顶层路径已发布并验证"
fi
