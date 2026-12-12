#!/usr/bin/env bash
# 增量发布：run.py 每包 ok 后已签名写入本地独立缓存；本脚本只做「rsync 增量 + 状态页」。
# 与 stable 源隔离：只同步 /srv/loongarch64nix-cache-unstable → VPS /srv/http/cache-unstable/。
set -euo pipefail
BASE=${UNSTABLE_BASE:-/srv/unstable-build}
CACHE=${UNSTABLE_CACHE:-/srv/loongarch64nix-cache-unstable}
VPS=${UNSTABLE_VPS:-root@43.132.149.98}
VPS_CACHE=${UNSTABLE_VPS_CACHE:-/srv/http/cache-unstable/}
VPS_STATUS=${UNSTABLE_VPS_STATUS:-/srv/http/status/}
BW=${UNSTABLE_BW:-450}

# rsync 重试参数（今晚到分发服务器链路反复中断的教训）：有限次重试 + 指数退避，
# 全部失败则该段非零退出并留下「已构建已签名、未分发」的事实日志。
# 退出码约定（模块的告警按此分类）：0=全部发布成功；3=构建已成功、
# 同步（数据步/索引步）耗尽重试仍失败（「已构建已签名、未分发」）；1=前置/环境问题。
RSYNC_MAX_TRIES=${UNSTABLE_RSYNC_MAX_TRIES:-4}
RSYNC_BACKOFF_BASE=${UNSTABLE_RSYNC_BACKOFF_BASE:-30}

# 拒绝名单（docs/13「公网缓存不得包含带个人凭证的产物」一节）：分发服务器的两套公网缓存不得包含
# 带个人凭证的产物。名单里的 store 路径一律拒绝发布；按路径的 32 位哈希比对（narinfo 文件名就是它）。
# 三处发布脚本（cache-node/publish-artifact.sh、cache-node/publish.sh、unstable-build/publish.sh）各带一份同样的名单，
# test-publish-artifact.sh 会校验三份一致；增删条目三处同改。名单里只有路径，不写任何凭证值。
PUBLISH_DENY=(
  # 带 Google 凭证的 chromium 158（2026-12-11 Human 决定：只在台式机编译维护，永不发布到分发服务器）
  "/nix/store/qf3px2hywhi0gdfldvljwpdz1ssby134-chromium-unwrapped-158.0.8127.107"
  "/nix/store/rzvfq9fz63jkcxp80k9mvj83vnyfqg4v-chromium-unwrapped-158.0.8127.107-sandbox"
)

# 内联重试封装：最多 RSYNC_MAX_TRIES 次、指数退避（30/60/120/240…）；
# 重试间打印「第 N 次失败，X 秒后重试」；全部失败返回非零。参数原样透传给 rsync。
rsync_with_retry() {
  local attempt=1 delay
  while [ "$attempt" -le "$RSYNC_MAX_TRIES" ]; do
    if rsync "$@"; then
      [ "$attempt" -gt 1 ] && echo "  rsync 第 $attempt 次尝试成功"
      return 0
    fi
    if [ "$attempt" -lt "$RSYNC_MAX_TRIES" ]; then
      delay=$((RSYNC_BACKOFF_BASE * (1 << (attempt - 1))))
      echo "  第 $attempt 次失败，$delay 秒后重试" >&2
      sleep "$delay"
    fi
    attempt=$((attempt + 1))
  done
  echo "  rsync 已重试 $RSYNC_MAX_TRIES 次仍失败" >&2
  return 1
}

[ -d "$CACHE" ] || { echo "缓存目录不存在：$CACHE"; exit 1; }
n=$(ls "$CACHE"/*.narinfo 2>/dev/null | wc -l)
[ "$n" -gt 0 ] || { echo "缓存为空（0 narinfo），不发布"; exit 1; }

# 容量纪律：默认 20 GiB 配额上限，超限拒绝发布（UNSTABLE_FORCE=1 可越过）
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


# 拒绝名单：整目录同步前先查缓存源目录里有没有名单里的 <hash>.narinfo——有就拒绝，不带上网
for d in "${PUBLISH_DENY[@]}"; do
  h=$(basename "$d"); h=${h:0:32}
  if [ -f "$CACHE/$h.narinfo" ]; then
    echo "拒绝发布：缓存源目录里有拒绝名单中的产物 $d（$CACHE/$h.narinfo）——带个人凭证的产物不得发布到公网缓存（docs/13）。先移除它：nixos/scripts/chromium/revoke-google-artifacts.sh --drv <其派生项> --apply-local" >&2
    exit 1
  fi
done

echo "== rsync 增量：$n narinfo → $VPS:$VPS_CACHE（bwlimit ${BW}KB/s；先数据后索引；最多 $RSYNC_MAX_TRIES 次重试）=="
# 顺序纪律：先推 nar/ 数据文件，再推 narinfo 索引——消除「索引在、数据不在」的半发布状态
if [ -d "$CACHE/nar" ]; then
  rsync_with_retry -aW --partial --bwlimit="$BW" "$CACHE/nar/" "$VPS:${VPS_CACHE%/}/nar/" || {
    echo "!! 数据步增量发布失败（重试 $RSYNC_MAX_TRIES 次后仍失败）：已构建已签名、未分发——nar 数据与 narinfo 索引均未同步，本次发布中止" >&2
    echo "[$(date -u +%FT%TZ)] 数据步 rsync 耗尽重试：已构建已签名、未分发" >> "$BASE/undistributed.log" 2>/dev/null || true
    exit 3
  }
fi
rsync_with_retry -aW --partial --bwlimit="$BW" --exclude 'nar/' "$CACHE/" "$VPS:$VPS_CACHE" || {
  echo "!! 索引步增量发布失败（重试 $RSYNC_MAX_TRIES 次后仍失败）：已构建已签名；数据步已推送，但索引未分发——本次发布中止" >&2
  echo "[$(date -u +%FT%TZ)] 索引步 rsync 耗尽重试：已构建已签名、索引未分发" >> "$BASE/undistributed.log" 2>/dev/null || true
  exit 3
}

# 状态页与失败台账（与 stable 的 /status/ 同目录，文件名区分）：逐个同步，各自带重试；
# 重试耗尽同样按「分发失败」处理（退出码 3 + 事实日志），让段单元告警能按退出码分类。
for pair in "progress.md:unstable-build.md" "status.json:unstable-build.json" \
            "failures.md:unstable-failures.md" "failures.jsonl:unstable-failures.jsonl"; do
  src="$BASE/${pair%%:*}"
  dst="$VPS:$VPS_STATUS/${pair##*:}"
  [ -f "$src" ] || continue
  rsync_with_retry -a "$src" "$dst" || {
    echo "!! 状态文件分发失败（重试 $RSYNC_MAX_TRIES 次后仍失败）：$src 未分发" >&2
    echo "[$(date -u +%FT%TZ)] 状态文件 rsync 耗尽重试：$src 未分发" >> "$BASE/undistributed.log" 2>/dev/null || true
    exit 3
  }
done
echo "== 完成 =="
