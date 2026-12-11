#!/usr/bin/env bash
# notify-failure.sh 的离线夹具测试（#91）：
# 用 stub curl 模拟 webhook 接口的三种结果，验证台账记录里的 delivery/http 字段
# 与「webhook 地址不外泄」的约定；全程不访问真实 webhook。
#
# 用法：bash test-alert.sh ；输出 PASS/FAIL 汇总，全部通过退出码为 0。
set -uo pipefail

PASS=0; FAIL=0
ok()  { PASS=$((PASS+1)); echo "  PASS: $1"; }
bad() { FAIL=$((FAIL+1)); echo "  FAIL: $1"; }

T=$(mktemp -d /tmp/test-alert.XXXXXX)
trap 'rm -rf "$T"' EXIT
SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
NOTIFY="$SCRIPT_DIR/notify-failure.sh"
[ -f "$NOTIFY" ] || { echo "找不到 $NOTIFY"; exit 1; }

mkstub() { # $1=行为：ok|fail|hang
  mkdir -p "$T/bin"
  cat > "$T/bin/curl" <<'STUB'
#!/bin/sh
# stub curl：记录被调用的参数（不含地址），按 STUB_BEHAVIOR 返回
STUB_LOG="${STUB_LOG:-/dev/null}"
LAST=""
for a in "$@"; do LAST="$a"; done
echo "curl-called args=$(printf '%s' "$*" | sed 's/[[:space:]]/ /g')" >> "$STUB_LOG"
# 校验 URL 不含在输出里（只打印方法信息）
case "${STUB_BEHAVIOR:-ok}" in
  ok)   printf '200' ;;
  fail) printf '500' ;;
  hang) sleep 20 ;;
esac
exit 0
STUB
  chmod +x "$T/bin/curl"
}

run_case() { # $1=名称 $2=行为(ok|fail) $3=期望delivery $4=期望http
  local name="$1" beh="$2" wantd="$3" wanth="$4"
  local base="$T/base-$name"
  STUB_BEHAVIOR="$beh" STUB_LOG="$T/stub-$name.log" \
    PATH="$T/bin:$PATH" UNSTABLE_BASE="$base" \
    UNSTABLE_ALERT_WEBHOOK="http://stub-webhook.invalid/alert-TOKEN" \
    UNSTABLE_ALERT_WEBHOOK_FILE="/nonexistent" \
    bash "$NOTIFY" --stage build --pkg "夹具$name" --error "fixture error line" --exit 1 >/dev/null 2>"$T/stderr-$name.log"
  local rec; rec=$(tail -n 1 "$base/failures.jsonl")
  python3 - "$rec" "$wantd" "$wanth" <<'PY' && ok "$name：delivery/http 符合预期" || bad "$name：delivery/http 不符（$rec）"
import json,sys
r=json.loads(sys.argv[1])
assert r["delivery"]==sys.argv[2], f'delivery={r["delivery"]}'
assert r["http"]==sys.argv[3], f'http={r["http"]}'
assert r["stage"]=="build" and r["pkg"].startswith("夹具")
PY
  # webhook 地址不外泄：stderr 与 failures.md 不得出现地址或令牌
  if grep -qE 'stub-webhook|TOKEN' "$T/stderr-$name.log" "$base/failures.md" "$base/failures.jsonl"; then
    bad "$name：webhook 地址或令牌外泄"
  else
    ok "$name：webhook 地址/令牌未外泄"
  fi
}

echo "== 情形 A：webhook 返回 2xx =="
mkstub
run_case "A" "ok" "ok" "200"

echo "== 情形 B：webhook 返回 5xx =="
run_case "B" "fail" "fail" "500"

echo "== 情形 C：curl 进程级失败（域名无法解析）=="
cat > "$T/bin/curl" <<'STUB'
#!/bin/sh
# 真实 curl 在进程级失败（DNS 解析失败等）时 stdout 为空、非零退出——照此模拟
exit 6
STUB
chmod +x "$T/bin/curl"
base="$T/base-C"
PATH="$T/bin:$PATH" UNSTABLE_BASE="$base" \
  UNSTABLE_ALERT_WEBHOOK="http://stub-webhook.invalid/alert-TOKEN" \
  UNSTABLE_ALERT_WEBHOOK_FILE="/nonexistent" \
  bash "$NOTIFY" --stage service --pkg "夹具C" --error "fixture" >/dev/null 2>/dev/null
rec=$(tail -n 1 "$base/failures.jsonl")
python3 - "$rec" <<'PY' && ok "情形 C：进程级失败 delivery=fail 且 http=curl_error" || bad "情形 C：不符（$rec）"
import json,sys
r=json.loads(sys.argv[1])
assert r["delivery"]=="fail", r["delivery"]
assert r["http"]=="curl_error", r["http"]
PY

echo "== 情形 D：未配置 webhook =="
base="$T/base-D"
UNSTABLE_BASE="$base" UNSTABLE_ALERT_WEBHOOK="" UNSTABLE_ALERT_WEBHOOK_FILE="/nonexistent" \
  bash "$NOTIFY" --stage service --pkg "夹具D" --error "fixture" >/dev/null 2>/dev/null
rec=$(tail -n 1 "$base/failures.jsonl")
python3 - "$rec" <<'PY' && ok "情形 D：delivery=skipped" || bad "情形 D：不符（$rec）"
import json,sys
r=json.loads(sys.argv[1])
assert r["delivery"]=="skipped"
assert r["http"]=="-"
PY

echo "== 情形 E：failures.md 含触达列且兼容老格式记录 =="
echo '{"ts":"2026-12-04T00:00:00Z","stage":"build","pkg":"old","error":"legacy record","exit":"1","rev":"r","log":"l","status_url":"u"}' >> "$T/base-D/failures.jsonl"
UNSTABLE_BASE="$T/base-D" UNSTABLE_ALERT_WEBHOOK="" UNSTABLE_ALERT_WEBHOOK_FILE="/nonexistent" \
  bash "$NOTIFY" --stage service --pkg "夹具E" --error "fixture" >/dev/null 2>/dev/null
grep -q '| 触达 |' "$T/base-D/failures.md" && grep -q ' legacy record ' "$T/base-D/failures.md" \
  && ok "情形 E：failures.md 含触达列且老记录正常渲染" \
  || bad "情形 E：failures.md 异常"

echo ""
echo "汇总：PASS=$PASS FAIL=$FAIL"
[ "$FAIL" -eq 0 ]
