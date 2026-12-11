#!/usr/bin/env bash
# 收紧构建机上 Google 凭证相关文件的权限：让非 root 账号读不到任何一份明文 client_secret。
#
# 背景（docs/18 §18.9.6）：chromiumGoogle 用 --impure + builtins.getEnv 读凭证文件，凭证值因此写进了
# 派生项（.drv）的 gnFlags 字符串；`nix develop .#chromiumGoogle` 还会生成一个环境派生项，它的**输出**
# （一段环境脚本，普通文件）把派生项的属性又带了一遍。Nix 存放这些文件的默认权限是 0444（全局可读）。
# 本脚本找出构建机上所有「含 client_secret 的派生项 + 它们的输出」，按下面的规则处置：
#   - 含 secret 的 .drv            → chmod 0600（输出路径本身不受影响）
#   - 派生项的输出里含 secret 的普通文件，若不是带凭证产物本体：
#       · 没有别的引用者（nix-store -q --referrers 只有它自己）→ 删除（nix-store --delete；一次性开发环境，可再生）
#       · 有引用者                                                  → chmod 0600
#   - 带凭证产物本体（chromium 可执行文件本身）→ 只报告，不改：它是产物，怎么处理见 docs/18 §18.9.2/§18.9.3
#   - /nix/store/.links/ 下的硬链接与原文件是同一个 inode，chmod 对它一并生效，不单独处理
#
# 默认只演练：列出每一处（路径、现在权限、命中数不打印值、计划怎么处置）。--apply 才真正执行，并打印改动前后。
#
# 已知边界（脚本只提示，不处理）：
#   - `nix store verify --repair`、或同一路径被重新实例化，会把权限改回 0444；届时重跑本脚本。
#   - 再跑一次 `nix develop .#chromiumGoogle` 会重新生成 0444 的环境输出；届时重跑本脚本（它会再列出来）。
#   - 保留构建树里的 args.gn（默认 /root/ch82-work/src/out/Release/args.gn）也含凭证；它靠 /root 的 0700 保护，
#     本脚本只报告、不改。
#   - NixOS 把 /nix/store 挂成只读，只有 nix 守护进程的名字空间里是可写的；脚本遇到「只读文件系统」会自动改用
#     nsenter 进入 nix-daemon 的名字空间执行 chmod（改的是同一个 inode，重启后仍有效）；删除走 nix-store（经守护进程）。
#
# 用法：bash tighten-google-secrets.sh            # 演练
#       bash tighten-google-secrets.sh --apply    # 真正执行（需要 root）
# 环境变量：CREDS_FILE（默认 /etc/nix/chromium-google-api.json）、STORE_DIR（默认 /nix/store）、
#           DRV_GLOB（默认 *.drv，夹具测试可缩小范围）、NIX_STORE（默认 nix-store，夹具测试可指向假命令）、
#           RETAINED_ARGS_GN（见上，置空则不检查）
set -euo pipefail

CREDS_FILE=${CREDS_FILE:-/etc/nix/chromium-google-api.json}
STORE_DIR=${STORE_DIR:-/nix/store}
DRV_GLOB=${DRV_GLOB:-*.drv}
NIX_STORE=${NIX_STORE:-nix-store}
RETAINED_ARGS_GN=${RETAINED_ARGS_GN-/root/ch82-work/src/out/Release/args.gn}
APPLY=0
[ "${1:-}" = --apply ] && APPLY=1
case "${1:-}" in ""|--apply) ;; *) echo "用法：$0 [--apply]" >&2; exit 2 ;; esac

log() { echo "[tighten] $*"; }
die() { echo "[tighten] 错误：$*" >&2; exit 2; }
[ -r "$CREDS_FILE" ] || die "读不到凭证文件 $CREDS_FILE（需要 root）"
ARTIFACT_RE='-chromium-unwrapped-[0-9.]+\.drv$'   # 带凭证产物本体的派生项（环境派生项以 -env.drv 结尾，不匹配）

log "凭证文件：$CREDS_FILE"
ls -l "$CREDS_FILE"

# 取 client_secret（只在变量里用，绝不打印）；优先 python3，其次 node
SECRET="$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1])).get("client_secret",""))' "$CREDS_FILE" 2>/dev/null \
  || node -e 'const j=require(process.argv[1]);process.stdout.write(String(j.client_secret||""))' "$CREDS_FILE" 2>/dev/null || true)"
[ -n "$SECRET" ] || die "凭证文件里没有 client_secret 字段，或缺少 python3/node"

# 改 store 文件权限：先直接 chmod；文件系统只读时进入 nix-daemon 的挂载名字空间再 chmod
chmod_store_file() {
  local f="$1"
  chmod 0600 "$f" 2>/dev/null && return 0
  local pid
  pid=$(systemctl show -p MainPID --value nix-daemon.service 2>/dev/null || true)
  [ -n "$pid" ] && [ "$pid" != 0 ] || die "直接 chmod 失败，且找不到 nix-daemon 进程：$f"
  nsenter -t "$pid" -m -- chmod 0600 "$f" || die "在 nix-daemon 名字空间里 chmod 也失败：$f"
  log "   已在 nix-daemon（pid $pid）的名字空间里改权限：$f"
}

# ---- 1) 含 secret 的派生项 ----
drv_hits=()
while IFS= read -r d; do
  [ -f "$d" ] || continue
  grep -q -F -- "$SECRET" "$d" 2>/dev/null && drv_hits+=("$d")
done < <(ls "$STORE_DIR"/$DRV_GLOB 2>/dev/null)
log "含 client_secret 的派生项：${#drv_hits[@]} 个"
for d in "${drv_hits[@]:-}"; do [ -n "$d" ] && ls -l "$d"; done

# ---- 2) 这些派生项的输出里的普通文件 ----
# 计划：PLAN[action]=路径；REPORT 只报告
declare -a DEL=() CHMOD=()
for d in "${drv_hits[@]:-}"; do
  [ -n "$d" ] || continue
  is_artifact=no; [[ "$(basename "$d")" =~ $ARTIFACT_RE ]] && is_artifact=yes
  while IFS= read -r o; do
    [ -n "$o" ] && [ -e "$o" ] || continue
    if [ -f "$o" ]; then
      grep -q -F -- "$SECRET" "$o" 2>/dev/null || continue
      if [ $is_artifact = yes ]; then log "   输出 $(basename "$o")：带凭证产物本体，只报告不改（处置见 docs/18 §18.9.2/§18.9.3）"; continue; fi
      refs=$("$NIX_STORE" -q --referrers "$o" | grep -vc -x "$o" || true)
      if [ "${refs:-0}" -eq 0 ]; then DEL+=("$o"); log "   输出 $(basename "$o")：含 secret 的普通文件（$(stat -c %a "$o")），没有别的引用者 → 计划删除（一次性 nix develop 环境，可再生）"
      else CHMOD+=("$o"); log "   输出 $(basename "$o")：含 secret 的普通文件（$(stat -c %a "$o")），有 $refs 个引用者 → 计划 chmod 0600"; fi
    elif [ -d "$o" ]; then
      f=$(grep -rl -F -- "$SECRET" "$o" 2>/dev/null | head -1 || true)
      [ -n "$f" ] || continue
      if [ $is_artifact = yes ]; then log "   输出目录 $(basename "$o")：内含 secret 的是 ${f#"$o"/}——带凭证产物本体，只报告不改"
      else log "   输出目录 $(basename "$o")：内含 secret 的是 ${f#"$o"/}——非产物本体，请人工处理（本脚本只处理普通文件）"; fi
    fi
  done < <("$NIX_STORE" -q --outputs "$d")
done

if [ -n "$RETAINED_ARGS_GN" ]; then
  if [ -f "$RETAINED_ARGS_GN" ]; then
    if grep -q -F -- "$SECRET" "$RETAINED_ARGS_GN" 2>/dev/null; then
      log "保留构建树 $RETAINED_ARGS_GN 含凭证（$(stat -c '%a %U' "$RETAINED_ARGS_GN")）；父目录权限：$(stat -c '%a' "$(dirname "$RETAINED_ARGS_GN")") / $(stat -c '%a' "$(dirname "$(dirname "$RETAINED_ARGS_GN")")")——靠 /root 的权限保护，不改"
    else
      log "保留构建树 $RETAINED_ARGS_GN 不含凭证"
    fi
  else
    log "保留构建树 $RETAINED_ARGS_GN 不存在（已清理）"
  fi
fi

summary() { log "小结：派生项 ${#drv_hits[@]} 个（改 0600）；输出文件 ${#DEL[@]} 个计划删除、${#CHMOD[@]} 个计划改 0600；产物本体只报告。"; }
summary

if [ $APPLY -eq 0 ]; then
  log "(演练) 将执行：chmod 0600 $CREDS_FILE ${drv_hits[*]:-} ${CHMOD[*]:-}"
  [ ${#DEL[@]} -gt 0 ] && log "(演练) 将执行：$NIX_STORE --delete ${DEL[*]}"
  log "(演练) 未改任何东西；确认后加 --apply"
  exit 0
fi
[ "$(id -u)" -eq 0 ] || die "--apply 需要 root"

echo "---- 改动前 ----"
ls -l "$CREDS_FILE" "${drv_hits[@]:-}" "${DEL[@]:-}" "${CHMOD[@]:-}" 2>/dev/null || true
chmod 0600 "$CREDS_FILE"; chown root:root "$CREDS_FILE"
for d in "${drv_hits[@]:-}"; do [ -n "$d" ] && chmod_store_file "$d"; done
for f in "${CHMOD[@]:-}"; do [ -n "$f" ] && chmod_store_file "$f"; done
for f in "${DEL[@]:-}"; do [ -n "$f" ] && { "$NIX_STORE" --delete "$f" && log "已删除 $f"; }; done
echo "---- 改动后 ----"
ls -l "$CREDS_FILE" "${drv_hits[@]:-}" "${CHMOD[@]:-}" 2>/dev/null || true
for f in "${DEL[@]:-}"; do [ -n "$f" ] && { [ -e "$f" ] && ls -l "$f" || log "已不存在：$f"; }; done
log "完成。提醒：nix store verify --repair、重新实例化、或再跑 nix develop 会让新文件回到 0444，届时重跑本脚本；"
log "      轮换或撤回之后，用 nix-store --delete 删掉旧 .drv 才是耐久解（docs/18 §18.9.3 第 5 步）。"
