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

# 拒绝名单（#101 全员须知，docs/13「公网缓存不得包含带个人凭证的产物」一节）：分发服务器的两套公网缓存不得包含
# 带个人凭证的产物。名单里的 store 路径一律拒绝发布；按路径的 32 位哈希比对（narinfo 文件名就是它）。
# 三处发布脚本（cache-node/publish-artifact.sh、cache-node/publish.sh、unstable-build/publish.sh）各带一份同样的名单，
# test-publish-artifact.sh 会校验三份一致；增删条目三处同改。名单里只有路径，不写任何凭证值。
PUBLISH_DENY=(
  # 带 Google 凭证的 chromium 158（#87 构建；2026-12-11 Human 决定：只在台式机编译维护，永不发布到分发服务器）
  "/nix/store/qf3px2hywhi0gdfldvljwpdz1ssby134-chromium-unwrapped-158.0.8127.107"
  "/nix/store/rzvfq9fz63jkcxp80k9mvj83vnyfqg4v-chromium-unwrapped-158.0.8127.107-sandbox"
)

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


# 拒绝名单（#101）：整目录同步前先查缓存源目录里有没有名单里的 <hash>.narinfo——有就拒绝，不带上网
for d in "${PUBLISH_DENY[@]}"; do
  h=$(basename "$d"); h=${h:0:32}
  if [ -f "$CACHE/$h.narinfo" ]; then
    echo "拒绝发布：缓存源目录里有拒绝名单中的产物 $d（$CACHE/$h.narinfo）——带个人凭证的产物不得发布到公网缓存（docs/13）。先移除它：nixos/scripts/chromium/revoke-google-artifacts.sh --drv <其派生项> --apply-local" >&2
    exit 1
  fi
done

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
