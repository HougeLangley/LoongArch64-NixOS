#!/usr/bin/env bash
# alert-update-failure.sh —— 每周自动切换（loongarch64nix-update.service）失败的告警。
# 由 OnFailure= 接线触发（服务失败时 systemd 启动本单元）；也可手动跑。
# 内容点明：每周自动切换失败、退出状态、日志位置（journalctl -u <单元>）。
# 与「落后主线超 7 天」告警（check-lag.sh）触发条件不同、文案可区分，避免重复轰炸。
# 用法：
#   alert-update-failure.sh [--unit NAME] [--dry-run] [--alert-cmd CMD]
#     --unit NAME      被监视的切换单元（默认 loongarch64nix-update）
#     --dry-run        只打印将要发送的内容，不发送
#     --alert-cmd CMD  测试注入：用该命令代替 notify-failure.sh 发送
set -uo pipefail

UNIT=loongarch64nix-update
DRY_RUN=0
ALERT_CMD=""
while [ $# -gt 0 ]; do
  case "$1" in
    --unit) UNIT="${2:?需要单元名}"; shift 2 ;;
    --dry-run) DRY_RUN=1; shift ;;
    --alert-cmd) ALERT_CMD="${2:?需要命令}"; shift 2 ;;
    *) echo "未知参数: $1" >&2; exit 2 ;;
  esac
done

# 从 journal 取最近一次失败的状态行与结果（只读；读不到则写「状态未知」）
# 取不到时降级为「状态未知」——管道末尾 || true 防 set -euo pipefail 在「journal 无匹配」
# 时无声终止脚本（那正是最需要告警的情形，不能在发送前中断）
# 跳过类退出（update_precheck 写的标记）：具体告警已单独发送，本单元静默退出并清标记
# 跳过标记只认最近 10 分钟内写入的（防陈旧标记吞掉之后的真失败告警）
SKIP_FRESH=0
if [ -f /tmp/loongarch64nix-update-skip-notice ]; then
  mt=$(stat -c %Y /tmp/loongarch64nix-update-skip-notice 2>/dev/null || echo 0)
  nows=$(date +%s)
  [ "$((nows - mt))" -lt 600 ] && SKIP_FRESH=1
fi
if [ "$SKIP_FRESH" = "1" ]; then
  rm -f /tmp/loongarch64nix-update-skip-notice
  echo "跳过类退出（10 分钟内的具体告警已单独发送），本单元静默退出"
  exit 0
fi
status_line=$(journalctl -u "$UNIT" --no-pager -n 200 2>/dev/null | grep -E "Failed to start|failed \(Result|status=[0-9]+/" | tail -2 | tr '\n' ' ' | cut -c1-200 || true)
[ -n "$status_line" ] || status_line="状态未知（journal 中未找到失败记录——可能是非 journal 环境触发）"
log_hint="日志：journalctl -u ${UNIT} --since 今天"

MSG="每周自动切换失败：单元 ${UNIT} 以非零状态退出（OnFailure 触发）。${status_line} ${log_hint}"
recent_log=$(journalctl -u "$UNIT" --no-pager -n 3 2>/dev/null | tail -2 | tr '\n' ' | ' | cut -c1-200 || true)
[ -n "$recent_log" ] && MSG="$MSG 最近日志：$recent_log"

if [ "$DRY_RUN" = "1" ]; then
  echo "[dry-run] 将发送告警：$MSG"
  exit 0
fi

if [ -n "$ALERT_CMD" ]; then
  eval "$ALERT_CMD \"$MSG\""
  exit 0
fi

# 既有告警链路（notify-failure.sh，部署态由 mk 包装经 UNSTABLE_NOTIFY 提供 store 路径）
if [ -z "${UNSTABLE_NOTIFY:-}" ]; then
  echo "告警链路未配置（UNSTABLE_NOTIFY 未设置）——本次失败将无人知晓，需要人工处理" >&2
  exit 1
fi
"$UNSTABLE_NOTIFY" --stage service --pkg "$UNIT" --error "$MSG" \
  || echo "告警链路调用失败（notify-failure 非零退出），告警内容已打印在上文" >&2
exit 0
