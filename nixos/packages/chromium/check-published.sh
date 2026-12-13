#!/usr/bin/env bash
# check-published.sh —— 只读核对：包装层产物及其运行闭包的每个 store 路径，在稳定缓存里都有 narinfo。
# 用法：check-published.sh <包装层产物商店路径> [缓存 URL]
#   默认 URL=https://loongarch64nix.homebrewloongarch64.site/cache
# 退出码：0 全部在；1 有缺失（列出）；2 缓存不可达（无法判断）或用法错误。
# 只读：只跑 nix-store -qR 与 curl 查询，不写缓存、不发布、不改任何状态。
set -Eeuo pipefail

if [ "$#" -lt 1 ]; then
  echo "用法：check-published.sh <产物路径> [缓存 URL]" >&2
  exit 2
fi
PRODUCT="$1"
URL="${2:-${STABLE_URL:-https://loongarch64nix.homebrewloongarch64.site/cache}}"
NIX_STORE_CMD="${NIX_STORE_CMD:-nix-store}"
CURL_CMD="${CURL_CMD:-curl}"

[ -e "$PRODUCT" ] || { echo "FAIL：产物不存在：$PRODUCT" >&2; exit 2; }

mapfile -t PATHS < <("$NIX_STORE_CMD" -qR "$PRODUCT")
[ "${#PATHS[@]}" -gt 0 ] || { echo "FAIL：nix-store -qR 没有返回路径" >&2; exit 2; }

missing=(); unreachable=0
for p in "${PATHS[@]}"; do
  h="${p##*/}"; h="${h%%-*}"
  code=$("$CURL_CMD" -sSL --max-time 20 -o /dev/null -w '%{http_code}' "$URL/$h.narinfo" 2>/dev/null || echo 000)
  case "$code" in
    200) ;;
    404) missing+=("$p") ;;
    *) unreachable=1 ;;
  esac
done

if [ "$unreachable" = 1 ] && [ "${#missing[@]}" -eq 0 ]; then
  echo "FAIL：缓存不可达（$URL），无法判断 ${#PATHS[@]} 个路径是否已发布" >&2
  exit 2
fi
if [ "${#missing[@]}" -gt 0 ]; then
  echo "FAIL：${#missing[@]} 个路径在缓存里查不到 narinfo（$URL）："
  printf '  %s\n' "${missing[@]}"
  exit 1
fi
echo "OK：${#PATHS[@]} 个路径都在缓存（$URL）"
exit 0
