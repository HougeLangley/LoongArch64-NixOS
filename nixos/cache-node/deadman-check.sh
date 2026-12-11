#!/usr/bin/env bash
# 分发服务器「失联报警」（#91）：笔记本管线（rev-check、构建、签名、发布、巡检、告警）
# 全在笔记本上跑；笔记本若夜间掉线或宕机，所有定时任务都不跑，而「没有告警」和
# 「一切正常」看起来一模一样。本脚本在分发服务器（VPS）上运行，检查状态页状态文件的
# 更新时间：超过阈值（默认 26 小时）未更新，就通过同一条 webhook 告警链路报警并留账。
#
# 用法：
#   deadman-check.sh [--dry-run] [--status-dir DIR] [--max-age-hours N]
# 行为：
#   1. 对每个状态文件（默认 status.json、unstable-build.json）取「更新时间」：
#      优先读 JSON 里的时间字段（checked_at / updated_at），读不到用文件 mtime 兜底；
#   2. 超过 --max-age-hours 未更新（或文件缺失、JSON 损坏）判定为「失联」；
#   3. 失联时：通过 webhook 发一条告警（同 #81/#91 的链路），追加记录到
#      $STATUS_DIR/deadman-alerts.jsonl（含 delivery/http 字段，与 notify-failure.sh 同口径），
#      并刷新 $STATUS_DIR/deadman.json 快照（本身随状态页公开，可供外部再监视）；
#   4. 一切正常时：只刷新 deadman.json 快照。
#   --dry-run：只打印判定和将要发送的告警内容，不发送、不写任何文件（演练模式）。
# 注意：全程不打印 webhook 地址和任何令牌。
set -uo pipefail

STATUS_DIR=${DEADMAN_STATUS_DIR:-/srv/http/status}
MAX_AGE_HOURS=${DEADMAN_MAX_AGE_HOURS:-26}
DRY=0
FILES=${DEADMAN_FILES:-"status.json unstable-build.json"}
STATUS_URL=${DEADMAN_STATUS_URL:-https://loongarch64nix.homebrewloongarch64.site/status/}
WEBHOOK=${UNSTABLE_ALERT_WEBHOOK:-}
WEBHOOK_FILE=${UNSTABLE_ALERT_WEBHOOK_FILE:-/etc/nix/loongarch64nix-unstable-webhook}

while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) DRY=1; shift ;;
    --status-dir) STATUS_DIR="$2"; shift 2 ;;
    --max-age-hours) MAX_AGE_HOURS="$2"; shift 2 ;;
    -h|--help) sed -n '2,21p' "$0"; exit 0 ;;
    *) echo "未知参数：$1" >&2; exit 2 ;;
  esac
done

NOW=${DEADMAN_NOW:-$(date -u +%s)}
MAX_AGE_SEC=$((MAX_AGE_HOURS * 3600))

esc() { printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g'; }

# 读单个文件的更新时间（epoch）：JSON 时间字段优先，mtime 兜底
file_ts() { # $1=路径；输出 epoch 或空串
  local f="$1"
  [ -f "$f" ] || return 1
  python3 - "$f" <<'PY' 2>/dev/null || stat -c %Y "$f" 2>/dev/null || true
import json, sys, datetime
p = sys.argv[1]
try:
    with open(p) as fh:
        d = json.load(fh)
except Exception:
    sys.exit(1)
for key in ("checked_at", "updated_at"):
    v = d.get(key)
    if isinstance(v, str) and v:
        try:
            dt = datetime.datetime.fromisoformat(v.replace("Z", "+00:00"))
            print(int(dt.timestamp()))
            sys.exit(0)
        except ValueError:
            pass
sys.exit(1)
PY
}

STALE_ITEMS=""
RESULTS=""
for name in $FILES; do
  f="$STATUS_DIR/$name"
  ts=$(file_ts "$f" | tail -n 1)
  if ! printf '%s' "$ts" | grep -qE '^[0-9]+$'; then
    age_h="缺失或损坏"
    stale=1; age_sec=-1; ts=0
  else
    age_sec=$((NOW - ts))
    age_h=$((age_sec / 3600))
    [ "$age_sec" -gt "$MAX_AGE_SEC" ] && stale=1 || stale=0
  fi
  RESULTS="${RESULTS}${name}|${ts}|${age_sec}|${stale}|${age_h}\n"
  if [ "$stale" -eq 1 ]; then
    if [ "$age_sec" -eq -1 ]; then
      STALE_ITEMS="${STALE_ITEMS}${name}（缺失或损坏，阈值 ${MAX_AGE_HOURS}h）；"
    else
      STALE_ITEMS="${STALE_ITEMS}${name}（已 ${age_h}h 未更新，阈值 ${MAX_AGE_HOURS}h）；"
    fi
  fi
done

TS_ISO=$(date -u -d "@$NOW" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u +%Y-%m-%dT%H:%M:%SZ)

if [ -n "$STALE_ITEMS" ]; then
  MSG="[unstable 状态页失联] $STALE_ITEMS 笔记本管线可能已失联——「没有告警」不再等于「一切正常」。状态页=${STATUS_URL}"
else
  MSG=""
fi

if [ "$DRY" -eq 1 ]; then
  echo "DRY-RUN（演练模式，不发送、不写文件）"
  printf '%b' "$RESULTS" | while IFS='|' read -r n t a s h; do
    [ -z "$n" ] && continue
    if [ "$s" = "1" ]; then
      if [ "$a" = "-1" ]; then echo "  判定：$n 过期（缺失或损坏）"; else echo "  判定：$n 过期（${h}h 未更新）"; fi
    else
      echo "  判定：$n 新鲜（${h}h 内更新过）"
    fi
  done
  if [ -n "$MSG" ]; then echo "  将发送告警：$MSG"; echo "WOULD_ALERT"; else echo "  无需告警：全部新鲜"; fi
  exit 0
fi

# webhook 配置：环境变量优先；否则读 0600 文件（可含 token，不入仓库）
if [ -z "$WEBHOOK" ] && [ -r "$WEBHOOK_FILE" ]; then
  WEBHOOK=$(tr -d '[:space:]' < "$WEBHOOK_FILE")
fi
CONFIGURED=0
[ -n "$WEBHOOK" ] && CONFIGURED=1

DELIVERY="skipped"; HTTP="-"
if [ -n "$MSG" ]; then
  echo "ALERT $MSG" >&2
  if [ -n "$WEBHOOK" ]; then
    BODY=$(printf '{"text":"%s","stage":"deadman","pkg":"status-page","error":"%s","exit":"","rev":"","status_url":"%s"}' \
      "$(esc "$MSG")" "$(esc "$STALE_ITEMS")" "$(esc "$STATUS_URL")")
    HTTP_RAW=$(curl -sS --max-time 10 -o /dev/null -w '%{http_code}' -X POST \
      -H 'Content-Type: application/json' --data "$BODY" "$WEBHOOK" 2>/dev/null || true)
    if printf '%s' "$HTTP_RAW" | grep -qE '^[0-9]{3}$'; then HTTP="$HTTP_RAW"; else HTTP="curl_error"; fi
    case "$HTTP" in 2*) DELIVERY="ok" ;; *) DELIVERY="fail" ;; esac
    echo "ALERT_WEBHOOK_${DELIVERY^^}（http=$HTTP）" >&2
  else
    echo "ALERT_WEBHOOK_SKIPPED（未配置 webhook）" >&2
  fi
  mkdir -p "$STATUS_DIR"
  printf '{"ts":"%s","check":"deadman","stale":"%s","delivery":"%s","http":"%s"}\n' \
    "$TS_ISO" "$(esc "$STALE_ITEMS")" "$DELIVERY" "$HTTP" \
    >> "$STATUS_DIR/deadman-alerts.jsonl"
fi

# 刷新快照（随状态页公开：外部也能看到「失联检查本身还在跑」与上次告警触达情况）
RESULTS_FILE=$(mktemp "${TMPDIR:-/tmp}/deadman-results.XXXXXX")
printf '%b' "$RESULTS" > "$RESULTS_FILE"
python3 - "$STATUS_DIR/deadman.json" "$TS_ISO" "$MAX_AGE_HOURS" "$DELIVERY" "$HTTP" "$RESULTS_FILE" "$CONFIGURED" <<'PY' || echo "WARN：deadman.json 快照写入失败" >&2
import json, sys
out, ts, max_age_h, delivery, http, results_file, configured = sys.argv[1:8]
rows = []
with open(results_file) as fh:
    for line in fh:
        line = line.strip()
        if not line:
            continue
        n, t, a, s, h = line.split("|")
        rows.append({
            "file": n,
            "ts_epoch": int(t),
            "age_hours": int(h) if h.lstrip("-").isdigit() else None,
            "stale": s == "1",
        })
doc = {
    "checked_at": ts,
    "max_age_hours": int(max_age_h),
    "files": rows,
    "any_stale": any(r["stale"] for r in rows),
    "webhook_configured": configured == "1",
    "last_alert_delivery": delivery,
    "last_alert_http": http,
}
with open(out, "w") as f:
    json.dump(doc, f, ensure_ascii=False, indent=2)
    f.write("\n")
PY
rm -f "$RESULTS_FILE"

[ -n "$MSG" ] && exit 1 || exit 0
