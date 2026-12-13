#!/usr/bin/env bash
# 失败发现与告警：构建/发布/保留失败时写失败台账、同步状态页、并按配置发 webhook。
# 台账记录新增 delivery（ok/fail/skipped）与 http 字段——「告警发出后有没有被接口接受」要有据可查。
#
# 用法：
#   notify-failure.sh --stage build|publish|publish-status|retention|service --pkg <名> --error "<首行>" \
#                     [--exit N] [--rev <rev>] [--log <路径>]
# 行为：
#   1. 若配置了 webhook（UNSTABLE_ALERT_WEBHOOK 或 UNSTABLE_ALERT_WEBHOOK_FILE 文件），
#      POST JSON（兼容 ntfy / 通用 webhook；Telegram bot 用 /bot<token>/sendMessage 时见 RUNBOOK），
#      并记录接口返回的 HTTP 状态码；
#   2. 追加记录到 $BASE/failures.jsonl（结构化，含 delivery 与 http 字段，供团队/脚本消费）；
#   3. 刷新 $BASE/failures.md（最近 20 条，含「触达」列，发布到 VPS 状态页）；
#   4. 永远把告警打到 stderr（journal 可查）；webhook 失败只记录、不影响构建。
# 注意：全程不打印 webhook 地址和任何令牌。
set -uo pipefail

BASE=${UNSTABLE_BASE:-/srv/unstable-build}
STAGE="service"
PKG=""
ERR=""
EXITCODE=""
REV=""
LOGPATH=""
STATUS_URL=${UNSTABLE_STATUS_URL:-https://loongarch64nix.homebrewloongarch64.site/status/unstable-build.md}
FAIL_URL=${UNSTABLE_FAIL_URL:-https://loongarch64nix.homebrewloongarch64.site/status/unstable-failures.md}
WEBHOOK=${UNSTABLE_ALERT_WEBHOOK:-}
WEBHOOK_FILE=${UNSTABLE_ALERT_WEBHOOK_FILE:-/etc/nix/loongarch64nix-unstable-webhook}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --stage) STAGE="${2:-service}"; shift 2 ;;
    --pkg) PKG="${2:-}"; shift 2 ;;
    --error) ERR="${2:-}"; shift 2 ;;
    --exit) EXITCODE="${2:-}"; shift 2 ;;
    --rev) REV="${2:-}"; shift 2 ;;
    --log) LOGPATH="${2:-}"; shift 2 ;;
    -h|--help) sed -n '2,19p' "$0"; exit 0 ;;
    *) echo "未知参数：$1" >&2; exit 2 ;;
  esac
done

mkdir -p "$BASE"
TS=$(date -u +%Y-%m-%dT%H:%M:%SZ)

# webhook 配置：环境变量优先；否则读 0600 文件（可含 token，不入仓库）
if [ -z "$WEBHOOK" ] && [ -r "$WEBHOOK_FILE" ]; then
  WEBHOOK=$(tr -d '[:space:]' < "$WEBHOOK_FILE")
fi

esc() { printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g'; }
SHORT=${ERR:0:220}

# 告警分类（2026-12-13）：按 stage 与退出码区分「构建失败」与「段末分发失败
# （构建已完成、已签名，仅同步未成）」。判定只用 stage 与退出码，不解析日志文本。
DETAIL=""
case "${STAGE:-service}" in
  build) CLASS="build"; TITLE="[unstable 构建失败]" ;;
  publish-status) CLASS="publish-status"; TITLE="[unstable 状态页未更新]"; DETAIL="包已分发，仅状态页未更新；下一次成功的发布会补上" ;;
  publish)
    if [ "${EXITCODE:-}" = "3" ]; then CLASS="publish"; TITLE="[unstable 分发失败]"; DETAIL="构建已完成、已签名，仅分发未成；下一次成功的发布会补上"; else CLASS="publish-precheck"; TITLE="[unstable 发布失败]"; DETAIL="发布前检查未通过，产物未分发；这不是构建失败"; fi ;;
  weekly-readiness)
    if [ "${EXITCODE:-}" = "2" ]; then
      CLASS="weekly-readiness-unable"; TITLE="[台式机周更无法判断]"
      DETAIL="分发服务器/查询失败或检查脚本无法判断，不冒充缺产物；周日窗口仍会照常尝试"
    else
      CLASS="weekly-readiness"; TITLE="[台式机周更未就绪]"
      DETAIL="周六晚巡检发现台式机周更前置不齐；周日照常会跳过本周（不影响其它系统）。建议手动跑一次发布作业后复查"
    fi ;;
  *) CLASS="${STAGE:-service}"; TITLE="[unstable ${STAGE:-service} 失败]" ;;
esac

TEXT="${TITLE} 阶段=${STAGE} 包=${PKG:-<service>} 退出=${EXITCODE:-?} 错误=${SHORT:-<无首行>}${DETAIL:+（$DETAIL）} 状态页=${STATUS_URL} 失败台账=${FAIL_URL}"
echo "ALERT $TEXT" >&2

# 先发 webhook 并记录接口返回，再落台账（台账必须含「发出成败」与 HTTP 状态码）
DELIVERY="skipped"
HTTP="-"
if [ -n "$WEBHOOK" ]; then
  BODY=$(printf '{"text":"%s","stage":"%s","class":"%s","pkg":"%s","error":"%s","exit":"%s","rev":"%s","status_url":"%s"}' \
    "$(esc "$TEXT")" "$(esc "$STAGE")" "$(esc "$CLASS")" "$(esc "$PKG")" "$(esc "$SHORT")" "$(esc "$EXITCODE")" \
    "$(esc "$REV")" "$(esc "$STATUS_URL")")
  HTTP_RAW=$(curl -sS --max-time 10 -o /dev/null -w '%{http_code}' -X POST \
    -H 'Content-Type: application/json' --data "$BODY" "$WEBHOOK" 2>/dev/null || true)
  if printf '%s' "$HTTP_RAW" | grep -qE '^[0-9]{3}$'; then
    HTTP="$HTTP_RAW"
  else
    HTTP="curl_error"
  fi
  case "$HTTP" in
    2*) DELIVERY="ok" ;;
    *)  DELIVERY="fail" ;;
  esac
  if [ "$DELIVERY" = "ok" ]; then
    echo "ALERT_WEBHOOK_OK（http=$HTTP，接口已接受；是否被人看到需人工确认）" >&2
  else
    echo "ALERT_WEBHOOK_FAIL（http=$HTTP，已记录台账，不阻断构建）" >&2
  fi
else
  echo "ALERT_WEBHOOK_SKIPPED（未配置 webhook；台账已写）" >&2
fi

REC=$(printf '{"ts":"%s","stage":"%s","class":"%s","pkg":"%s","error":"%s","exit":"%s","rev":"%s","log":"%s","status_url":"%s","detail":"%s","delivery":"%s","http":"%s"}' \
  "$TS" "$(esc "$STAGE")" "$(esc "$CLASS")" "$(esc "$PKG")" "$(esc "$SHORT")" "$(esc "$EXITCODE")" "$(esc "$REV")" \
  "$(esc "$LOGPATH")" "$(esc "$STATUS_URL")" "$(esc "$DETAIL")" "$(esc "$DELIVERY")" "$(esc "$HTTP")")
printf '%s\n' "$REC" >> "$BASE/failures.jsonl"

# failures.md：最近 20 条（含「触达」列；老记录没有 delivery 字段时显示「-」）
python3 - "$BASE/failures.jsonl" "$BASE/failures.md" "$STATUS_URL" "$FAIL_URL" <<'PY'
import json, sys
src, out, status_url, fail_url = sys.argv[1:5]
rows = []
try:
    with open(src) as f:
        for line in f:
            line = line.strip()
            if line:
                try: rows.append(json.loads(line))
                except json.JSONDecodeError: pass
except FileNotFoundError:
    pass
rows = rows[-20:]
lines = [
    "# unstable 管线失败台账",
    "",
    f"- 状态页：{status_url}",
    f"- 本页：{fail_url}",
    f"- 最近失败：{len(rows)} 条（最多保留 20 条）",
    "- 触达列含义：ok=接口接受（不等同人看到）、fail=发送失败、skipped=未配置 webhook、-=老记录无此字段",
    "",
    "| 时间(UTC) | 阶段 | 包 | 退出码 | 错误首行 | rev | 触达 | http |",
    "|---|---|---|---|---|---|---|---|",
]
for r in reversed(rows):
    err = (r.get("error") or "").replace("|", "\\|")[:140]
    lines.append(f"| {r.get('ts','')} | {r.get('stage','')} | {r.get('pkg','-')} | {r.get('exit','-')} | {err} | {r.get('rev','-')} | {r.get('delivery','-')} | {r.get('http','-')} |")
with open(out, "w") as f:
    f.write("\n".join(lines) + "\n")
PY

exit 0
