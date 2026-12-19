#!/usr/bin/env bash
# 周六晚的「台式机周更就绪」只读巡检（构建机上运行；定时单元每周六 20:00 调它）。
# 目的：台式机周更单元只在周日窗口内才检查闭包是否齐全，不齐要等到周日早上才知道；
# 本脚本在窗口之前把「目标闭包完整性 + 能提前判断的前置」查一遍，不就绪就发说明性告警。
# 只读：不构建、不切换、不写生产源码树（完整性检查用 --tmp-tree 临时副本模式）。
# 退出码：0 就绪；1 未就绪（已发说明性告警）；2 无法判断（已发「无法判断」告警，不冒充缺失）。
# 用法：bash check-weekly-readiness.sh [--check-only]（--check-only 只检查并打印，不发告警）
set -u

MODE=run
case "${1:-}" in
  --check-only) MODE=check-only ;;
  -h|--help) sed -n '2,9p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
  '') ;;
  *) echo "未知参数：$1" >&2; exit 2 ;;
esac

HERE="$(cd "$(dirname "$0")" && pwd)"
BASE="${UNSTABLE_BASE:-/srv/unstable-build}"
SRC="${UNSTABLE_WEEKLY_SRC:-/srv/loongarch64nix-src}"
IDENTITY="${UNSTABLE_WEEKLY_IDENTITY:-/root/identity/desktop-identity.json}"
CLOSURE_CHECK="${UNSTABLE_WEEKLY_CLOSURE_CHECK:-$HERE/../cache-node/check-desktop-closure.sh}"
EVAL_CHECK="${UNSTABLE_WEEKLY_EVAL_CHECK:-$HERE/../scripts/deploy/readiness-check.sh}"
ATTR_FILE="${UNSTABLE_WEEKLY_ATTR_FILE:-$SRC/nixos/deploy-attr.txt}"
PUBLISH_UNIT="${UNSTABLE_PUBLISH_UNIT:-loongarch64nix-publish.service}"
NOTIFY="${UNSTABLE_NOTIFY:-$HERE/notify-failure.sh}"
LOG="${UNSTABLE_WEEKLY_READY_LOG:-$BASE/weekly-readiness.log}"
mkdir -p "$(dirname "$LOG")" 2>/dev/null || true

log() { local line; line="$(date -u +%FT%TZ) [$1] $2"; printf '%s\n' "$line"; printf '%s\n' "$line" >> "$LOG" 2>/dev/null || true; }
send_alert() {  # $1=退出码（1 未就绪 / 2 无法判断） $2=说明
  if [ "$MODE" = "check-only" ]; then
    log INFO "预演模式：本应发送说明性告警（exit=$1）：$2"
    return 0
  fi
  if [ -f "$NOTIFY" ]; then
    bash "$NOTIFY" --stage weekly-readiness --pkg "desktop-weekly" --error "$2" --exit "$1" >/dev/null 2>&1 || true
  else
    log WARN "告警脚本不存在：$NOTIFY（告警未发送）"
  fi
}
fail_ready() {  # 未就绪：说明缺什么、后果、建议
  log NOTREADY "$1"
  send_alert 1 "$1"
  exit 1
}
fail_unknown() {
  log UNKNOWN "$1"
  send_alert 2 "$1"
  exit 2
}

# 前置 1：deploy-attr.txt 可读（属性唯一出处）
if [ ! -r "$ATTR_FILE" ]; then
  fail_ready "deploy-attr.txt 不可读（$ATTR_FILE），无法确定台式机属性；周日照常会跳过本周，请先跑一次发布作业"
fi

# 前置 2：发布作业最近一次结果（构建机侧可判断）
pub_result="$(systemctl show "$PUBLISH_UNIT" -p Result --value 2>/dev/null || true)"
if [ -z "$pub_result" ]; then
  fail_unknown "读不到发布作业状态（systemctl show $PUBLISH_UNIT），无法判断是否就绪"
elif [ "$pub_result" != "success" ]; then
  fail_ready "发布作业最近一次 Result=$pub_result（不是 success）：目标闭包可能未发布；周日照常会跳过本周，建议手动跑一次发布作业后复查"
fi

# 前置 3：台式机目标闭包完整性（路径级、台式机身份、临时副本模式，生产树零写入）
closure_out="$(bash "$CLOSURE_CHECK" --tmp-tree --src "$SRC" --identity "$IDENTITY" 2>&1)"
closure_rc=$?
case "$closure_rc" in
  0)
    # 前置 4：目标闭包的求值输入（固定输出 inputDrvs）必须能从缓存取到；否则周更 dry-run
    # 会在台式机上尝试构建源码 FOD（境外 DNS 不通即失败）。
    eval_out="$(bash "$EVAL_CHECK" --eval-inputs-only --release-tree "$SRC" --identity "$IDENTITY" 2>&1)"
    eval_rc=$?
    case "$eval_rc" in
      0) log READY "台式机周更就绪：目标闭包完整、求值输入可取、前置检查通过（发布作业 Result=success）" ;;
      1)
        missing=$(printf '%s\n' "$eval_out" | grep -oE '求值输入缺失：[^（]*' | head -1)
        fail_ready "求值输入不完整（${missing:-见 readiness-check 输出}）：周更求值会在台式机上尝试构建源码 FOD，周日照常会跳过本周；建议先跑发布作业补发求值输入后复查" ;;
      2) fail_unknown "求值输入检查无法判断（缓存不可达/查询失败，退出码 2），不冒充缺产物" ;;
      *) fail_unknown "求值输入检查执行失败（退出码 $eval_rc），无法判断是否就绪（不是缺产物）" ;;
    esac ;;
  1)
    missing=$(printf '%s\n' "$closure_out" | grep -cE '^  - |^      路径：' || true)
    [ "${missing:-0}" -gt 0 ] 2>/dev/null || missing=$(printf '%s\n' "$closure_out" | grep -oE '本周因缺产物未更新：.*' | head -1)
    fail_ready "台式机目标闭包不完整（缺 ${missing:-?} 个路径）：周日照常会跳过本周；建议手动跑一次发布作业后复查" ;;
  2) fail_unknown "完整性检查无法判断（分发服务器不可达/查询失败，退出码 2），不冒充缺产物" ;;
  *) fail_unknown "完整性检查执行失败（退出码 $closure_rc），无法判断是否就绪（不是缺产物）" ;;
esac
exit 0
