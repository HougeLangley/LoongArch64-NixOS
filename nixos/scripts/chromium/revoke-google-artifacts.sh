#!/usr/bin/env bash
# 撤回带 Google 凭证的 chromium 产物：把它们从两套二进制缓存（stable / unstable）里删掉。
#
# 背景（docs/18 §18.9）：Google 登录版 chromium 把 client_id/secret 编进了二进制；两套公网缓存各有一份
# `<hash>.narinfo` + `nar/<filehash>.nar.zst`。重新发布不会让旧产物消失，所以轮换或撤回都要显式删除。
#
# 安全模型：
#   - 默认只演练：列出每个缓存里将要删除的文件（路径、字节），不删任何东西。
#   - 真正删除必须显式给 --apply-local（笔记本上的两套缓存目录）和/或 --apply-vps（分发服务器上的两套目录）。
#   - --apply-vps 必须和 --apply-local 一起用（或加 --allow-vps-only）：只删服务器不删笔记本，下一次
#     publish-artifact.sh 的 rsync 会把文件原样传回去。
#   - NAR 文件若被同一缓存里别的 narinfo 引用（正常不会），只删 narinfo、保留 NAR 并提示。
#   - 删除后 --verify 用公网 URL 复核：每个被删产物的 narinfo 必须不再是 200。
#
# 在哪台机器上跑：笔记本（两套缓存目录就在它上面；到分发服务器的 ssh 密钥也在它上面）。
# 用法：
#   bash revoke-google-artifacts.sh --drv /nix/store/<…>-chromium-unwrapped-<ver>.drv   # 派生项的全部输出 + 派生项本身
#   bash revoke-google-artifacts.sh /nix/store/<path> [/nix/store/<path> …]            # 指定产物
#   选项：--apply-local  --apply-vps  --allow-vps-only  --verify  --cache stable|unstable|both（默认 both）
# 环境变量（与 nixos/cache-node/publish-artifact.sh 同名，便于夹具测试覆盖）：
#   STABLE_CACHE  UNSTABLE_CACHE          笔记本上的缓存目录
#   VPS           STABLE_VPS_DIR  UNSTABLE_VPS_DIR   分发服务器与其上的目录
#   STABLE_URL    UNSTABLE_URL            公网地址
#   SSH（默认 ssh）
set -euo pipefail

STABLE_CACHE=${STABLE_CACHE:-/srv/loongarch64nix-cache}
UNSTABLE_CACHE=${UNSTABLE_CACHE:-/srv/loongarch64nix-cache-unstable}
VPS=${VPS:-root@43.132.149.98}
STABLE_VPS_DIR=${STABLE_VPS_DIR:-/srv/http/cache/}
UNSTABLE_VPS_DIR=${UNSTABLE_VPS_DIR:-/srv/http/cache-unstable/}
STABLE_URL=${STABLE_URL:-https://loongarch64nix.homebrewloongarch64.site/cache}
UNSTABLE_URL=${UNSTABLE_URL:-https://loongarch64nix.homebrewloongarch64.site/cache-unstable}
SSH=${SSH:-ssh}
STORE_PREFIX=${STORE_PREFIX:-/nix/store}
# 只允许删除两套缓存目录（及其 nar/ 子目录）里、文件名只含安全字符的文件，防止参数写错删到别处
SAFE_NAME_RE='^[A-Za-z0-9._-]+$'

APPLY_LOCAL=0; APPLY_VPS=0; ALLOW_VPS_ONLY=0; DO_VERIFY=0; CACHE_SEL=both
DRV=""; PATHS=()

log() { echo "[revoke] $*"; }
die() { echo "[revoke] 错误：$*" >&2; exit 2; }

while [ $# -gt 0 ]; do
  case "$1" in
    --drv) DRV="${2:?--drv 需要一个派生项路径}"; shift 2 ;;
    --apply-local) APPLY_LOCAL=1; shift ;;
    --apply-vps) APPLY_VPS=1; shift ;;
    --allow-vps-only) ALLOW_VPS_ONLY=1; shift ;;
    --verify) DO_VERIFY=1; shift ;;
    --cache) CACHE_SEL="${2:?--cache 需要 stable|unstable|both}"; shift 2 ;;
    -h|--help) sed -n '2,25p' "$0"; exit 0 ;;
    -*) die "未知选项 $1" ;;
    *) PATHS+=("$1"); shift ;;
  esac
done
case "$CACHE_SEL" in stable|unstable|both) ;; *) die "--cache 只能是 stable|unstable|both" ;; esac
if [ $APPLY_VPS -eq 1 ] && [ $APPLY_LOCAL -eq 0 ] && [ $ALLOW_VPS_ONLY -eq 0 ]; then
  die "--apply-vps 必须与 --apply-local 一起用（否则下次 rsync 会把文件传回服务器）；确实只想删服务器请加 --allow-vps-only"
fi

# 目标清单：派生项的全部输出 + 派生项本身 + 命令行给的路径（去重）
targets=()
if [ -n "$DRV" ]; then
  [ -f "$DRV" ] || die "派生项不存在：$DRV"
  targets+=("$DRV")
  while IFS= read -r o; do [ -n "$o" ] && targets+=("$o"); done < <(nix-store -q --outputs "$DRV")
fi
[ ${#PATHS[@]} -gt 0 ] && targets+=("${PATHS[@]}")
[ ${#targets[@]} -gt 0 ] || die "没有指定要撤回的产物（用 --drv 或给出 store 路径）"
mapfile -t targets < <(printf '%s\n' "${targets[@]}" | awk 'NF' | sort -u)

hashes=(); names=()
for t in "${targets[@]}"; do
  case "$t" in "$STORE_PREFIX"/?*) ;; *) die "不是 store 路径：$t" ;; esac
  h=$(basename "$t" | sed -E 's/^([a-z0-9]{32})-.*/\1/')
  [ "${#h}" -eq 32 ] || die "拿不到 32 位哈希：$t"
  hashes+=("$h"); names+=("$(basename "$t" | sed -E 's/^[a-z0-9]{32}-//')")
done

# 每条缓存腿：名字 | 笔记本目录 | 服务器目录 | 公网 URL
legs=()
[ "$CACHE_SEL" != unstable ] && legs+=("stable|$STABLE_CACHE|${VPS}%${STABLE_VPS_DIR%/}|$STABLE_URL")
[ "$CACHE_SEL" != stable ] && legs+=("unstable|$UNSTABLE_CACHE|${VPS}%${UNSTABLE_VPS_DIR%/}|$UNSTABLE_URL")

# 笔记本侧：对每个产物输出 "kind<TAB>hash<TAB>bytes<TAB>relpath<TAB>shared"
inspect_local() { # cache_dir hash
  local cache="$1" h="$2" ni="$cache/$2.narinfo"
  if [ ! -f "$ni" ]; then printf 'absent\t%s\t0\t-\t0\n' "$h"; return; fi
  printf 'narinfo\t%s\t%s\t%s.narinfo\t0\n' "$h" "$(stat -c %s "$ni")" "$h"
  local url shared
  url=$(awk -F': ' '$1=="URL"{print $2}' "$ni")
  [ -n "$url" ] || return
  shared=$(grep -l -F -- "URL: $url" "$cache"/*.narinfo 2>/dev/null | grep -vc "/$h.narinfo$" || true)
  if [ -f "$cache/$url" ]; then printf 'nar\t%s\t%s\t%s\t%s\n' "$h" "$(stat -c %s "$cache/$url")" "$url" "$shared"
  else printf 'nar-missing\t%s\t0\t%s\t%s\n' "$h" "$url" "$shared"; fi
}
# 服务器侧：一次 ssh，对全部 hash 输出同格式的行（relpath 相对服务器缓存目录；shared 的算法与本地一致）
inspect_vps() { # vps_hostdir hash…
  local host=${1%%%*} dir=${1#*%}; shift
  "$SSH" -o BatchMode=yes -o ConnectTimeout=20 "$host" "cd '$dir' || exit 3
    for h in $*; do
      if [ -f \"\$h.narinfo\" ]; then
        u=\$(awk -F': ' '\$1==\"URL\"{print \$2}' \"\$h.narinfo\")
        printf 'narinfo\t%s\t%s\t%s.narinfo\t0\n' \"\$h\" \"\$(stat -c %s \"\$h.narinfo\")\" \"\$h\"
        if [ -n \"\$u\" ] && [ -f \"\$u\" ]; then
          s=\$(grep -l -F -- \"URL: \$u\" ./*.narinfo 2>/dev/null | grep -vc \"/\$h.narinfo\$\" || true)
          printf 'nar\t%s\t%s\t%s\t%s\n' \"\$h\" \"\$(stat -c %s \"\$u\")\" \"\$u\" \"\$s\"
        fi
      else printf 'absent\t%s\t0\t-\t0\n' \"\$h\"; fi
    done"
}

# 白名单检查：路径必须正好是 <缓存目录>/<安全文件名> 或 <缓存目录>/nar/<安全文件名>
check_local_path() {
  local f="$1" dir; dir=$(dirname "$f")
  case "$dir" in "$STABLE_CACHE"|"$STABLE_CACHE/nar"|"$UNSTABLE_CACHE"|"$UNSTABLE_CACHE/nar") ;; *) return 1 ;; esac
  [[ "$(basename "$f")" =~ $SAFE_NAME_RE ]]
}
check_vps_dir() {
  local d="$1"
  case "$d" in "${STABLE_VPS_DIR%/}"|"${STABLE_VPS_DIR%/}/nar"|"${UNSTABLE_VPS_DIR%/}"|"${UNSTABLE_VPS_DIR%/}/nar") ;; *) return 1 ;; esac
}

declare -A LOCAL_FILES=() VPS_FILES=()   # key: 完整路径（服务器为 host%path） → 1
local_bytes=0; vps_bytes=0; found_anywhere=0
name_of_hash() { local i; for i in "${!hashes[@]}"; do [ "${hashes[$i]}" = "$1" ] && { echo "${names[$i]}"; return; }; done; echo '?'; }

for leg in "${legs[@]}"; do
  IFS='|' read -r name cache vps url <<<"$leg"
  log "== $name 缓存：笔记本 $cache，服务器 $vps，公网 $url"
  for h in "${hashes[@]}"; do
    while IFS=$'\t' read -r kind hh bytes rel shared; do
      [ "$kind" = absent ] && continue
      found_anywhere=1
      if [ "$kind" = nar ] && [ "${shared:-0}" -gt 0 ]; then
        log "   保留 NAR $rel（被同缓存另外 $shared 个 narinfo 引用），只删 narinfo"; continue
      fi
      LOCAL_FILES["$cache/$rel"]=1; local_bytes=$((local_bytes + bytes))
      printf '   将删除(笔记本) %-9s %11s B  %s  %s\n' "$kind" "$bytes" "$rel" "$(name_of_hash "$h")"
    done < <(inspect_local "$cache" "$h")
  done
  host=${vps%%%*}; dir=${vps#*%}
  while IFS=$'\t' read -r kind hh bytes rel shared; do
    [ "$kind" = absent ] && continue
    found_anywhere=1
    if [ "$kind" = nar ] && [ "${shared:-0}" -gt 0 ]; then
      log "   保留 NAR $rel（服务器上被同缓存另外 $shared 个 narinfo 引用），只删 narinfo"; continue
    fi
    VPS_FILES["$vps/$rel"]=1; vps_bytes=$((vps_bytes + bytes))
    printf '   将删除(服务器) %-9s %11s B  %s  %s\n' "$kind" "$bytes" "$rel" "$(name_of_hash "$hh")"
  done < <(inspect_vps "$vps" "${hashes[@]}")
done
[ $found_anywhere -eq 1 ] || log "两套缓存里都没有这些产物的文件（可能已撤回）"
log "合计：笔记本 ${#LOCAL_FILES[@]} 个文件 $local_bytes B；服务器 ${#VPS_FILES[@]} 个文件 $vps_bytes B"

if [ $APPLY_LOCAL -eq 1 ]; then
  for f in "${!LOCAL_FILES[@]}"; do
    check_local_path "$f" || die "拒绝删除缓存目录之外的路径：$f"
    rm -f -- "$f" && log "已删(笔记本) $f"
  done
else
  log "(演练) 未删除笔记本上的任何文件；要删请加 --apply-local"
fi

if [ $APPLY_VPS -eq 1 ]; then
  declare -A BYDIR=()
  for f in "${!VPS_FILES[@]}"; do
    host=${f%%%*}; rest=${f#*%}; dir=$(dirname "$rest")
    check_vps_dir "$dir" || die "拒绝删除服务器上缓存目录之外的路径：$dir"
    [[ "$(basename "$rest")" =~ $SAFE_NAME_RE ]] || die "拒绝删除文件名异常的路径：$rest"
    BYDIR["$host%$dir"]+=" '$rest'"
  done
  for k in "${!BYDIR[@]}"; do
    host=${k%%%*}; dir=${k#*%}
    "$SSH" -o BatchMode=yes -o ConnectTimeout=20 "$host" "cd '$dir' && rm -f -- ${BYDIR[$k]# } && echo ok" >/dev/null \
      && log "已删(服务器) $dir：${BYDIR[$k]}"
  done
else
  log "(演练) 未删除服务器上的任何文件；要删请加 --apply-vps"
fi

if [ $DO_VERIFY -eq 1 ]; then
  log "== 公网复核（期望每个 narinfo 都不再是 200）"
  rc=0
  for leg in "${legs[@]}"; do
    IFS='|' read -r name cache vps url <<<"$leg"
    for h in "${hashes[@]}"; do
      code=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 30 "$url/$h.narinfo" || true)
      if [ "$code" = 200 ]; then log "   仍在公网：$url/$h.narinfo（HTTP 200）"; rc=1
      else log "   已不可见：$url/$h.narinfo（HTTP $code）"; fi
    done
  done
  [ $rc -eq 0 ] || die "复核未通过：仍有产物可从公网下载"
  log "复核通过"
fi
