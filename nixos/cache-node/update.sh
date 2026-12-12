#!/usr/bin/env bash
# 打包机自更新（docs/13 §13.6）：用发布任务准备好的源码切换本机系统；只有内核变了才重启（"必要时重启"）。
set -euo pipefail
# 路径与行为可由环境覆盖（自测注入夹具；部署态用默认值）
SRC="${LOONGARCH64_UPDATE_SRC:-/srv/loongarch64nix-src}"
DEPLOY_TREE="${LOONGARCH64_UPDATE_DEPLOY:-/root/nixos}"
DRYRUN="${LOONGARCH64_UPDATE_DRYRUN:-0}"
log() { echo "[$(date -u +%FT%TZ)] $*"; }
[ -d "$SRC/nixos" ] || { log "没有源码 $SRC（先跑 publish）"; exit 1; }
for f in nixos/modules/laptop.nix nixos/modules/cache-node.nix; do [ -f "$SRC/$f" ] || { log "仓库缺少 $f，拒绝切换（会丢 Wi-Fi 配置）"; exit 2; }; done
# 预防（2026-12-12 教训）：手工切换到新代次当天，放行链写在部署树 /root/nixos，可能领先于
# /srv 源码树（源码树要等次日 00:16 发布作业才对齐）。此时自动切换会把当天手工切换的
# 结果覆盖回旧配置。部署树领先 → 本周跳过并告警；相等或落后 → 照常。
if [ -d "$DEPLOY_TREE/.git" ] && git -C "$DEPLOY_TREE" rev-parse HEAD >/dev/null 2>&1 \
   && git -C "$SRC" rev-parse HEAD >/dev/null 2>&1; then
  src_head=$(git -C "$SRC" rev-parse HEAD)
  deploy_head=$(git -C "$DEPLOY_TREE" rev-parse HEAD)
  # 部署树「领先」=两树不同、且源码树 HEAD 是部署树 HEAD 的祖先（部署树含当天更新的手工切换链）
  if [ "$src_head" != "$deploy_head" ] && git -C "$DEPLOY_TREE" merge-base --is-ancestor "$src_head" "$deploy_head" 2>/dev/null; then
    log "每周自动切换：部署树（$DEPLOY_TREE）领先于源码树（当天已有更新的手工切换链），本周跳过自动切换"
    [ -n "${UNSTABLE_NOTIFY:-}" ] && "$UNSTABLE_NOTIFY" --stage service --pkg loongarch64nix-update \
      --error "每周自动切换：部署树领先于源码树（当天已有更新的手工切换链），本周跳过自动切换" || true
    exit 1
  fi
fi
bash "$SRC/nixos/scripts/check-identity-before-switch.sh" "$SRC/nixos"
# 预防（2026-12-06 教训）：当时 04:00 的切换把正在跑的旧构建作业重启，作业 5 小时后
# 超时失败，switch 等 units 收敛失败退出 4/NOPERMISSION。切换前先检查构建是否在跑：
# 在跑就拒绝切换（本周不切，告警留给 OnFailure 与落后检查），避免与夜间构建相撞。
# 重包实例（与自动切换同在周日）一并纳入：重包若延后仍在跑，同样不被切换打断。
for u in loongarch64nix-unstable-build.service \
         loongarch64nix-unstable-build-cont1.service \
         loongarch64nix-unstable-build-cont2.service \
         loongarch64nix-unstable-build-heavy.service; do
  st=$(systemctl is-active "$u" 2>/dev/null || true)
  if [ "$st" = "active" ] || [ "$st" = "activating" ]; then
    log "构建单元仍在运行（$u=$st），拒绝自动切换；请改到构建结束后手动切换"
    exit 1
  fi
done
if [ "$DRYRUN" = "1" ]; then
  log "自测模式（dry-run）：前置检查全部通过，跳过实际切换"
  exit 0
fi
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
