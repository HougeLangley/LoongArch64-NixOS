#!/usr/bin/env bash
# notify-failure.sh 的离线夹具测试：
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


echo "== 情形 F：告警按原因分类（构建失败 vs 段末分发失败，2026-12-13 加） =="
# F1 构建失败：只发构建类
base="$T/base-F1"; mkdir -p "$base"
UNSTABLE_BASE="$base" UNSTABLE_ALERT_WEBHOOK="" UNSTABLE_ALERT_WEBHOOK_FILE="/nonexistent" \
  bash "$NOTIFY" --stage build --pkg "夹具F1" --error "compile failed" --exit 1 >/dev/null 2>"$T/stderr-F1.log"
grep -q '\[unstable 构建失败\]' "$T/stderr-F1.log" && ! grep -q '仅未分发' "$T/stderr-F1.log" \
  && ok "F1 构建失败：标题为构建失败、不含未分发说明" || bad "F1 构建失败：标题/说明不符"
python3 - "$base/failures.jsonl" <<'PY' && ok "F1 台账 class=build" || bad "F1 台账 class 不符"
import json,sys
r=json.loads(open(sys.argv[1]).readlines()[-1])
assert r["stage"]=="build" and r["class"]=="build", r
PY
# F2 段末分发失败（publish 退出码 3 + 事实日志）：只发分发类
base="$T/base-F2"; mkdir -p "$base"
printf '[2026-12-13T00:00:00Z] 数据步 rsync 耗尽重试：已构建已签名、未分发\n' > "$base/undistributed.log"
UNSTABLE_BASE="$base" UNSTABLE_ALERT_WEBHOOK="" UNSTABLE_ALERT_WEBHOOK_FILE="/nonexistent" \
  bash "$NOTIFY" --stage publish --pkg "夹具F2" --error "rsync exhausted" --exit 3 >/dev/null 2>"$T/stderr-F2.log"
grep -q '\[unstable 分发失败\]' "$T/stderr-F2.log" && grep -q '构建已完成、已签名，仅分发未成；下一次成功的发布会补上' "$T/stderr-F2.log" \
  && ! grep -q '\[unstable 构建失败\]' "$T/stderr-F2.log" \
  && ok "F2 分发失败：标题为分发失败、正文写明构建已完成仅未分发、不冒充构建失败" || bad "F2 分发失败：标题/正文不符"
python3 - "$base/failures.jsonl" <<'PY' && ok "F2 台账 class=publish 且带未分发说明" || bad "F2 台账 class/detail 不符"
import json,sys
r=json.loads(open(sys.argv[1]).readlines()[-1])
assert r["stage"]=="publish" and r["class"]=="publish", r
assert "仅分发未成" in r["detail"] and "下一次成功的发布会补上" in r["detail"], r
PY

# F5 状态页同步失败降级（publish-status，退出 0）：独立类别，不与分发失败/构建失败混淆
base="$T/base-F5"; mkdir -p "$base"
UNSTABLE_BASE="$base" UNSTABLE_ALERT_WEBHOOK="" UNSTABLE_ALERT_WEBHOOK_FILE="/nonexistent" \
  bash "$NOTIFY" --stage publish-status --pkg "夹具F5" --error "包已分发，仅状态页未更新：unstable-build.md" --exit 0 >/dev/null 2>"$T/stderr-F5.log"
grep -q '\[unstable 状态页未更新\]' "$T/stderr-F5.log" && grep -q '包已分发，仅状态页未更新；下一次成功的发布会补上' "$T/stderr-F5.log" \
  && ! grep -q '\[unstable 分发失败\]' "$T/stderr-F5.log" && ! grep -q '\[unstable 构建失败\]' "$T/stderr-F5.log" \
  && ok "F5 状态页未更新：独立类别标题与正文，不冒充分发失败/构建失败" || bad "F5 状态页未更新：标题/正文不符"
python3 - "$base/failures.jsonl" <<'PY' && ok "F5 台账 class=publish-status 且 detail 正确" || bad "F5 台账 class/detail 不符"
import json,sys
r=json.loads(open(sys.argv[1]).readlines()[-1])
assert r["stage"]=="publish-status" and r["class"]=="publish-status" and r["exit"]=="0", r
assert "包已分发，仅状态页未更新" in r["detail"] and "下一次成功的发布会补上" in r["detail"], r
PY
# F3 发布前检查失败（publish 退出码非 3）：发布类，不是构建失败
base="$T/base-F3"; mkdir -p "$base"
UNSTABLE_BASE="$base" UNSTABLE_ALERT_WEBHOOK="" UNSTABLE_ALERT_WEBHOOK_FILE="/nonexistent" \
  bash "$NOTIFY" --stage publish --pkg "夹具F3" --error "quota exceeded" --exit 1 >/dev/null 2>"$T/stderr-F3.log"
grep -q '\[unstable 发布失败\]' "$T/stderr-F3.log" && grep -q '发布前检查未通过' "$T/stderr-F3.log" \
  && ! grep -q '\[unstable 构建失败\]' "$T/stderr-F3.log" && ok "F3 发布前检查失败：单独文案、不冒充构建失败" || bad "F3 发布前检查失败：文案不符"
# F4 两者先后发生：各发各的（同一台账两条、类别不同）
base="$T/base-F4"; mkdir -p "$base"
UNSTABLE_BASE="$base" UNSTABLE_ALERT_WEBHOOK="" UNSTABLE_ALERT_WEBHOOK_FILE="/nonexistent" \
  bash "$NOTIFY" --stage build --pkg "夹具F4a" --error "pkg failed" --exit 1 >/dev/null 2>/dev/null
printf 'fact\n' > "$base/undistributed.log"
UNSTABLE_BASE="$base" UNSTABLE_ALERT_WEBHOOK="" UNSTABLE_ALERT_WEBHOOK_FILE="/nonexistent" \
  bash "$NOTIFY" --stage publish --pkg "夹具F4b" --error "rsync exhausted" --exit 3 >/dev/null 2>/dev/null
python3 - "$base/failures.jsonl" <<'PY' && ok "F4 两者同时：两条记录 class=build 与 publish 各发各的" || bad "F4 两者同时：记录不符"
import json,sys
rows=[json.loads(l) for l in open(sys.argv[1]) if l.strip()]
assert [r["class"] for r in rows]==["build","publish"], rows
PY

# F7 周更未就绪（weekly-readiness，退出 1）：独立类别，说明性告警
base="$T/base-F7"; mkdir -p "$base"
UNSTABLE_BASE="$base" UNSTABLE_ALERT_WEBHOOK="" UNSTABLE_ALERT_WEBHOOK_FILE="/nonexistent" \
  bash "$NOTIFY" --stage weekly-readiness --pkg "夹具F7" --error "缺 6 个路径" --exit 1 >/dev/null 2>"$T/stderr-F7.log"
grep -q '\[台式机周更未就绪\]' "$T/stderr-F7.log" && grep -q '周日照常会跳过本周' "$T/stderr-F7.log" \
  && ok "F7 周更未就绪：标题与后果说明正确" || bad "F7 周更未就绪：文案不符"
python3 - "$base/failures.jsonl" <<'PYCHK7' && ok "F7 台账 class=weekly-readiness" || bad "F7 台账 class 不符"
import json,sys
r=json.loads(open(sys.argv[1]).readlines()[-1])
assert r["class"]=="weekly-readiness" and r["stage"]=="weekly-readiness", r
PYCHK7
# F8 无法判断（weekly-readiness，退出 2）：不冒充缺产物
base="$T/base-F8"; mkdir -p "$base"
UNSTABLE_BASE="$base" UNSTABLE_ALERT_WEBHOOK="" UNSTABLE_ALERT_WEBHOOK_FILE="/nonexistent" \
  bash "$NOTIFY" --stage weekly-readiness --pkg "夹具F8" --error "分发服务器不可达" --exit 2 >/dev/null 2>"$T/stderr-F8.log"
grep -q '\[台式机周更无法判断\]' "$T/stderr-F8.log" && ! grep -qE '缺 [0-9]+ 个路径' "$T/stderr-F8.log" \
  && ok "F8 无法判断：标题正确、不报缺失数量" || bad "F8 无法判断：文案不符"
python3 - "$base/failures.jsonl" <<'PYCHK8' && ok "F8 台账 class=weekly-readiness-unable" || bad "F8 台账 class 不符"
import json,sys
r=json.loads(open(sys.argv[1]).readlines()[-1])
assert r["class"]=="weekly-readiness-unable", r
PYCHK8

echo ""
echo "汇总：PASS=$PASS FAIL=$FAIL"
[ "$FAIL" -eq 0 ]
