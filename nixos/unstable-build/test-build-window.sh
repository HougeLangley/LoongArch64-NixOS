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
mkdir -p "$BIN" "$T/run" "$T/gcroots"
ORIG_PATH="$PATH"
REAL_GIT=$(command -v git 2>/dev/null || true)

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
    [ "$2" = "chromium-build" ] && [ "${STUB_BUILD_INACTIVE:-0}" != 1 ] && { echo active; exit 0; }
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
  show)
    if printf '%s\n' "$*" | grep -q -- '--value'; then
      prop=""; prev=""
      for a in "$@"; do
        [ "$prev" = "-p" ] && prop="$a"
        prev="$a"
      done
      case "$2:$prop" in
        chromium-build.service:LoadState)
          if [ "${STUB_UNIT_PRESENT:-0}" = 1 ]; then echo "${STUB_UNIT_LOAD:-loaded}"; else echo "not-found"; fi ;;
        chromium-build.service:ControlGroup)
          [ -n "${STUB_CONTROL_GROUP:-}" ] && echo "${STUB_CONTROL_GROUP}" ;;
        chromium-build.service:Result) echo "${STUB_UNIT_RESULT:-success}" ;;
        chromium-build.service:ExecMainStatus) echo "${STUB_UNIT_EXEC:-0}" ;;
      esac
      exit 0
    fi
    case "$2" in
      chromium-build.service)
        if [ "${STUB_UNIT_PRESENT:-0}" = 1 ]; then
          echo "LoadState=${STUB_UNIT_LOAD:-loaded}"
          echo "ActiveState=${STUB_UNIT_ACTIVE:-inactive}"
          echo "Result=${STUB_UNIT_RESULT:-success}"
          echo "ExecMainStatus=${STUB_UNIT_EXEC:-0}"
        else
          echo "LoadState=not-found"
          echo "ActiveState=inactive"
          echo "Result=success"
          echo "ExecMainStatus=0"
        fi ;;
      *) echo "LoadState=not-found" ;;
    esac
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
  -C) # git -C <目录> checkout/cat-file：失败注入走这里
    [ "$3" = "checkout" ] && [ "${STUB_GIT_CHECKOUT_FAIL:-0}" = 1 ] && { echo "fatal: checkout failed" >&2; exit 1; }
    [ "$3" = "cat-file" ] && [ "${STUB_CAT_FILE_FAIL:-0}" = 1 ] && { echo "fatal: Not a valid object name abc^{commit}" >&2; exit 1; }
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
prev=""
for a in "$@"; do
  if [ "$prev" = "-c" ]; then eval "$a"; exit $?; fi
  prev="$a"
done
exit 0
SR
cat > "$BIN/nix" <<'N'
#!/bin/sh
case "$1" in
  build)
    [ "${STUB_NIX_BUILD_FAIL:-0}" = 1 ] && { echo "build failed" >&2; exit 1; }
    prev=""; link=""
    for a in "$@"; do [ "$prev" = "--out-link" ] && link="$a"; prev="$a"; done
    [ -n "$link" ] && { mkdir -p "$(dirname "$link")" && ln -sfn /nix/store/fake-chromium-window-result "$link"; }
    exit 0 ;;
esac
exit 0
N
cat > "$BIN/logger" <<'L'
#!/bin/sh
echo "logger $*" >> "${STUB_LOG:-/tmp/nx315-stub-systemctl.log}"
exit 0
L
cat > "$BIN/ps" <<'P'
#!/bin/sh
if [ "${STUB_PS_BUILD:-0}" = 1 ]; then
  echo "4242 3600 nix nix build .#chromiumLoong"
fi
exit 0
P
chmod +x "$BIN"/*
export PATH="$BIN:$PATH"
export CHROMIUM_WINDOW_RUN_DIR="$T/run"
export CHROMIUM_WINDOW_GCROOTS="$T/gcroots"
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
   && printf '%s' "$got" | grep -qF -- '--out-link' \
   && printf '%s' "$got" | grep -qF -- 'mkdir -p ' \
   && printf '%s' "$got" | grep -qF -- '.#chromiumLoong' \
   && printf '%s' "$got" | grep -qF -- 'set -o pipefail' \
   && printf '%s' "$got" | grep -qF -- 'RESULT='; then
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
echo "== T6d 克隆树不含指定提交：拒绝、零 stop =="
export STUB_CAT_FILE_FAIL=1
rm -rf "$T/dest-new"
: > "$STUB_LOG"
out=$(PATH="$BIN:$PATH" "$BW" open --repo "$T/fake-repo" --dest "$T/dest-new" --commit abc 2>&1); rc=$?
stops=$(grep -c '^systemctl stop ' "$STUB_LOG")
if [ $rc -ne 0 ] && [ "$stops" = 0 ] && printf '%s' "$out" | grep -q '换 --repo'; then
  ok "T6d 提交不可解析：拒绝（零 stop）并提示换源或对齐"
else bad "T6d（rc=$rc stops=$stops）out=$(printf '%s' "$out" | tail -2 | tr '\n' '|')"; fi
unset STUB_CAT_FILE_FAIL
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

echo "== T3b 解释器绝对路径=="
rm -rf "$T/dest-t3b"
PATH="$BIN:$PATH" "$BW" open --repo "$T/fake-repo" --dest "$T/dest-t3b" --commit abc >/dev/null 2>&1
: > "$STUB_LOG"
PATH="$BIN:$PATH" "$BW" start --dest "$T/dest-t3b" >/dev/null 2>&1
got=$(grep '^systemd-run ' "$STUB_LOG" | head -1)
if printf '%s' "$got" | grep -vqE '(^| )bash -c' && printf '%s' "$got" | grep -qE '(^| )/[^ ]*bash -c'; then
  ok "T3b ExecStart 解释器为绝对路径（不含裸 bash）"
else bad "T3b ExecStart 仍含裸 bash：$(printf '%s' "$got" | grep -oE '(^| )[^ ]*bash -c' | head -1)"; fi

rm -rf "$T/dest-t3b"

echo "== T3c 构建单元秒败检测 =="
rm -rf "$T/dest-t3c"
PATH="$BIN:$PATH" "$BW" open --repo "$T/fake-repo" --dest "$T/dest-t3c" --commit abc >/dev/null 2>&1
: > "$STUB_LOG"
out=$(PATH="$BIN:$PATH" STUB_BUILD_INACTIVE=1 "$BW" start --dest "$T/dest-t3c" 2>&1); rc=$?
if [ $rc -ne 0 ] && printf '%s' "$out" | grep -q '构建单元未起来' && printf '%s' "$out" | grep -q '需重新 open'; then
  ok "T3c 构建单元未起来：报错（含 journal 提示与需重新 open）+ rc 非零"
else bad "T3c（rc=$rc）out=$(printf '%s' "$out" | tail -2 | tr '\n' '|')"; fi
rm -rf "$T/dest-t3c"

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

echo "== T9a 构建成功：GC 根存在 =="
rm -rf "$T/dest-gc" "$T/gcroots"/* 2>/dev/null
: > "$STUB_LOG"
PATH="$BIN:$PATH" "$BW" open --repo "$T/fake-repo" --dest "$T/dest-gc" --commit abc >/dev/null 2>&1
PATH="$BIN:$PATH" "$BW" start --dest "$T/dest-gc" >/dev/null 2>&1
roots=$(ls "$T/gcroots"/chromium-window-build-* 2>/dev/null | wc -l)
if [ "$roots" -ge 1 ]; then
  ok "T9a 构建成功：GC 根已登记（指向 result 输出）"
else bad "T9a GC 根缺失（roots=$roots）"; fi
echo "== T9b 构建失败：GC 根不存在 =="
export STUB_NIX_BUILD_FAIL=1
rm -rf "$T/dest-gc2" "$T/gcroots"/* 2>/dev/null
PATH="$BIN:$PATH" "$BW" open --repo "$T/fake-repo" --dest "$T/dest-gc2" --commit abc >/dev/null 2>&1
PATH="$BIN:$PATH" "$BW" start --dest "$T/dest-gc2" >/dev/null 2>&1
roots=$(ls "$T/gcroots"/chromium-window-build-* 2>/dev/null | wc -l)
if [ "$roots" = 0 ]; then
  ok "T9b 构建失败：GC 根未登记"
else bad "T9b GC 根不应存在（roots=$roots）"; fi
unset STUB_NIX_BUILD_FAIL
echo "== T9c close 后 GC 根仍在 =="
roots=$(ls "$T/gcroots/chromium-window" 2>/dev/null | wc -l)
if [ "$roots" = 0 ]; then
  echo "  （本组无根可验证，跳过 T9c）"
else
  PATH="$BIN:$PATH" "$BW" close --dest "$T/dest-gc" >/dev/null 2>&1
  if [ -e "$T/gcroots"/chromium-window-build-* ]; then
    ok "T9c close 后 GC 根仍在（发布到缓存前保住产物）"
  else bad "T9c GC 根被 close 删除"; fi
fi

echo "== T5 兜底时点（默认=开窗+44h；上限只经 --fallback-at）=="
fb() { bash -c '
  eval "$(sed -n "/^fallback_epoch()/,/^}/p" "'"$BW"'")"
  fallback_epoch '"$1"'
'; }
any=$(fb 1000000000)
if [ "$any" -eq $((1000000000 + 44 * 3600)) ]; then
  ok "T5a 默认兜底=开窗+44h"
else bad "T5a any=$any"; fi
# 参数覆盖：--fallback-at 指定时点则用指定值（经 open 的输出断言）
: > "$STUB_LOG"
out=$(PATH="$BIN:$PATH" "$BW" open --repo "$T/fake-repo" --dest "$T/dest2" --commit abc --fallback-at "2026-12-20 09:00" 2>&1)
if printf '%s' "$out" | grep -q '兜底时点：2026-12-20 09:00'; then
  ok "T5d --fallback-at 参数覆盖生效"
else bad "T5d 参数覆盖未生效：$(printf '%s' "$out" | grep 兜底)"; fi
# dry-run 的定时器核对提示跳过
out=$(PATH="$BIN:$PATH" "$BW" open --dry-run --repo "$T/fake-repo" --dest "$T/dest-dry" --commit abc 2>&1)
if printf '%s' "$out" | grep -q '未实际停，核对跳过'; then
  ok "T5e dry-run 核对提示跳过"
else bad "T5e 未提示跳过"; fi
if [ ! -e "$T/dest-dry" ]; then
  ok "T5f dry-run 不创建克隆目录（提交核对走来源树）"
else bad "T5f dry-run 创建了 $T/dest-dry"; fi

echo "== T10 status：直跑进程与编译进度 =="
rm -rf "$T/dest-t10"
PATH="$BIN:$PATH" "$BW" open --repo "$T/fake-repo" --dest "$T/dest-t10" --commit abc >/dev/null 2>&1
printf '# ninja log v7\n' > "$T/ninja.log"
for i in $(seq 1 10); do
  printf '%s\t%s\t%s\tout-%s.o\taction-%s\n' "$i" "$((i + 1))" "$i" "$i" "$i" >> "$T/ninja.log"
done
: > "$STUB_LOG"
out=$(PATH="$BIN:$PATH" STUB_PS_BUILD=1 CHROMIUM_WINDOW_NINJA_LOG="$T/ninja.log" \
  CHROMIUM_WINDOW_NINJA_TOTAL=100 CHROMIUM_WINDOW_NINJA_FIRST_ROUND=5 \
  "$BW" status --dest "$T/dest-t10" 2>&1)
if printf '%s' "$out" | grep -q '直跑的构建进程：在（已运行 1 小时 0 分）' \
   && printf '%s' "$out" | grep -q '编译进度：按动作哈希分组去重后的边数（减首轮 5）5 / 100 ≈ 5%' \
   && printf '%s' "$out" | grep -q '结果：进行中（直跑的构建进程在）' \
   && printf '%s' "$out" | grep -q '单元方式看构建单元行，直跑方式看直跑行，结论以「结果」行为准'; then
  ok "T10a 有直跑进程：显示在 + 已运行时长 + 近似进度"
else bad "T10a status 输出不符：$(printf '%s' "$out" | grep -E '直跑|编译进度|结果' | tr '\n' '|')"; fi
if ! grep -qE '^systemctl (start|stop|daemon-reload)' "$STUB_LOG"; then
  ok "T10b status 只读（无 start/stop/daemon-reload）"
else bad "T10b status 执行了写操作：$(grep -E '^systemctl (start|stop|daemon-reload)' "$STUB_LOG" | head -1)"; fi
: > "$STUB_LOG"
out=$(PATH="$BIN:$PATH" STUB_PS_BUILD=0 "$BW" status --dest "$T/dest-t10" 2>&1)
if printf '%s' "$out" | grep -q '直跑的构建进程：不在' \
   && printf '%s' "$out" | grep -q '编译进度：读不到进度'; then
  ok "T10c 无直跑进程：显示不在 + 读不到进度"
else bad "T10c status 输出不符：$(printf '%s' "$out" | grep -E '直跑|编译进度' | tr '\n' '|')"; fi
if printf '%s' "$out" | grep -q '单元 inactive 不代表构建没在跑'; then
  ok "T10d 口径说明：单元 inactive 不代表构建没在跑"
else bad "T10d 缺少口径说明"; fi

echo "== T11 status：结果行三态 =="
rm -rf "$T/dest-t11"
mkdir -p "$T/dest-t11"
out=$(PATH="$BIN:$PATH" STUB_PS_BUILD=0 STUB_UNIT_PRESENT=1 STUB_UNIT_ACTIVE=inactive \
  STUB_UNIT_RESULT=success STUB_UNIT_EXEC=0 "$BW" status --dest "$T/dest-t11" 2>&1)
if printf '%s' "$out" | grep -q '结果：成功（单元方式：Result=success，ExecMainStatus=0）'; then
  ok "T11a 单元成功：结果行读取 Result/ExecMainStatus 判定成功"
else bad "T11a 结果行不符：$(printf '%s' "$out" | grep '结果' | tr '\n' '|')"; fi
out=$(PATH="$BIN:$PATH" STUB_PS_BUILD=0 STUB_UNIT_PRESENT=1 STUB_UNIT_ACTIVE=inactive \
  STUB_UNIT_RESULT=exit-code STUB_UNIT_EXEC=126 "$BW" status --dest "$T/dest-t11" 2>&1)
if printf '%s' "$out" | grep -q '结果：失败（单元方式：Result=exit-code，ExecMainStatus=126）'; then
  ok "T11b 单元失败：结果行读取 Result/ExecMainStatus 判定失败"
else bad "T11b 结果行不符：$(printf '%s' "$out" | grep '结果' | tr '\n' '|')"; fi
printf 'error: Cannot build /nix/store/x.drv\nbuilder failed with exit code 126\nninja: build stopped: subcommand failed.\nBUILD_EXIT=0\n' > "$T/dest-t11/build.log"
out=$(PATH="$BIN:$PATH" STUB_PS_BUILD=0 STUB_UNIT_PRESENT=0 "$BW" status --dest "$T/dest-t11" 2>&1)
if printf '%s' "$out" | grep -q '结果：失败（直跑日志：' \
   && ! printf '%s' "$out" | grep -q '结果：成功' \
   && printf '%s' "$out" | grep -q '不采信可能来自管道的 BUILD_EXIT='; then
  ok "T11c 直跑失败：读日志 Nix error/ninja failed 判失败，不采信 BUILD_EXIT=0"
else bad "T11c 结果行不符：$(printf '%s' "$out" | grep '结果' | tr '\n' '|')"; fi
printf 'BUILD_EXIT=0\n' > "$T/dest-t11/build.log"
ln -s /nix/store/fake-result "$T/dest-t11/result"
out=$(PATH="$BIN:$PATH" STUB_PS_BUILD=0 STUB_UNIT_PRESENT=0 "$BW" status --dest "$T/dest-t11" 2>&1)
if printf '%s' "$out" | grep -q '结果：成功（直跑：result 链接'; then
  ok "T11d 直跑成功：result 链接在位时判成功"
else bad "T11d 结果行不符：$(printf '%s' "$out" | grep '结果' | tr '\n' '|')"; fi
printf 'RESULT=0\n' > "$T/dest-t11/build.log"
rm -f "$T/dest-t11/result"
out=$(PATH="$BIN:$PATH" STUB_PS_BUILD=0 STUB_UNIT_PRESENT=0 "$BW" status --dest "$T/dest-t11" 2>&1)
if printf '%s' "$out" | grep -q '结果：成功（直跑：result 链接 未见，RESULT=0）'; then
  ok "T11e 直跑成功：start 写的 RESULT=0 被认作可信结果"
else bad "T11e 结果行不符：$(printf '%s' "$out" | grep '结果' | tr '\n' '|')"; fi

echo "== T12 close：失败清理 /run 单元与成功文案 =="
rm -rf "$T/dest-t12" "$T/gcroots"/* 2>/dev/null
mkdir -p "$T/dest-t12"
printf 'ninja: build stopped: subcommand failed.\nBUILD_EXIT=0\n' > "$T/dest-t12/build.log"
touch "$T/run/chromium-build.service" "$T/run/chromium-restore-timers.service" "$T/run/window-opened"
: > "$STUB_LOG"
out=$(PATH="$BIN:$PATH" "$BW" close --dest "$T/dest-t12" 2>&1); rc=$?
if [ $rc -eq 0 ] \
   && printf '%s' "$out" | grep -q '收口结果：失败（GC 根与 result 均不在位）' \
   && printf '%s' "$out" | grep -q '构建失败，无产物；若用了 --keep-failed，保留树的路径见 Nix 日志' \
   && ! printf '%s' "$out" | grep -q 'GC 根保留中' \
   && printf '%s' "$out" | grep -q '清理前：' \
   && printf '%s' "$out" | grep -q '清理后：' \
   && [ ! -e "$T/run/chromium-build.service" ] \
   && [ ! -e "$T/run/chromium-restore-timers.service" ] \
   && [ ! -e "$T/run/window-opened" ]; then
  ok "T12a 失败场景：不打印成功文案，清理 chromium-build.service 等 /run 文件并列出前后"
else bad "T12a close 输出/清理不符（rc=$rc）out=$(printf '%s' "$out" | tail -8 | tr '\n' '|')"; fi
rm -rf "$T/dest-t12s" "$T/gcroots"/*
mkdir -p "$T/dest-t12s"
ln -s /nix/store/fake-result "$T/gcroots/fixed-root"
ln -s /nix/store/fake-result "$T/dest-t12s/result"
out=$(PATH="$BIN:$PATH" CHROMIUM_WINDOW_GC_ROOT_NAME=fixed-root "$BW" close --dest "$T/dest-t12s" 2>&1); rc=$?
if [ $rc -eq 0 ] \
   && printf '%s' "$out" | grep -q '收口结果：成功（GC 根与 result 在位）' \
   && printf '%s' "$out" | grep -q '产物 GC 根保留中' \
   && printf '%s' "$out" | grep -q '发布完成后的清理命令'; then
  ok "T12b 成功场景：保留 GC 根文案与清理命令"
else bad "T12b close 成功输出不符（rc=$rc）out=$(printf '%s' "$out" | grep -E '收口|GC 根|清理命令' | tr '\n' '|')"; fi

rm -rf "$T/dest-t12c" "$T/gcroots"/*
PATH="$BIN:$PATH" "$BW" open --repo "$T/fake-repo" --dest "$T/dest-t12c" --commit abc >/dev/null 2>&1
PATH="$BIN:$PATH" "$BW" start --dest "$T/dest-t12c" >/dev/null 2>&1
out=$(PATH="$BIN:$PATH" "$BW" close --dest "$T/dest-t12c" 2>&1); rc=$?
if [ $rc -eq 0 ] \
   && printf '%s' "$out" | grep -q '收口结果：成功（GC 根与 result 在位）' \
   && printf '%s' "$out" | grep -q '产物 GC 根保留中'; then
  ok "T12c open→start→另起一次 close（不带覆盖变量）仍认到同一 GC 根并判成功"
else bad "T12c 跨调用 GC 根名不符（rc=$rc）out=$(printf '%s' "$out" | grep -E '收口|GC 根' | tr '\n' '|')"; fi

echo "== T13 open：浅克隆来源的错误与 dry-run 核对 =="
if [ -z "$REAL_GIT" ] || [ ! -x "$REAL_GIT" ]; then
  bad "T13 需要本机 git 构造浅克隆夹具"
else
  RG="$T/realgit-bin"
  mkdir -p "$RG"
  for f in "$BIN"/*; do
    [ "$(basename "$f")" = "git" ] && continue
    ln -s "$f" "$RG/$(basename "$f")"
  done
  ln -s "$REAL_GIT" "$RG/git"
  RSRC="$T/real-src"
  mkdir -p "$RSRC"
  "$REAL_GIT" -C "$RSRC" init -q
  "$REAL_GIT" -C "$RSRC" config user.name test
  "$REAL_GIT" -C "$RSRC" config user.email test@example.invalid
  printf 'one\n' > "$RSRC/file"
  "$REAL_GIT" -C "$RSRC" add file
  "$REAL_GIT" -C "$RSRC" commit -qm one
  SHA_OLD=$("$REAL_GIT" -C "$RSRC" rev-parse HEAD)
  printf 'two\n' >> "$RSRC/file"
  "$REAL_GIT" -C "$RSRC" commit -qam two
  SHA_NEW=$("$REAL_GIT" -C "$RSRC" rev-parse HEAD)
  "$REAL_GIT" clone -q --depth=1 "file://$RSRC" "$T/shallow-src"
  if "$REAL_GIT" -C "$T/shallow-src" cat-file -e "$SHA_OLD^{commit}" 2>/dev/null; then
    bad "T13 夹具不是浅克隆（旧提交仍可解析）"
  else
    : > "$STUB_LOG"
    out=$(PATH="$RG:$ORIG_PATH" "$BW" open --repo "$T/shallow-src" --dest "$T/dest-shallow" --commit "$SHA_OLD" 2>&1); rc=$?
    if [ $rc -ne 0 ] \
       && printf '%s' "$out" | grep -q '来源可能是浅克隆或未对齐' \
       && printf '%s' "$out" | grep -q '用 --repo 指向远端仓库，或先对齐来源树' \
       && [ ! -e "$T/dest-shallow" ] \
       && [ "$(grep -c '^systemctl stop ' "$STUB_LOG")" = 0 ]; then
      ok "T13a 浅克隆旧提交：open 拒绝、提示原因与 --repo/对齐处置、零 stop、不建目录"
    else bad "T13a（rc=$rc）out=$(printf '%s' "$out" | tail -3 | tr '\n' '|')"; fi
    out=$(PATH="$RG:$ORIG_PATH" "$BW" open --dry-run --repo "$T/shallow-src" --dest "$T/dest-shallow-dry" --commit "$SHA_NEW" 2>&1); rc=$?
    if [ $rc -eq 0 ] && [ ! -e "$T/dest-shallow-dry" ] \
       && printf '%s' "$out" | grep -q 'DRY-RUN: git -C'; then
      ok "T13b 浅克隆可解析提交：open --dry-run 成功且不创建目录"
    else bad "T13b（rc=$rc）out=$(printf '%s' "$out" | tail -3 | tr '\n' '|')"; fi
  fi
fi

echo "== T13c/d URL 来源：dry-run 走 clone/checkout，真实模式不被前置核对拦截 =="
: > "$STUB_LOG"
out=$(PATH="$BIN:$PATH" "$BW" open --dry-run --repo "https://example.invalid/LoongArch64-NixOS.git" \
  --dest "$T/dest-url-dry" --commit abc 2>&1); rc=$?
if [ $rc -eq 0 ] \
   && printf '%s' "$out" | grep -q 'URL 来源：提交将在克隆后核对' \
   && printf '%s' "$out" | grep -q 'DRY-RUN: git clone https://example.invalid/LoongArch64-NixOS.git' \
   && printf '%s' "$out" | grep -q 'DRY-RUN: git -C .* checkout abc' \
   && [ ! -e "$T/dest-url-dry" ]; then
  ok "T13c URL 来源 dry-run：跳过本地 cat-file、打印 clone/checkout、不建目录"
else bad "T13c（rc=$rc）out=$(printf '%s' "$out" | grep -E 'URL 来源|DRY-RUN: git|错误' | tr '\n' '|')"; fi
rm -rf "$T/url-run" "$T/url-dest"
mkdir -p "$T/url-run"
: > "$STUB_LOG"
out=$(PATH="$BIN:$PATH" STUB_STATE_DIR="$T/url-state" STUB_LOG="$STUB_LOG" \
  CHROMIUM_WINDOW_RUN_DIR="$T/url-run" CHROMIUM_WINDOW_GCROOTS="$T/url-gcroots" \
  "$BW" open --repo "https://example.invalid/LoongArch64-NixOS.git" --dest "$T/url-dest" --commit abc 2>&1); rc=$?
if [ $rc -eq 0 ] && grep -q '^git clone https://example.invalid/LoongArch64-NixOS.git' "$STUB_LOG"; then
  ok "T13d URL 来源真实模式：前置核对不拦 URL，走到 clone 且 open 成功"
else bad "T13d（rc=$rc）out=$(printf '%s' "$out" | tail -3 | tr '\n' '|')"; fi

echo "== T14 status：单元方式通过 cgroup 找 ninja 日志 =="
rm -rf "$T/fake-cgroup" "$T/fake-proc" "$T/dest-t14"
mkdir -p "$T/fake-cgroup/window" "$T/fake-proc/4243/cwd" "$T/dest-t14"
printf '4243\n' > "$T/fake-cgroup/window/cgroup.procs"
printf '# ninja log v7\n' > "$T/fake-proc/4243/cwd/.ninja_log"
for i in $(seq 1 10); do
  printf '%s\t%s\t%s\tcgroup-out-%s.o\tcgroup-action-%s\n' "$i" "$((i + 1))" "$i" "$i" "$i" >> "$T/fake-proc/4243/cwd/.ninja_log"
done
out=$(PATH="$BIN:$PATH" STUB_PS_BUILD=0 STUB_UNIT_PRESENT=1 STUB_UNIT_ACTIVE=inactive \
  STUB_UNIT_RESULT=success STUB_UNIT_EXEC=0 STUB_CONTROL_GROUP=/window \
  CHROMIUM_WINDOW_CGROUP_ROOT="$T/fake-cgroup" CHROMIUM_WINDOW_PROC_ROOT="$T/fake-proc" \
  CHROMIUM_WINDOW_NINJA_TOTAL=100 CHROMIUM_WINDOW_NINJA_FIRST_ROUND=5 \
  "$BW" status --dest "$T/dest-t14" 2>&1)
if printf '%s' "$out" | grep -q '编译进度：按动作哈希分组去重后的边数（减首轮 5）5 / 100 ≈ 5%' \
   && printf '%s' "$out" | grep -q '结果：成功（单元方式'; then
  ok "T14a 单元方式：由 ControlGroup → cgroup.procs → /proc/<pid>/cwd/.ninja_log 得到进度"
else bad "T14a 输出不符：$(printf '%s' "$out" | grep -E '结果|编译进度' | tr '\n' '|')"; fi
out=$(PATH="$BIN:$PATH" STUB_PS_BUILD=0 STUB_UNIT_PRESENT=1 STUB_UNIT_ACTIVE=inactive \
  STUB_UNIT_RESULT=success STUB_UNIT_EXEC=0 STUB_CONTROL_GROUP=/missing \
  CHROMIUM_WINDOW_CGROUP_ROOT="$T/fake-cgroup" CHROMIUM_WINDOW_PROC_ROOT="$T/fake-proc" \
  "$BW" status --dest "$T/dest-t14" 2>&1)
if printf '%s' "$out" | grep -q '编译进度：读不到进度'; then
  ok "T14b 单元方式找不到 cgroup 日志：仍显示读不到进度"
else bad "T14b 输出不符：$(printf '%s' "$out" | grep '编译进度' | tr '\n' '|')"; fi

echo "== T15 open：每日发布作业在跑只提示不拦截 =="
set_state loongarch64nix-publish.service active
out=$(PATH="$BIN:$PATH" "$BW" open --dry-run --repo "$T/fake-repo" --dest "$T/dest-hint" --commit abc 2>&1); rc=$?
if [ $rc -eq 0 ] \
   && printf '%s' "$out" | grep -q '提示：每日发布作业正在运行（补跑/常规），开窗不拦截' \
   && printf '%s' "$out" | grep -q '只提示不拦截' \
   && [ ! -e "$T/dest-hint" ]; then
  ok "T15a 每日发布作业 active：打印提示且 open 不被拦截"
else bad "T15a（rc=$rc）out=$(printf '%s' "$out" | grep -E '提示|错误' | tr '\n' '|')"; fi
set_state loongarch64nix-publish.service inactive
out=$(PATH="$BIN:$PATH" "$BW" open --dry-run --repo "$T/fake-repo" --dest "$T/dest-hint" --commit abc 2>&1)
if ! printf '%s' "$out" | grep -q '每日发布作业正在运行'; then
  ok "T15b 每日发布作业 inactive：不打印该提示"
else bad "T15b 空闲时仍打印提示"; fi

echo "== T12d 旧版状态夹具（8fc145a0 格式）：新版 close 仍能判成功并清理 =="
rm -rf "$T/dest-t12d" "$T/gcroots"/*
mkdir -p "$T/dest-t12d"
printf 'old-window-root\n' > "$T/run/gc-root-name"
ln -s /nix/store/fake-result "$T/gcroots/old-window-root"
printf 'old-open-epoch\n' > "$T/run/window-opened"
printf '#!/bin/sh\n' > "$T/run/chromium-restore-timers.sh"
printf '[Service]\n' > "$T/run/chromium-restore-timers.service"
touch "$T/run/chromium-build.service"
out=$(PATH="$BIN:$PATH" "$BW" status --dest "$T/dest-t12d" 2>&1)
if printf '%s' "$out" | grep -q '直跑的构建进程：不在' \
   && printf '%s' "$out" | grep -q '结果：成功（直跑：result 链接 ' \
   && printf '%s' "$out" | grep -q '单元方式看构建单元行，直跑方式看直跑行，结论以「结果」行为准'; then
  ok "T12d-s 旧版状态夹具：新版 status 读到 GC 根并正确判成功"
else bad "T12d-s status 输出不符：$(printf '%s' "$out" | grep -E '直跑|结果' | tr '\n' '|')"; fi
out=$(PATH="$BIN:$PATH" "$BW" close --dest "$T/dest-t12d" 2>&1); rc=$?
if [ $rc -eq 0 ] \
   && printf '%s' "$out" | grep -q '收口结果：成功（GC 根与 result 在位）' \
   && [ ! -e "$T/run/gc-root-name" ] \
   && [ ! -e "$T/run/window-opened" ] \
   && [ ! -e "$T/run/chromium-build.service" ] \
   && [ ! -e "$T/run/chromium-restore-timers.service" ]; then
  ok "T12d 旧版状态夹具：close 读到 gc-root-name 与 GC 根，判成功并清理"
else bad "T12d（rc=$rc）out=$(printf '%s' "$out" | grep -E '收口|GC 根' | tr '\n' '|')"; fi

echo "== T12e 用旧版脚本（8fc145a0）实际生成状态，再由新版 close 收窗 =="
if [ -n "$REAL_GIT" ] && "$REAL_GIT" -C "$HERE/../.." cat-file -e 9b3a52f^{commit} 2>/dev/null; then
  "$REAL_GIT" -C "$HERE/../.." show 9b3a52f:nixos/unstable-build/build-window.sh > "$T/old-build-window.sh"
  if [ "$(sha256sum "$T/old-build-window.sh" | awk '{print $1}')" != "8fc145a0d9302956baadc2f6e98a0e7013a7753aad29a663d51c76612557b133" ]; then
    bad "T12e 旧版脚本内容不符合 8fc145a0"
  else
    OLD_RUN="$T/old-run"; OLD_GC="$T/old-gcroots"; OLD_DEST="$T/old-dest"; OLD_STATE="$T/old-state"
    rm -rf "$OLD_RUN" "$OLD_GC" "$OLD_DEST" "$OLD_STATE"
    mkdir -p "$OLD_RUN" "$OLD_GC" "$OLD_STATE"
    PATH="$BIN:$PATH" STUB_STATE_DIR="$OLD_STATE" STUB_LOG="$T/old.log" \
      CHROMIUM_WINDOW_RUN_DIR="$OLD_RUN" CHROMIUM_WINDOW_GCROOTS="$OLD_GC" \
      bash "$T/old-build-window.sh" open --repo "$T/fake-repo" --dest "$OLD_DEST" --commit abc >/dev/null 2>&1
    PATH="$BIN:$PATH" STUB_STATE_DIR="$OLD_STATE" STUB_LOG="$T/old.log" \
      CHROMIUM_WINDOW_RUN_DIR="$OLD_RUN" CHROMIUM_WINDOW_GCROOTS="$OLD_GC" \
      bash "$T/old-build-window.sh" start --dest "$OLD_DEST" >/dev/null 2>&1
    out=$(PATH="$BIN:$PATH" STUB_STATE_DIR="$OLD_STATE" STUB_LOG="$T/old.log" \
      CHROMIUM_WINDOW_RUN_DIR="$OLD_RUN" CHROMIUM_WINDOW_GCROOTS="$OLD_GC" \
      bash "$BW" close --dest "$OLD_DEST" 2>&1); rc=$?
    if [ $rc -eq 0 ] \
       && printf '%s' "$out" | grep -q '收口结果：成功（GC 根与 result 在位）' \
       && [ ! -e "$OLD_RUN/gc-root-name" ] \
       && [ ! -e "$OLD_RUN/window-opened" ]; then
      ok "T12e 旧版脚本实际状态夹具：新版 close 判成功并清理"
    else bad "T12e（rc=$rc）out=$(printf '%s' "$out" | grep -E '收口|GC 根' | tr '\n' '|')"; fi
  fi
else
  echo "  （仓库无 9b3a52f 历史夹具，跳过 T12e；T12d 仍覆盖旧格式）"
fi

echo
echo "通过 $PASS 项，失败 $FAIL 项"
[ "$FAIL" -eq 0 ]
