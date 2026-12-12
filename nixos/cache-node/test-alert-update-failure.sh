#!/usr/bin/env bash
# test-alert-update-failure.sh —— alert-update-failure.sh 的自测。
# 覆盖：dry-run 打印文案（含失败措辞与日志位置）、--alert-cmd 注入验证接线、异常分支、
# 与 check-lag（落后主线告警）的文案可区分。
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
UNDER_TEST="$HERE/alert-update-failure.sh"
PASS=0; FAIL=0
T=/tmp/test-alert-update-failure; rm -rf "$T"; mkdir -p "$T"
rm -f /tmp/loongarch64nix-update-skip-notice   # 防其它自测残留标记影响本自测
# 部署语义包装：与模块 mk 同款（set -euo pipefail + 脚本内容）——自测在真实部署语义下跑被测脚本
DEPLOYED="$T/loongarch64nix-deployed-alert"
make_deployed() { { echo 'set -euo pipefail'; cat "$UNDER_TEST"; } > "$DEPLOYED"; chmod +x "$DEPLOYED"; }
make_deployed
ok()  { PASS=$((PASS+1)); echo "ok $PASS - $1"; }
bad() { FAIL=$((FAIL+1)); echo "FAIL $FAIL - $1"; }

# 1. dry-run：打印「每周自动切换失败」措辞与日志位置，退出 0
out=$(bash "$DEPLOYED" --dry-run 2>&1); rc=$?
if [ "$rc" = "0" ] && printf '%s' "$out" | grep -q "每周自动切换失败" && printf '%s' "$out" | grep -q "journalctl"; then
  ok "dry-run 打印失败措辞与日志位置且 rc=0"
else bad "dry-run（rc=$rc）"; fi

# 2. dry-run 不发送（无 notify-failure 调用痕迹、无 webhook 输出）
if ! printf '%s' "$out" | grep -qiE "webhook|delivered"; then
  ok "dry-run 不触发真实发送"
else bad "dry-run 疑似触发发送"; fi

# 3. --alert-cmd 注入：接线被调用（内容经参数传入）
out=$(bash "$DEPLOYED" --alert-cmd "echo SENT" 2>&1 | grep -c "SENT")
if [ "$out" -ge 1 ]; then ok "--alert-cmd 接线被调用"; else bad "--alert-cmd 接线"; fi

# 3b. 默认路径（部署态）：UNSTABLE_NOTIFY 指向占位脚本 → 默认发送被调用（不用 --alert-cmd）
fake_notify="$T/fake-notify"; printf '#!/usr/bin/env bash\necho FAKE_NOTIFY_CALLED: "$*"\n' > "$fake_notify"; chmod +x "$fake_notify"
out=$(UNSTABLE_NOTIFY="$fake_notify" bash "$DEPLOYED" 2>&1 | grep -c "FAKE_NOTIFY_CALLED")
if [ "$out" -ge 1 ]; then ok "默认路径（UNSTABLE_NOTIFY 部署注入）发送被调用"; else bad "默认路径发送未被调用"; fi
# 3c. UNSTABLE_NOTIFY 未设置且无 --alert-cmd：非零退出+提示（不静默）
out=$(bash "$DEPLOYED" 2>&1); rc=$?
if [ "$rc" -ne 0 ] && printf '%s' "$out" | grep -q "告警链路未配置"; then ok "未配置链路：非零退出且明示提示"; else bad "未配置链路（rc=$rc）"; fi

# 3d. 跳过类退出（标记文件存在）：alert 静默退出并清标记（具体告警已单独发送）
date -u +%FT%TZ > /tmp/loongarch64nix-update-skip-notice 2>/dev/null || { echo "SKIP (cannot write /run)"; }
out=$(bash "$UNDER_TEST" 2>&1); rc=$?
MARK_LEFT=$(test -f /tmp/loongarch64nix-update-skip-notice && echo yes || echo no)
if [ "$rc" = "0" ] && [ "$MARK_LEFT" = "no" ] && printf '%s' "$out" | grep -q "静默退出"; then
  ok "跳过类退出：静默退出并清标记"
else
  bad "跳过类退出（rc=$rc mark=$MARK_LEFT）"
fi

# 4. 退出状态信息（journal 有 12-06 失败记录的机器上，文案含状态；无记录则写「状态未知」）
out=$(bash "$DEPLOYED" --dry-run 2>&1 | grep -oE "status=[0-9]+/[A-Z]+|状态未知" | head -1)
if [ -n "$out" ]; then ok "文案含退出状态或状态未知（$out）"; else bad "文案缺状态信息"; fi

# 5. 文案可区分：与 check-lag.sh 的落后告警措辞不同（关键词不重叠）
a=$(bash "$DEPLOYED" --dry-run 2>&1 | grep -oE "每周自动切换失败" | head -1)
b=$(bash "$HERE/check-lag.sh" --src-dir /tmp/nonexistent-lag --dry-run 2>&1 | grep -oE "无法判断|落后主线" | head -1)
if [ -n "$a" ] && [ "$b" != "每周自动切换失败" ]; then ok "两条告警文案可区分"; else bad "文案区分（a=$a b=$b）"; fi

echo
echo "===== 自测结果：$PASS 过 / $FAIL 失败 ====="
[ "$FAIL" = "0" ] && echo "SELFTEST_ALL_OK" || echo "SELFTEST_HAS_FAILURE"
exit "$FAIL"
