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

# 容量纪律（#77）：默认 20 GiB 配额上限，超限拒绝发布（UNSTABLE_FORCE=1 可越过）
MAX_BYTES=${UNSTABLE_MAX_BYTES:-21474836480}
BYTES=$(du -sb "$CACHE" | cut -f1)
echo "== 缓存容量：$((BYTES/1024/1024)) MiB / 上限 $((MAX_BYTES/1024/1024)) MiB =="
if [ "$BYTES" -gt "$MAX_BYTES" ]; then
  if [ "${UNSTABLE_FORCE:-0}" != "1" ]; then
    echo "超出 20G 配额（$((BYTES/1024/1024)) MiB > $((MAX_BYTES/1024/1024)) MiB），拒绝发布；先跑 retention.py 或设 UNSTABLE_FORCE=1"
    exit 1
  fi
  echo "警告：超配额但 UNSTABLE_FORCE=1，继续发布"
fi

echo "== rsync 增量：$n narinfo → $VPS:$VPS_CACHE（bwlimit ${BW}KB/s；#94 先数据后索引）=="
# 顺序纪律（#94）：先推 nar/ 数据文件，再推 narinfo 索引——消除「索引在、数据不在」的窗口。
if [ -d "$CACHE/nar" ]; then
  rsync -aW --partial --bwlimit="$BW" "$CACHE/nar/" "$VPS:${VPS_CACHE%/}/nar/"
fi
rsync -aW --partial --bwlimit="$BW" --exclude 'nar/' "$CACHE/" "$VPS:$VPS_CACHE"

# 状态页（与 stable 的 /status/ 同目录，文件名区分）
[ -f "$BASE/progress.md" ] && rsync -a "$BASE/progress.md" "$VPS:$VPS_STATUS/unstable-build.md"
[ -f "$BASE/status.json" ] && rsync -a "$BASE/status.json" "$VPS:$VPS_STATUS/unstable-build.json"
# 失败台账（#81）：告警页与原始记录也发布到状态目录
[ -f "$BASE/failures.md" ] && rsync -a "$BASE/failures.md" "$VPS:$VPS_STATUS/unstable-failures.md"
[ -f "$BASE/failures.jsonl" ] && rsync -a "$BASE/failures.jsonl" "$VPS:$VPS_STATUS/unstable-failures.jsonl"
echo "== 完成 =="
