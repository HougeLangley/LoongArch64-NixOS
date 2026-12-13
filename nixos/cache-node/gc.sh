#!/usr/bin/env bash
# 打包机垃圾回收（docs/13 §13.6）：store 保留 30 天；缓存盘超过 35G 时按时间删最旧的包及其 NAR（只删没有别的 narinfo 引用的 NAR），
# 然后 rsync --delete 让分发服务器与缓存盘一致。
set -euo pipefail
CACHE=/srv/loongarch64nix-cache
VPS=root@43.132.149.98:/srv/http/cache/
LIMIT_GB=35
log() { echo "[$(date -u +%FT%TZ)] $*"; }

# 守卫（防夜间段重叠）：
# 夜间构建进行中（运行器锁被持有，或任一夜间段单元处于 active/activating/reloading）就跳过本次回收，
# 退出 0——错峰与否由 Human 观察后再定，这里只防止破坏性重叠。一次性单元从头到尾（含段末可长达
# 几十分钟的增量发布）ActiveState 都是 activating，所以要看 ActiveState，不能用 is-active（对 activating 返回 3）。
# 判断工具不可用时按「可能在进行」处理（宁可少回收一次，也不冒险）。
if ! command -v fuser >/dev/null 2>&1 || ! command -v systemctl >/dev/null 2>&1; then
  log "缺少 fuser 或 systemctl，无法判断夜间构建是否进行中，跳过本次回收"
  exit 0
fi
if fuser -s /srv/unstable-build/lock 2>/dev/null; then
  log "夜间构建进行中（/srv/unstable-build/lock 被持有），跳过本次回收"
  exit 0
fi
for unit in loongarch64nix-unstable-build loongarch64nix-unstable-build-cont1 loongarch64nix-unstable-build-cont2 loongarch64nix-unstable-build-heavy loongarch64nix-unstable-publish-segment; do
  state="$(systemctl show -p ActiveState --value "$unit.service" 2>/dev/null || true)"
  case "$state" in
    active|activating|reloading)
      log "夜间构建进行中（$unit.service 处于 $state），跳过本次回收"
      exit 0
      ;;
  esac
done

# 第二道保险：台账（state.jsonl）里最近 48h 的 ok 输出路径注册为 GC root——
# 即使守卫漏掉（如段在 05:00 前刚结束），刚编的包也不会被 nix-collect-garbage 删掉。
STATE="${STATE:-/srv/unstable-build/state.jsonl}"
ROOTS="${ROOTS:-/srv/unstable-build/gc-roots}"
if [ -f "$STATE" ]; then
  mkdir -p "$ROOTS"; rm -f "$ROOTS"/*.root 2>/dev/null || true
  n=$(python3 - "$STATE" "$ROOTS" <<PYIN
import json, sys, os, datetime
state, roots = sys.argv[1], sys.argv[2]
cutoff = datetime.datetime.now(datetime.timezone.utc) - datetime.timedelta(hours=48)
n = 0
for line in open(state):
    line = line.strip()
    if not line: continue
    try: r = json.loads(line)
    except json.JSONDecodeError: continue
    if r.get("status") != "ok": continue
    ts = r.get("ts", "")
    try:
        t = datetime.datetime.fromisoformat(ts.replace("Z", "+00:00"))
    except ValueError: continue
    if t < cutoff: continue
    for p in (r.get("out") or []):
        if os.path.exists(p):
            n += 1
            os.system("nix-store --add-root %s/%d.root -r %s >/dev/null 2>&1" % (roots, n, p))
print(n)
PYIN
  )
  log "已为最近 48h 的 $n 个 ok 输出注册 GC root"
fi

log "nix-collect-garbage --delete-older-than 30d"
nix-collect-garbage --delete-older-than 30d

size_gb() { du -sBG "$CACHE" | cut -f1 | tr -d G; }
if [ "$(size_gb)" -gt "$LIMIT_GB" ]; then
  log "cache $(size_gb)G > ${LIMIT_GB}G: removing oldest entries"
  for info in $(ls -tr "$CACHE"/*.narinfo | head -200); do
    [ "$(size_gb)" -le "$((LIMIT_GB - 5))" ] && break
    nar=$(awk '/^URL:/{print $2}' "$info")
    rm -f "$info"
    # 只在没有其它 narinfo 引用这个 NAR 时删 NAR（不同 store path 的内容可能相同）
    if ! grep -qls "^URL: $nar\$" "$CACHE"/*.narinfo 2>/dev/null; then rm -f "$CACHE/$nar"; fi
  done
  log "cache now $(size_gb)G; rsync --delete to VPS"
  rsync -aW --delete --partial "$CACHE/" "$VPS"
else
  log "cache $(size_gb)G within limit"
fi
