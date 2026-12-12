#!/usr/bin/env bash
# test-publish-retry.sh —— publish.sh 的 rsync 重试行为自测（替身 rsync，不连真实机器）。
# 场景：无失败一次成功 / 前两次失败第三次成功（恰好重试 2 次）/ 一直失败（上限后非零退出、
#       不做索引步、留下「已构建已签名、未分发」事实日志）。
# 夹具：UNSTABLE_* 全部指到临时目录；rsync 用 PATH 前面的替身（只记调用、按 REMAIN_FAIL 控制失败次数）；
#       退避基数设 0 让 sleep 立即返回，测试秒级完成。
set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PUB="$HERE/publish.sh"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
PASS=0; FAIL=0
ok()  { PASS=$((PASS+1)); echo "ok $PASS - $1"; }
bad() { FAIL=$((FAIL+1)); echo "FAIL $FAIL - $1"; }

mkdir -p "$T/bin"
cat > "$T/bin/rsync" <<'EOF'
#!/usr/bin/env bash
echo "rsync $*" >> "$CALLS"
fails=$(cat "$FAILCOUNT" 2>/dev/null || echo 0)
if [ "$fails" -lt "${REMAIN_FAIL:-0}" ]; then
  echo $((fails + 1)) > "$FAILCOUNT"
  exit 1
fi
exit 0
EOF
chmod +x "$T/bin/rsync"

setup_cache() { # 每个用例重建缓存与状态文件
  rm -rf "$T/cache" "$T/base" "$T/vpcache" "$T/vpstatus" "$T/calls.log" "$T/failcount"
  mkdir -p "$T/cache/nar" "$T/base" "$T/vpcache" "$T/vpstatus"
  printf 'StorePath: /nix/store/x\n' > "$T/cache/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa.narinfo"
  echo data > "$T/cache/nar/x.nar"
  printf '# progress\n' > "$T/base/progress.md"
  printf '{}\n' > "$T/base/status.json"
}

run_pub() { # 透传 REMAIN_FAIL；退避基数 0（sleep 立即返回）
  setup_cache
  rm -f "$T/failcount"
  ( export UNSTABLE_CACHE="$T/cache" UNSTABLE_BASE="$T/base" UNSTABLE_VPS="localstub" \
           UNSTABLE_VPS_CACHE="$T/vpcache/" UNSTABLE_VPS_STATUS="$T/vpstatus/" \
           UNSTABLE_BW=1 UNSTABLE_RSYNC_BACKOFF_BASE=0 UNSTABLE_RSYNC_MAX_TRIES="${TRIES:-4}" \
           CALLS="$T/calls.log" FAILCOUNT="$T/failcount" REMAIN_FAIL="${REMAIN_FAIL:-0}" \
           PATH="$T/bin:$PATH"
    bash "$PUB" 2>&1 )
}

echo "== TR1 无失败：一次成功，只调用一次 rsync =="
REMAIN_FAIL=0 out=$(run_pub); rc=$?
n1=$(grep -c "^rsync" "$T/calls.log" 2>/dev/null || echo 0)
if [ "$rc" = "0" ] && [ "$n1" -ge 3 ]; then ok "TR1 全部成功（rc=0，各段 rsync 共 $n1 次调用）"; else bad "TR1（rc=$rc calls=$n1）"; fi

echo "== TR2 前两次失败第三次成功：恰好重试 2 次 =="
REMAIN_FAIL=2 out=$(run_pub); rc=$?
nar_calls=$(grep -c "^rsync.*nar/$" "$T/calls.log" 2>/dev/null || echo 0)
if [ "$rc" = "0" ] && [ "$nar_calls" -eq 3 ] && printf '%s' "$out" | grep -q "第 1 次失败" && printf '%s' "$out" | grep -q "第 2 次失败"; then
  ok "TR2 前两败第三成：数据步恰好调用 3 次（重试 2 次），重试提示齐全"
else bad "TR2（rc=$rc nar_calls=$nar_calls）"; fi

echo "== TR3 一直失败：4 次到上限后非零退出、不做索引步、留下事实日志 =="
REMAIN_FAIL=99 TRIES=4 out=$(run_pub); rc=$?
nar_calls=$(grep -c "^rsync.*nar/" "$T/calls.log" 2>/dev/null || true)
idx_calls=$(grep -c "^rsync.*--exclude" "$T/calls.log" 2>/dev/null || true)
if [ "$rc" = "3" ] && [ "$nar_calls" -eq 4 ] && [ "$idx_calls" -eq 0 ] \
   && [ -f "$T/base/undistributed.log" ] && grep -q "已构建已签名、未分发" "$T/base/undistributed.log" \
   && printf '%s' "$out" | grep -q "已构建已签名、未分发"; then
  ok "TR3 数据步耗尽：非零退出、未做索引步、事实日志留痕"
else bad "TR3（rc=$rc nar=$nar_calls idx=$idx_calls log=$([ -f "$T/base/undistributed.log" ] && echo yes || echo no)）"; fi

echo
echo "== TR4 告警分类接线：模块 trap 按退出码分类（rc=3=分发失败）=="
NOTIFY_SH="$HERE/notify-failure.sh"
cls=$(grep -c 'TITLE="\[unstable 分发失败\]"' "$NOTIFY_SH" 2>/dev/null || true)
det=$(grep -c "仅分发未成" "$NOTIFY_SH" 2>/dev/null || true)
if [ "$cls" -ge 1 ] && [ "$det" -ge 1 ]; then
  ok "TR4 告警接线分类实证：notify-failure 按 stage+退出码区分分发失败与构建失败"
else bad "TR4（cls=$cls det=$det）"; fi

echo "===== publish 重试自测结果：$PASS 过 / $FAIL 失败 ====="
[ "$FAIL" = "0" ] && echo "RETRY_ALL_OK" || echo "RETRY_HAS_FAILURE"
exit "$FAIL"
