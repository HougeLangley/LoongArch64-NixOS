#!/usr/bin/env bash
# 打包机自更新（docs/13 §13.6）：用发布任务准备好的源码切换本机系统；只有内核变了才重启（"必要时重启"）。
set -euo pipefail
SRC=/srv/loongarch64nix-src
log() { echo "[$(date -u +%FT%TZ)] $*"; }
[ -d "$SRC/nixos" ] || { log "没有源码 $SRC（先跑 publish）"; exit 1; }
for f in nixos/modules/laptop.nix nixos/modules/cache-node.nix; do [ -f "$SRC/$f" ] || { log "仓库缺少 $f，拒绝切换（会丢 Wi-Fi 配置）"; exit 2; }; done
bash "$SRC/nixos/scripts/check-identity-before-switch.sh" "$SRC/nixos"
OLD_KERNEL=$(readlink -f /run/current-system/kernel)
log "nixos-rebuild switch (laptop)"
nixos-rebuild switch --flake "$SRC/nixos#loongarch64-laptop"
NEW_KERNEL=$(readlink -f /run/current-system/kernel)
if [ "$OLD_KERNEL" != "$NEW_KERNEL" ]; then
  log "kernel changed ($OLD_KERNEL -> $NEW_KERNEL): rebooting"
  systemctl reboot
else
  log "kernel unchanged; no reboot"
fi
