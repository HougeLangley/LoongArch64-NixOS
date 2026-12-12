#!/usr/bin/env bash
# 打包机自更新（docs/13 §13.6）：用发布任务准备好的源码切换本机系统；只有内核变了才重启（"必要时重启"）。
set -euo pipefail
SRC=/srv/loongarch64nix-src
log() { echo "[$(date -u +%FT%TZ)] $*"; }
[ -d "$SRC/nixos" ] || { log "没有源码 $SRC（先跑 publish）"; exit 1; }
for f in nixos/modules/laptop.nix nixos/modules/cache-node.nix; do [ -f "$SRC/$f" ] || { log "仓库缺少 $f，拒绝切换（会丢 Wi-Fi 配置）"; exit 2; }; done
bash "$SRC/nixos/scripts/check-identity-before-switch.sh" "$SRC/nixos"
# 预防（2026-12-06 教训）：当时 04:00 的切换把正在跑的旧构建作业重启，作业 5 小时后
# 超时失败，switch 等 units 收敛失败退出 4/NOPERMISSION。切换前先检查构建是否在跑：
# 在跑就拒绝切换（本周不切，告警留给 OnFailure 与落后检查），避免与夜间构建相撞。
for u in loongarch64nix-unstable-build.service \
         loongarch64nix-unstable-build-cont1.service \
         loongarch64nix-unstable-build-cont2.service; do
  st=$(systemctl is-active "$u" 2>/dev/null || true)
  if [ "$st" = "active" ] || [ "$st" = "activating" ]; then
    log "构建单元仍在运行（$u=$st），拒绝自动切换；请改到构建结束后手动切换"
    exit 1
  fi
done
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
