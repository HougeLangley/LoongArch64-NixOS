#!/usr/bin/env bash
# 增量发布（#74）：run.py 每包 ok 后已签名写入本地独立缓存；本脚本只做「rsync 增量 + 状态页」。
# 与 stable 源隔离：只同步 /srv/loongarch64nix-cache-unstable → VPS /srv/http/cache-unstable/。
set -euo pipefail
BASE=${UNSTABLE_BASE:-/srv/unstable-build}
CACHE=${UNSTABLE_CACHE:-/srv/loongarch64nix-cache-unstable}
VPS=${UNSTABLE_VPS:-root@43.132.149.98}
VPS_CACHE=${UNSTABLE_VPS_CACHE:-/srv/http/cache-unstable/}
VPS_STATUS=${UNSTABLE_VPS_STATUS:-/srv/http/status/}
BW=${UNSTABLE_BW:-450}

[ -d "$CACHE" ] || { echo "缓存目录不存在：$CACHE"; exit 1; }
n=$(ls "$CACHE"/*.narinfo 2>/dev/null | wc -l)
[ "$n" -gt 0 ] || { echo "缓存为空（0 narinfo），不发布"; exit 1; }

echo "== rsync 增量：$n narinfo → $VPS:$VPS_CACHE（bwlimit ${BW}KB/s）=="
rsync -aW --partial --bwlimit="$BW" "$CACHE/" "$VPS:$VPS_CACHE"

# 状态页（与 stable 的 /status/ 同目录，文件名区分）
[ -f "$BASE/progress.md" ] && rsync -a "$BASE/progress.md" "$VPS:$VPS_STATUS/unstable-build.md"
[ -f "$BASE/status.json" ] && rsync -a "$BASE/status.json" "$VPS:$VPS_STATUS/unstable-build.json"
echo "== 完成 =="
