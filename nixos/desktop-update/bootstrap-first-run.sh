#!/usr/bin/env bash
# bootstrap-first-run.sh —— 台式机周更单元的「首次启用引导」（本卡）。
# 正式周更单元要随一次台式机系统切换才存在，而台式机不能本地编译、
# 只在周日 00:00-08:00 更新。首次启用流程：的发布把含正式单元的台式机
# 闭包分发出去 → 用一次性临时定时器（systemd-run）执行同一份 weekly-update.sh
# 完成那一次只取二进制的切换 → 之后正式单元接管。
# 本脚本不复制第二份流程：weekly-update.sh 的全部依赖都有环境变量注入点，
# 这里只做依赖校验与注入，然后调用同一份 weekly-update.sh。
# 用法：
#   bash bootstrap-first-run.sh                # 校验依赖并执行首次切换
#   bash bootstrap-first-run.sh --check        # 只校验依赖与窗口，不执行
#   bash bootstrap-first-run.sh --print-unit   # 打印 systemd-run 完整命令（含树外快照步骤；一次性时点用 BOOTSTRAP_AT 覆盖，默认 2026-12-20 00:30）
# 属性唯一出处：nixos/deploy-attr.txt（读不到或不合法 → 明确失败，不兜底）
set -euo pipefail
DEPLOY_ROOT="${DEPLOY_ROOT:?DEPLOY_ROOT 必须设置（仓库根）}"
DEPLOY_TREE="$DEPLOY_ROOT/nixos"
ALIGN_LIB="${ALIGN_LIB:-$DEPLOY_TREE/cache-node/align-common.sh}"
APPLY_IDENTITY="${APPLY_IDENTITY:-$DEPLOY_TREE/scripts/apply-local-identity.sh}"
CHECK_IDENTITY="${CHECK_IDENTITY:-$DEPLOY_TREE/scripts/check-identity-before-switch.sh}"
WEEKLY_UPDATE="${WEEKLY_UPDATE:-$DEPLOY_TREE/desktop-update/weekly-update.sh}"
ATTR_FILE="${ATTR_FILE:-$DEPLOY_ROOT/nixos/deploy-attr.txt}"
IDENTITY_JSON="${IDENTITY_JSON:-/root/identity/identity.json}"
# 树外快照：weekly-update.sh 的第 c 步会对部署树做 git reset --hard，而 bash 边读边执行脚本文件；
# 到点执行时主线可能已前进，必须先把同一份 weekly-update.sh 复制到部署树外再执行。
SNAP_WEEKLY="${SNAP_WEEKLY:-/var/lib/loongarch64nix-weekly-update/bootstrap-weekly-update.sh}"
STATUS_FILE="${STATUS_FILE:-/var/lib/loongarch64nix-weekly-update/status}"
LOG_FILE="${LOG_FILE:-/var/log/desktop-weekly-update.log}"
AUDIT_LOG="${AUDIT_LOG:-/root/deploy/deploy.log}"
WEEKLY_AUDIT_LOG="${WEEKLY_AUDIT_LOG:-$AUDIT_LOG}"
WIN_START_H="${WIN_START_H:-0}"
WIN_END_H="${WIN_END_H:-8}"
MODE="run"
while [ $# -gt 0 ]; do
  case "$1" in
    --check) MODE="check"; shift ;;
    --print-unit) MODE="print"; shift ;;
    *) echo "未知参数：$1" >&2; exit 2 ;;
  esac
done
log() { echo "[$(date -u +%FT%TZ)] $*"; }
die() { echo "✗ $*" >&2; exit 2; }
check_deps() {
  local miss=0
  for f in "$ALIGN_LIB" "$APPLY_IDENTITY" "$CHECK_IDENTITY" "$WEEKLY_UPDATE" "$ATTR_FILE"; do
    [ -f "$f" ] || { echo "✗ 依赖缺失：$f"; miss=1; }
  done
  [ "$miss" = "0" ] || die "依赖路径取不到（确认部署树已对齐到主线并包含以上文件）"
  ATTR_NAME="$(tr -d '[:space:]' < "$ATTR_FILE")"
  case "$ATTR_NAME" in
    ''|*[!A-Za-z0-9._-]*) die "deploy-attr.txt 里的属性名非法或为空：'$ATTR_NAME'" ;;
  esac
  log "依赖校验通过：align/apply/check/weekly-update/deploy-attr（属性 $ATTR_NAME）"
}
in_window() { local h; h=$((10#$(date +%H))); [ "$(date +%u)" = "7" ] && [ "$h" -ge "$WIN_START_H" ] && [ "$h" -lt "$WIN_END_H" ]; }
snapshot_weekly() {  # 把同一份周更脚本复制到部署树外，返回快照路径；失败则退出
  mkdir -p "$(dirname "$SNAP_WEEKLY")" 2>/dev/null || die "建不了快照目录：$(dirname "$SNAP_WEEKLY")"
  install -D -m 755 "$WEEKLY_UPDATE" "$SNAP_WEEKLY" || die "复制周更快照失败：$SNAP_WEEKLY"
  printf '%s\n' "$SNAP_WEEKLY"
}
check_aligned() {  # 只读核对部署树 HEAD 与 origin/main；用于 --check 提示先对齐
  local root head remote
  root="$(git -C "$DEPLOY_ROOT" rev-parse --show-toplevel 2>/dev/null || true)"
  head="$(git -C "${root:-$DEPLOY_ROOT}" rev-parse HEAD 2>/dev/null || true)"
  if [ -z "$head" ]; then log "无法核对部署树提交（不是 git 仓库或没有 HEAD）——执行前请确认已对齐"; return 0; fi
  git -C "$root" fetch --quiet origin main >/dev/null 2>&1 || { log "无法 fetch origin（网络或远端问题），跳过对齐核对；请人工确认已对齐"; return 0; }
  remote="$(git -C "$root" rev-parse origin/main 2>/dev/null || true)"
  if [ -n "$remote" ] && [ "$head" != "$remote" ]; then
    log "部署树未对齐到 origin/main（HEAD=${head:0:12} origin/main=${remote:0:12}）：请先对齐再执行；--print-unit 仍可打印"
    return 1
  fi
  log "部署树已对齐 origin/main（${head:0:12}）"
  return 0
}
print_unit_cmd() {
  cat <<CMDEOF
systemd-run --unit=loongarch64nix-weekly-bootstrap --collect \
  --on-calendar="${BOOTSTRAP_AT:-2026-12-20 00:30:00}" \
  --setenv=DEPLOY_ROOT=$DEPLOY_ROOT \
  --setenv=DEPLOY_TREE=$DEPLOY_TREE \
  --setenv=ALIGN_LIB=$ALIGN_LIB \
  --setenv=APPLY_IDENTITY=$APPLY_IDENTITY \
  --setenv=CHECK_IDENTITY=$CHECK_IDENTITY \
  --setenv=IDENTITY_JSON=$IDENTITY_JSON \
  --setenv=STATUS_FILE=$STATUS_FILE \
  --setenv=LOG_FILE=$LOG_FILE \
  --setenv=AUDIT_LOG=$AUDIT_LOG \
  --setenv=WEEKLY_AUDIT_LOG=$WEEKLY_AUDIT_LOG \
  --setenv=AUDIT_UNIT=weekly-bootstrap-first.service \
  --setenv=FLAKE_ATTR=$ATTR_NAME \
  --setenv=WIN_START_H=$WIN_START_H \
  --setenv=WIN_END_H=$WIN_END_H \
  --setenv=PROBE_RETRY_SEC=${PROBE_RETRY_SEC:-900} \
  --setenv=HEALTH_CHECK_SEC=${HEALTH_CHECK_SEC:-120} \
  --setenv=PATH=/run/current-system/sw/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
  bash -c 'install -D -m 755 "\$0" "\$1" && exec bash "\$1"' $WEEKLY_UPDATE $SNAP_WEEKLY
CMDEOF
}
case "$MODE" in
  print) check_deps; print_unit_cmd; exit 0 ;;
esac
check_deps
if [ "$MODE" = "check" ]; then
  check_aligned || exit 2
  if in_window; then log "当前在窗口内——可执行"; else log "当前不在窗口内——等窗口"; fi
  exit 0
fi
if ! in_window; then die "窗口外不执行首次切换"; fi
export DEPLOY_TREE ALIGN_LIB APPLY_IDENTITY CHECK_IDENTITY IDENTITY_JSON
export STATUS_FILE LOG_FILE AUDIT_LOG WEEKLY_AUDIT_LOG WIN_START_H WIN_END_H
export AUDIT_UNIT=weekly-bootstrap-first.service
export FLAKE_ATTR="${FLAKE_ATTR:-$ATTR_NAME}"
export PATH="${PATH}:/run/current-system/sw/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
SNAP="$(snapshot_weekly)"
log "周更快照：$SNAP（部署树外，避免执行中被 git reset 换掉）"
log "首次切换：调用同一份 weekly-update.sh 的快照"
bash "$SNAP"
log "首次切换流程结束"
