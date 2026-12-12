#!/usr/bin/env bash
# 打包机自更新（docs/13 §13.6）：用发布任务准备好的源码切换本机系统；只有内核变了才重启（"必要时重启"）。
set -euo pipefail
# 路径与行为可由环境覆盖（自测注入夹具；部署态用默认值）
SRC="${LOONGARCH64_UPDATE_SRC:-/srv/loongarch64nix-src}"
DEPLOY_TREE="${LOONGARCH64_UPDATE_DEPLOY:-/root/nixos}"
DRYRUN="${LOONGARCH64_UPDATE_DRYRUN:-0}"
# mk 包装已内联共享函数；独立运行（如自测）时自行加载同一份实现（store 部署态无此文件，跳过）
_src_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
[ -f "$_src_dir/align-common.sh" ] && source "$_src_dir/align-common.sh"
log() { echo "[$(date -u +%FT%TZ)] $*"; }
rm -f /tmp/loongarch64nix-update-skip-notice   # 每次运行先清旧跳过标记（防陈旧标记吞掉真失败告警）
[ -d "$SRC/nixos" ] || { log "没有源码 $SRC（先跑 publish）"; exit 1; }
for f in nixos/modules/laptop.nix nixos/modules/cache-node.nix; do [ -f "$SRC/$f" ] || { log "仓库缺少 $f，拒绝切换（会丢 Wi-Fi 配置）"; exit 2; }; done
# 前置检查：对齐源码树到 origin/main + 部署树领先保护 + 构建在跑拒绝——
# 任一跳过条件触发时 update_precheck 已发具体告警、写了跳过标记并返回 1，本脚本随即以非零退出
# （OnFailure 的告警单元读到 10 分钟内的标记会静默，不再重复发通用告警）；对齐失败时同样已告警。
REPO_URL="https://github.com/HougeLangley/LoongArch64-NixOS.git"   # 与 publish.sh 的 REPO 一致
if ! update_precheck "$SRC" "$DEPLOY_TREE"; then
  # 按卡面口径：跳过类退出为非零（update_precheck 已发具体告警并写标记，
  # OnFailure 的告警单元读到标记会静默跳过，避免重复轰炸）。
  log "每周自动切换：前置检查未通过，本周已跳过（具体原因见上方告警）"
  exit 1
fi
# 对齐（reset --hard）会抹掉发布作业套在树上的本地身份回填——切换前必须重新套用
# （与每日发布作业同一做法）；套用失败 → 不切换、发告警、非零退出（身份检查会兜底拦截）。
IDENTITY="${LOONGARCH64_UPDATE_IDENTITY:-/root/identity/identity.json}"
if [ ! -f "$IDENTITY" ]; then
  log "每周自动切换：本地身份套用失败，已跳过（身份文件不存在：$IDENTITY）"
  [ -n "${UNSTABLE_NOTIFY:-}" ] && "$UNSTABLE_NOTIFY" --stage service --pkg loongarch64nix-update --error "每周自动切换：本地身份套用失败，已跳过（身份文件不存在：$IDENTITY）" || true
  exit 1
fi
if ! bash "$SRC/nixos/scripts/apply-local-identity.sh" "$SRC/nixos" "$IDENTITY"; then
  log "每周自动切换：本地身份套用失败，已跳过"
  [ -n "${UNSTABLE_NOTIFY:-}" ] && "$UNSTABLE_NOTIFY" --stage service --pkg loongarch64nix-update --error "每周自动切换：本地身份套用失败，已跳过" || true
  exit 1
fi
bash "$SRC/nixos/scripts/check-identity-before-switch.sh" "$SRC/nixos"
# 构建在跑检查已并入 update_precheck（含三段单元、重包实例与告警）。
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
