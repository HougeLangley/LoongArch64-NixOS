#!/usr/bin/env bash
# test-check-lag.sh —— check-lag.sh 的自测：临时仓库夹具模拟「落后 ≤7 天」与「>7 天」两种情况。
# 只有 >7 天触发告警（以 --alert-cmd 占位验证接线；--dry-run 验证不发送）。
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
T=/tmp/test-check-lag; rm -rf "$T"; mkdir -p "$T"
UNDER_TEST="$HERE/check-lag.sh"
# 部署语义包装：与模块 mk 同款（set -euo pipefail + 脚本内容）——自测在真实部署语义下跑
DEPLOYED="$T/loongarch64nix-deployed-check-lag"
mkdir -p "$T"
make_deployed() { { echo 'set -euo pipefail'; cat "$UNDER_TEST"; } > "$DEPLOYED"; chmod +x "$DEPLOYED"; }
PASS=0; FAIL=0
ok()  { PASS=$((PASS+1)); echo "ok $PASS - $1"; }
bad() { FAIL=$((FAIL+1)); echo "FAIL $FAIL - $1"; }

now=$(date +%s)

# 夹具 1：检出树 HEAD 落后 3 天（在阈值内）
git init -q "$T/src3" && cd "$T/src3" && git config user.email t@t && git config user.name t
echo a > a.txt; git add a.txt
GIT_COMMITTER_DATE="$now" git commit -qm "HEAD today; system built 3 days ago"
mkdir -p "$T/sys3"; touch -d "@$((now - 1 * 86400))" "$T/sys3"

out=$(make_deployed; bash "$DEPLOYED" --src-dir "$T/src3" --system-path "$T/sys3" --dry-run 2>&1); rc=$?
if [ "$rc" = "0" ] && ! printf '%s' "$out" | grep -q "将发送告警"; then ok "落后 3 天（阈值内）：rc=0 且不告警"; else bad "落后 3 天（rc=$rc out=$out）"; fi

# 夹具 2：检出树 HEAD 落后 10 天（超阈值）——运行系统代次停在 10 天前
git init -q "$T/src10" && cd "$T/src10" && git config user.email t@t && git config user.name t
echo b > b.txt; git add b.txt
GIT_COMMITTER_DATE="$now" git commit -qm "HEAD today; system built 10 days ago"
mkdir -p "$T/sys10"; touch -d "@$((now - 10 * 86400))" "$T/sys10"

out=$(make_deployed; bash "$DEPLOYED" --src-dir "$T/src10" --system-path "$T/sys10" --dry-run 2>&1); rc=$?
if [ "$rc" = "0" ] && printf '%s' "$out" | grep -q "将发送告警" && printf '%s' "$out" | grep -q "10 天"; then ok "落后 10 天（超阈值）：dry-run 打印告警内容且不发送"; else bad "落后 10 天 dry-run（rc=$rc）"; fi

# 接线验证：超阈值时 --alert-cmd 占位被调用
sent=$(make_deployed; bash "$DEPLOYED" --src-dir "$T/src10" --system-path "$T/sys10" --alert-cmd "echo SENT" 2>&1 | grep -c "SENT")
if [ "$sent" -ge 1 ]; then ok "超阈值：--alert-cmd 接线被调用"; else bad "接线未验证"; fi

# 默认路径（部署态）：UNSTABLE_NOTIFY 指向占位脚本 → 默认发送被调用
fake_notify="$T/fake-notify"; printf '#!/usr/bin/env bash\necho FAKE_LAG_NOTIFY: "$*"\n' > "$fake_notify"; chmod +x "$fake_notify"
make_deployed
out=$(UNSTABLE_NOTIFY="$fake_notify" bash "$DEPLOYED" --src-dir "$T/src10" --system-path "$T/sys10" 2>&1 | grep -c "FAKE_LAG_NOTIFY")
if [ "$out" -ge 1 ]; then ok "默认路径（UNSTABLE_NOTIFY 部署注入）发送被调用"; else bad "默认路径发送未被调用"; fi
# 未设置 UNSTABLE_NOTIFY：非零退出+提示
out=$(make_deployed; bash "$DEPLOYED" --src-dir "$T/src10" --system-path "$T/sys10" 2>&1); rc=$?
if [ "$rc" -ne 0 ] && printf '%s' "$out" | grep -q "告警链路未配置"; then ok "未配置链路：非零退出且明示提示"; else bad "未配置链路（rc=$rc）"; fi

# 异常分支：检出树不可读 → 告警「无法判断」且非零退出
out=$(make_deployed; bash "$DEPLOYED" --src-dir "$T/nonexistent" --system-path "$T/sys10" --dry-run 2>&1); rc=$?
if [ "$rc" -ne 0 ] && printf '%s' "$out" | grep -q "无法判断"; then ok "检出树不可读：报「无法判断」且非零退出"; else bad "异常分支（rc=$rc）"; fi

# 重启场景：代次档很旧（10 天前）、但 /run/current-system 很新（模拟开机重建）——仍按代次档判定，要告警
mkdir -p "$T/profile-old" "$T/run-current-fake"
touch -d "@$((now - 10 * 86400))" "$T/profile-old"
touch -d "@$now" "$T/run-current-fake"
out=$(make_deployed; bash "$DEPLOYED" --src-dir "$T/src10" --system-path "$T/profile-old" --dry-run 2>&1); rc=$?
if [ "$rc" = "0" ] && printf '%s' "$out" | grep -q "将发送告警"; then ok "重启场景：按代次档时间判定仍告警"; else bad "重启场景（rc=$rc）"; fi
# 阈值内不误报的另一例：运行系统比检出树还新（behind 为负）
mkdir -p "$T/sysnew"; touch -d "@$now" "$T/sysnew"
out=$(make_deployed; bash "$DEPLOYED" --src-dir "$T/src10" --system-path "$T/sysnew" --dry-run 2>&1); rc=$?
if [ "$rc" = "0" ] && ! printf '%s' "$out" | grep -q "将发送告警"; then ok "运行系统比树还新（负差值）：不误报"; else bad "负差值（rc=$rc）"; fi

echo
echo "===== 自测结果：$PASS 过 / $FAIL 失败 ====="
[ "$FAIL" = "0" ] && echo "SELFTEST_ALL_OK" || echo "SELFTEST_HAS_FAILURE"
exit "$FAIL"
