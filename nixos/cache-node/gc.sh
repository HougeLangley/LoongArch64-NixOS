#!/usr/bin/env bash
# 打包机垃圾回收（docs/13 §13.6）：store 保留 30 天；缓存盘超过 35G 时按时间删最旧的包及其 NAR（只删没有别的 narinfo 引用的 NAR），
# 然后 rsync --delete 让分发服务器与缓存盘一致。
set -euo pipefail
CACHE=/srv/loongarch64nix-cache
VPS=root@43.132.149.98:/srv/http/cache/
LIMIT_GB=35
log() { echo "[$(date -u +%FT%TZ)] $*"; }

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
