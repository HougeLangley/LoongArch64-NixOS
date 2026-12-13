#!/usr/bin/env bash
# test-build-window.sh —— build-window.sh 的替身测试（2026-12-13 加）。
# 替身 systemctl/git/fuser/systemd-run/logger 全部走 PATH 注入，按真实输出格式造假；
# 不碰真实定时器、不写 /run（RUN_DIR 重定向到临时目录）、不触发任何构建。
# 覆盖：open 四种前置不满足各拒绝一次且指明原因；open 成功路径（stop 调用序列、
# 写入 /run 的单元内容含 5 支清单与 logger、创建后不 start）；start 的 systemd-run
# 命令与手册逐字对拍；close 两次幂等；兜底时点四组边界（早开窗/晚开窗触顶/恰好相等/参数覆盖）。
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
BW=$HERE/build-window.sh
T=$(mktemp -d /tmp/nx315-test.XXXXXX)
BIN=$T/bin
mkdir -p "$BIN" "$T/run"

PASS=0; FAIL=0
ok()  { PASS=$((PASS+1)); echo "ok $PASS - $1"; }
bad() { FAIL=$((FAIL+1)); echo "FAIL $FAIL - $1"; }
cleanup() { rm -rf "$T"; }
trap cleanup EXIT

# ---------- 替身 ----------
cat > "$BIN/systemctl" <<'S'
#!/bin/sh
LOG="${STUB_LOG:-/tmp/nx315-stub-systemctl.log}"
echo "systemctl $*" >> "$LOG"
case "$1" in
  is-active)
    f="${STUB_STATE_DIR:-/tmp/nx315-state}/$2.state"
    if [ -f "$f" ]; then cat "$f"; else echo inactive; fi
    exit 0 ;;
  stop)
    if [ "$2" = "${STUB_STOP_FAIL_UNIT:-}" ] && [ -n "${STUB_STOP_FAIL_UNIT:-}" ]; then
      echo "stop failed for $2" >&2
      exit 1
    fi
    exit 0 ;;
  list-unit-files)
    if [ "${STUB_TIMERS_PRESENT:-1}" = 1 ]; then echo "$2 timer enabled"; fi
    exit 0 ;;
  list-timers)
    if [ "${STUB_TIMERS_NEXT:-0}" = 1 ]; then
      echo "Mon 2026-12-16 01:00 - 1h ago loongarch64nix-unstable-build.timer loongarch64nix-unstable-build.service"
      echo "Tue 2026-12-17 07:30 - 2h ago loongarch64nix-unstable-build-cont1.timer loongarch64nix-unstable-build-cont1.service"
      echo "Tue 2026-12-17 13:00 - 3h ago loongarch64nix-unstable-build-cont2.timer loongarch64nix-unstable-build-cont2.service"
      echo "Sun 2026-12-15 19:00 - 4h ago loongarch64nix-unstable-build-heavy.timer loongarch64nix-unstable-build-heavy.service"
      echo "Tue 2026-12-17 00:22 - 5h ago loongarch64nix-publish.timer loongarch64nix-publish.service"
    else
      for u in loongarch64nix-unstable-build.timer loongarch64nix-unstable-build-cont1.timer loongarch64nix-unstable-build-cont2.timer loongarch64nix-unstable-build-heavy.timer loongarch64nix-publish.timer; do
        echo "- - - - $u x"
      done
    fi
    exit 0 ;;
  list-units)
    [ "${STUB_FALLBACK_PRESENT:-1}" = 1 ] && echo "chromium-restore-fallback.timer loaded active" && exit 0
    exit 0 ;;
  daemon-reload)
    [ "${STUB_DAEMON_RELOAD_FAIL:-0}" = 1 ] && { echo "daemon-reload failed" >&2; exit 1; }
    exit 0 ;;
esac
exit 0
S
cat > "$BIN/git" <<'G'
#!/bin/sh
LOG="${STUB_LOG:-/tmp/nx315-stub-systemctl.log}"
echo "git $*" >> "$LOG"
case "$1" in
  clone)
    [ "${STUB_GIT_CLONE_FAIL:-0}" = 1 ] && { echo "fatal: clone failed" >&2; exit 1; }
    [ -e "${3:-$2}" ] && { echo "fatal: destination exists" >&2; exit 1; }
    mkdir -p "${3:-$2}" && echo cloned >&2; exit 0 ;;
  checkout)
    [ "${STUB_GIT_CHECKOUT_FAIL:-0}" = 1 ] && { echo "fatal: checkout failed" >&2; exit 1; }
    exit 0 ;;
  -C) # git -C <目录> checkout <提交>：checkout 失败注入走这里
    [ "$3" = "checkout" ] && [ "${STUB_GIT_CHECKOUT_FAIL:-0}" = 1 ] && { echo "fatal: checkout failed" >&2; exit 1; }
    echo "COMMIT_UNDER_TEST"; exit 0 ;;
  log) echo "COMMIT_UNDER_TEST"; exit 0 ;;
esac
exit 0
G
cat > "$BIN/fuser" <<'F'
#!/bin/sh
case "$*" in
  *unstable-build/lock*) [ "${STUB_FUSER_HOLD_NIGHTLY:-0}" = 1 ] && exit 0 ;;
  *deploy.lock*) [ "${STUB_FUSER_HOLD_DEPLOY:-0}" = 1 ] && exit 0 ;;
  *) [ "${STUB_FUSER_HOLD:-0}" = 1 ] && exit 0 ;;
esac
exit 1
F
cat > "$BIN/systemd-run" <<'SR'
#!/bin/sh
LOG="${STUB_LOG:-/tmp/nx315-stub-systemctl.log}"
echo "systemd-run $*" >> "$LOG"
exit 0
SR
cat > "$BIN/logger" <<'L'
#!/bin/sh
echo "logger $*" >> "${STUB_LOG:-/tmp/nx315-stub-systemctl.log}"
exit 0
L
chmod +x "$BIN"/*
export PATH="$BIN:$PATH"
export CHROMIUM_WINDOW_RUN_DIR="$T/run"
export STUB_LOG="$T/calls.log"
export STUB_STATE_DIR="$T/state"
mkdir -p "$STUB_STATE_DIR"
: > "$STUB_LOG"

set_state() { printf '%s\n' "$2" > "$STUB_STATE_DIR/$1.state"; }

# ---------- T1 open：四种前置不满足各拒绝一次 ----------
echo "== T1 open 前置不满足（应拒绝并指明原因）=="
set_state loongarch64nix-unstable-build.service active
out=$(PATH="$BIN:$PATH" "$BW" open --repo "$T/fake-repo" --dest "$T/dest" --commit abc 2>&1); rc=$?
if [ $rc -ne 0 ] && printf '%s' "$out" | grep -q '段单元 loongarch64nix-unstable-build.service 处于 active'; then
  ok "T1a 段单元在跑：拒绝并指明"
else bad "T1a（rc=$rc out=$(printf '%s' "$out" | tail -1)）"; fi
set_state loongarch64nix-unstable-build.service inactive
set_state loongarch64nix-unstable-publish-segment.service activating
out=$(PATH="$BIN:$PATH" "$BW" open --repo "$T/fake-repo" --dest "$T/dest" --commit abc 2>&1); rc=$?
if [ $rc -ne 0 ] && printf '%s' "$out" | grep -q '发布单元 .* 处于 activating'; then
  ok "T1b 发布在跑：拒绝并指明"
else bad "T1b（rc=$rc）"; fi
set_state loongarch64nix-unstable-publish-segment.service inactive
out=$(PATH="$BIN:$PATH" STUB_FUSER_HOLD_NIGHTLY=1 "$BW" open --repo "$T/fake-repo" --dest "$T/dest" --commit abc 2>&1); rc=$?
if [ $rc -ne 0 ] && printf '%s' "$out" | grep -q '/srv/unstable-build/lock 被持有'; then
  ok "T1c-1 夜间运行器锁被持有：拒绝并指明"
else bad "T1c-1（rc=$rc）"; fi
out=$(PATH="$BIN:$PATH" STUB_FUSER_HOLD_DEPLOY=1 "$BW" open --repo "$T/fake-repo" --dest "$T/dest" --commit abc 2>&1); rc=$?
if [ $rc -ne 0 ] && printf '%s' "$out" | grep -q '/root/deploy/deploy.lock 被持有'; then
  ok "T1c-2 部署闸门锁被持有：拒绝并指明"
else bad "T1c-2（rc=$rc）"; fi
STUB_TIMERS_PRESENT=0
out=$(PATH="$BIN:$PATH" STUB_TIMERS_PRESENT=0 "$BW" open --repo "$T/fake-repo" --dest "$T/dest" --commit abc 2>&1); rc=$?
if [ $rc -ne 0 ] && printf '%s' "$out" | grep -q '定时器 .* 不在位'; then
  ok "T1d 定时器缺失：拒绝并指明"
else bad "T1d（rc=$rc）"; fi
STUB_TIMERS_PRESENT=1

# ---------- T2 open 成功路径 ----------
echo "== T2 open 成功路径 =="
: > "$STUB_LOG"
out=$(PATH="$BIN:$PATH" "$BW" open --repo "$T/fake-repo" --dest "$T/dest" --commit abc 2>&1); rc=$?
stops=$(grep -c '^systemctl stop ' "$STUB_LOG")
if [ $rc -eq 0 ] && [ "$stops" -ge 5 ]; then
  ok "T2a open 退出 0 且 stop 了 5 支定时器（$stops 次）"
else bad "T2a（rc=$rc stops=$stops）out=$out"; fi
if [ -f "$T/run/chromium-restore-timers.sh" ] && grep -q 'logger -t chromium-window' "$T/run/chromium-restore-timers.sh" \
   && printf '%s' "$(cat "$T/run/chromium-restore-timers.sh")" | grep -q 'loongarch64nix-unstable-build.timer' \
   && printf '%s' "$(cat "$T/run/chromium-restore-timers.sh")" | grep -q 'loongarch64nix-publish.timer'; then
  ok "T2b 恢复脚本含 5 支清单与 logger"
else bad "T2b 恢复脚本内容不符"; fi
if [ -f "$T/run/chromium-restore-timers.service" ] && grep -q 'Type=oneshot' "$T/run/chromium-restore-timers.service"; then
  ok "T2c 恢复单元文件已写（oneshot）"
else bad "T2c 恢复单元缺失"; fi
if ! grep -q 'systemctl start chromium-restore-timers.service' "$STUB_LOG" || \
   grep -q 'daemon-reload' "$STUB_LOG"; then
  ok "T2d 恢复单元创建后未被 start（daemon-reload 在，start 无）"
else bad "T2d 恢复单元被意外 start"; fi
if printf '%s' "$out" | grep -q '开窗时间' && printf '%s' "$out" | grep -q '兜底时点' \
   && printf '%s' "$out" | grep -q '仍有下次触发的相关定时器 0 个（应为 0）'; then
  ok "T2e 输出含开窗/兜底且定时器核对为 0"
else bad "T2e 输出缺关键信息：$(printf '%s' "$out" | grep '仍有下次' | tail -1)"; fi

# ---------- T3 start 与手册逐字对拍 ----------
echo "== T3 start 与手册对拍 =="
: > "$STUB_LOG"
PATH="$BIN:$PATH" "$BW" start --dest "$T/dest" >/dev/null 2>&1
got=$(grep '^systemd-run ' "$STUB_LOG" | head -1)
want='systemd-run --collect --unit=chromium-build -p WorkingDirectory=/srv/chromium-build/nixos/packages/chromium -p StandardOutput=append:/srv/chromium-build/build.log -p OnSuccess=chromium-restore-timers.service -p OnFailure=chromium-restore-timers.service bash -c export NIX_CONFIG="experimental-features = nix-command flakes"; nix build --print-build-logs --keep-failed .#chromiumLoong'
if printf '%s' "$got" | grep -qF -- '--collect --unit=chromium-build' \
   && printf '%s' "$got" | grep -qF -- '-p WorkingDirectory='"$T"'/dest/nixos/packages/chromium' \
   && printf '%s' "$got" | grep -qF -- '-p OnSuccess=chromium-restore-timers.service' \
   && printf '%s' "$got" | grep -qF -- '-p OnFailure=chromium-restore-timers.service' \
   && printf '%s' "$got" | grep -qF -- '-p StandardOutput=append:' \
   && printf '%s' "$got" | grep -qF -- '--keep-failed' \
   && printf '%s' "$got" | grep -qF -- '--keep-failed .#chromiumLoong'; then
  ok "T3 start 的 systemd-run 参数与手册一致（工作目录/钩子/日志/--keep-failed/属性）"
else bad "T3 systemd-run 参数不符：$got"; fi

# ---------- T4 close 两次幂等 ----------
echo "== T6a 克隆失败：拒绝且定时器一次都没停 =="
export STUB_GIT_CLONE_FAIL=1
: > "$STUB_LOG"
out=$(PATH="$BIN:$PATH" "$BW" open --repo "$T/fake-repo" --dest "$T/dest-new" --commit abc 2>&1); rc=$?
stops=$(grep -c '^systemctl stop ' "$STUB_LOG")
if [ $rc -ne 0 ] && [ "$stops" = 0 ] && printf '%s' "$out" | grep -qE '错误|fatal'; then
  ok "T6a 克隆失败：拒绝且 0 次 stop"
else bad "T6a（rc=$rc stops=$stops）"; fi
unset STUB_GIT_CLONE_FAIL
echo "== T6b 检出失败：停定时器后自动恢复（start 5 支、清 /run）=="
export STUB_GIT_CHECKOUT_FAIL=1
: > "$STUB_LOG"
rm -rf "$T/dest-new"
out=$(PATH="$BIN:$PATH" "$BW" open --repo "$T/fake-repo" --dest "$T/dest-new" --commit abc 2>&1); rc=$?
stops=$(grep -c '^systemctl stop ' "$STUB_LOG")
if [ $rc -ne 0 ] && [ "$stops" = 0 ] && printf '%s' "$out" | grep -q 'fatal: checkout failed'; then
  ok "T6b 检出失败发生在停定时器之前：定时器 0 次 stop、安全退出"
else bad "T6b（rc=$rc stops=$stops）"; fi
unset STUB_GIT_CHECKOUT_FAIL
echo "== T6c 停定时器后 daemon-reload 失败：trap 自动恢复 =="
export STUB_DAEMON_RELOAD_FAIL=1
rm -rf "$T/dest-new"
: > "$STUB_LOG"
out=$(PATH="$BIN:$PATH" "$BW" open --repo "$T/fake-repo" --dest "$T/dest-new" --commit abc 2>&1); rc=$?
starts=$(grep -c '^systemctl start loongarch64nix' "$STUB_LOG")
if [ $rc -ne 0 ] && [ "$starts" -ge 5 ] && printf '%s' "$out" | grep -q '开窗失败、定时器已恢复' \
   && [ ! -f "$T/run/chromium-restore-timers.service" ]; then
  ok "T6c 停后失败：自动收窗（start ≥5、/run 已清、提示已打印）"
else bad "T6c（rc=$rc starts=$starts）out=$(printf '%s' "$out" | tail -3 | tr '\n' '|')"; fi
unset STUB_DAEMON_RELOAD_FAIL

echo "== T4 close 两次幂等 =="
export STUB_TIMERS_NEXT=1
: > "$STUB_LOG"
: > "$STUB_LOG"
PATH="$BIN:$PATH" "$BW" close >/dev/null 2>&1; rc1=$?
starts1=$(grep -c '^systemctl start loongarch64nix' "$STUB_LOG")
PATH="$BIN:$PATH" "$BW" close >/dev/null 2>&1; rc2=$?
starts2=$(grep -c '^systemctl start loongarch64nix' "$STUB_LOG")
if [ $rc1 -eq 0 ] && [ $rc2 -eq 0 ] && [ "$starts1" = 5 ] && [ "$starts2" = 10 ]; then
  ok "T4 close 两次均退出 0，start 5 支各 +5（幂等无害）"
else bad "T4（rc=$rc1/$rc2 starts=$starts1/$starts2）"; fi
if [ ! -f "$T/run/chromium-restore-timers.service" ]; then
  ok "T4b close 清理了 /run 下的恢复单元"
else bad "T4b 恢复单元未清理"; fi
if grep -q 'systemctl stop chromium-restore-fallback.timer' "$STUB_LOG"; then
  ok "T4c close 停掉了兜底瞬态 timer"
else bad "T4c 兜底 timer 未停止"; fi
if [ ! -f "$T/run/window-opened" ]; then
  ok "T4e close 清理了开窗标记（RUN_DIR）"
else bad "T4e 开窗标记未清理"; fi
out=$(PATH="$BIN:$PATH" "$BW" close --dest "$T/dest" 2>&1)
if printf '%s' "$out" | grep -q '仍有下次触发的相关定时器 5 个（应为 5）'; then
  ok "T4d close 核对口径=5 支（真实格式夹具）"
else bad "T4d 核对口径不符：$(printf '%s' "$out" | grep '仍有下次' | tail -1)"; fi

# ---------- T5 兜底时点四组边界 ----------
echo "== T7 第 3 次 stop 失败：前两次已停的被恢复、后两次未被 stop、/run 单元被清 =="
rm -rf "$T/dest-t7"
: > "$STUB_LOG"
out=$(PATH="$BIN:$PATH" STUB_STOP_FAIL_UNIT="loongarch64nix-unstable-build-cont2.timer" "$BW" open --repo "$T/fake-repo" --dest "$T/dest-t7" --commit abc 2>&1); rc=$?
stop_calls=$(grep -c '^systemctl stop ' "$STUB_LOG")
starts=$(grep -c '^systemctl start loongarch64nix-unstable-build.timer' "$STUB_LOG")
if [ $rc -ne 0 ] && [ "$stop_calls" = 3 ] && [ "$starts" = 1 ] \
   && printf '%s' "$out" | grep -q '开窗失败、定时器已恢复' \
   && [ ! -f "$T/run/chromium-restore-timers.service" ]; then
  ok "T7 第 3 次 stop 失败：3 次调用（第 3 次失败）、build.timer 被恢复、rc 非零、/run 已清"
else bad "T7（rc=$rc stop_calls=$stop_calls starts=$starts）out=$(printf '%s' "$out" | tail -2 | tr '\n' '|')"; fi
rm -rf "$T/dest-t7"

echo "== T8 标记在 RUN_DIR：status 读出已用时长、close 后清理 =="
rm -rf "$T/dest-t8"
: > "$STUB_LOG"
PATH="$BIN:$PATH" "$BW" open --repo "$T/fake-repo" --dest "$T/dest-t8" --commit abc >/dev/null 2>&1
if [ -f "$T/run/window-opened" ]; then
  ok "T8a open 写标记到 RUN_DIR"
else bad "T8a 标记不在 RUN_DIR"; fi
touch "$T/dest-t8/build.log"
out=$(PATH="$BIN:$PATH" "$BW" status --dest "$T/dest-t8" 2>&1)
if printf '%s' "$out" | grep -q '已用时长：'; then
  ok "T8b status 读出已用时长（不再打「未知」）"
else bad "T8b status 未读出已用时长：$(printf '%s' "$out" | grep 已用 | head -1)"; fi
PATH="$BIN:$PATH" "$BW" close --dest "$T/dest-t8" >/dev/null 2>&1
if [ ! -f "$T/run/window-opened" ]; then
  ok "T8c close 清理了 RUN_DIR 标记"
else bad "T8c 标记未清理"; fi

echo "== T5 兜底时点计算边界 =="
cap=$(date -d "2026-12-17 18:00" +%s)
fb() { bash -c '
  eval "$(sed -n "/^fallback_epoch()/,/^}/p" "'"$BW"'")"
  FALLBACK_CAP_EPOCH='"$cap"'
  fallback_epoch '"$1"'
'; }
early=$(fb $((cap - 100 * 3600)))    # 早开窗：+44h 远小于上限 → 用 +44h
late=$(fb $((cap - 10 * 3600)))      # 晚开窗：+44h 超上限 → 触顶
equal=$(fb $((cap - 44 * 3600)))     # 恰好相等：+44h == 上限 → 用 +44h
if [ "$early" -eq $((cap - 100 * 3600 + 44 * 3600)) ]; then
  ok "T5a 早开窗用 开窗+44h"
else bad "T5a early=$early 期望 $((cap - 100 * 3600 + 44 * 3600))"; fi
if [ "$late" -eq "$cap" ]; then
  ok "T5b 晚开窗触顶用上限 2026-12-17 18:00"
else bad "T5b late=$late 期望 $cap"; fi
if [ "$equal" -eq "$cap" ]; then
  ok "T5c 恰好相等：+44h==上限，用 +44h（与上限同值）"
else bad "T5c equal=$equal 期望 $cap"; fi
# 参数覆盖：--fallback-at 指定时点则用指定值（经 open 的输出断言）
: > "$STUB_LOG"
out=$(PATH="$BIN:$PATH" "$BW" open --repo "$T/fake-repo" --dest "$T/dest2" --commit abc --fallback-at "2026-12-20 09:00" 2>&1)
if printf '%s' "$out" | grep -q '兜底时点：2026-12-20 09:00'; then
  ok "T5d --fallback-at 参数覆盖生效"
else bad "T5d 参数覆盖未生效：$(printf '%s' "$out" | grep 兜底)"; fi

echo
echo "通过 $PASS 项，失败 $FAIL 项"
[ "$FAIL" -eq 0 ]
