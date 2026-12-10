#!/usr/bin/env bash
# 失败发现与告警（#81）：构建/发布/保留失败时写失败台账、同步状态页、并按配置发 webhook。
#
# 用法：
#   notify-failure.sh --stage build|publish|retention|service --pkg <名> --error "<首行>" \
#                     [--exit N] [--rev <rev>] [--log <路径>]
# 行为：
#   1. 追加记录到 $BASE/failures.jsonl（结构化，供团队/脚本消费）；
#   2. 刷新 $BASE/failures.md（最近 20 条，发布到 VPS 状态页）；
#   3. 若配置了 webhook（UNSTABLE_ALERT_WEBHOOK 或 UNSTABLE_ALERT_WEBHOOK_FILE 文件），
#      POST JSON（兼容 ntfy / 通用 webhook；Telegram bot 用 /bot<token>/sendMessage 时见 RUNBOOK）；
#   4. 永远把告警打到 stderr（journal 可查）；webhook 失败只记录、不影响构建。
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
    -h|--help) sed -n '2,16p' "$0"; exit 0 ;;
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

REC=$(printf '{"ts":"%s","stage":"%s","pkg":"%s","error":"%s","exit":"%s","rev":"%s","log":"%s","status_url":"%s"}' \
  "$TS" "$(esc "$STAGE")" "$(esc "$PKG")" "$(esc "$SHORT")" "$(esc "$EXITCODE")" "$(esc "$REV")" \
  "$(esc "$LOGPATH")" "$(esc "$STATUS_URL")")
printf '%s\n' "$REC" >> "$BASE/failures.jsonl"

# failures.md：最近 20 条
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
    "",
    "| 时间(UTC) | 阶段 | 包 | 退出码 | 错误首行 | rev | 日志 |",
    "|---|---|---|---|---|---|---|",
]
for r in reversed(rows):
    err = (r.get("error") or "").replace("|", "\\|")[:140]
    lines.append(f"| {r.get('ts','')} | {r.get('stage','')} | {r.get('pkg','-')} | {r.get('exit','-')} | {err} | {r.get('rev','-')} | {r.get('log','-')} |")
with open(out, "w") as f:
    f.write("\n".join(lines) + "\n")
PY

TEXT="[unstable 构建失败] 阶段=${STAGE} 包=${PKG:-<service>} 退出=${EXITCODE:-?} 错误=${SHORT:-<无首行>} 状态页=${STATUS_URL} 失败台账=${FAIL_URL}"
echo "ALERT $TEXT" >&2

if [ -n "$WEBHOOK" ]; then
  BODY=$(printf '{"text":"%s","stage":"%s","pkg":"%s","error":"%s","exit":"%s","rev":"%s","status_url":"%s"}' \
    "$(esc "$TEXT")" "$(esc "$STAGE")" "$(esc "$PKG")" "$(esc "$SHORT")" "$(esc "$EXITCODE")" \
    "$(esc "$REV")" "$(esc "$STATUS_URL")")
  if curl -fsS --max-time 10 -X POST -H 'Content-Type: application/json' --data "$BODY" "$WEBHOOK" >/dev/null 2>&1; then
    echo "ALERT_WEBHOOK_OK" >&2
  else
    echo "ALERT_WEBHOOK_FAIL（已记录台账，不阻断构建）" >&2
  fi
else
  echo "ALERT_WEBHOOK_SKIPPED（未配置 webhook；台账已写）" >&2
fi
exit 0
