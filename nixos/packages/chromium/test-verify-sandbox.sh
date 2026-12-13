#!/usr/bin/env bash
# test-verify-sandbox.sh —— verify-sandbox.sh 的替身测试（宿主机无 root 也能跑）。
# 覆盖：成功 PASS、seccomp 报错（主验 FAIL/对照 PASS）、超时 FAIL、缺助手明确失败、临时文件清理。
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
VERIFY="$HERE/verify-sandbox.sh"
T="$(mktemp -d /tmp/tvs.XXXXXX)"; trap 'rm -rf "$T"' EXIT
PASS=0; FAIL=0
ok()  { PASS=$((PASS+1)); echo "  ok $PASS - $1"; }
bad() { FAIL=$((FAIL+1)); echo "  FAIL $FAIL - $1"; }

mkdir -p "$T/bin" "$T/prod/bin" "$T/helper" "$T/tmpdir"
printf '#!/bin/sh\nexit 0\n' > "$T/helper/__chromium-suid-sandbox"

# 假 chromium：mode 文件决定行为；带 --no-sandbox 时始终成功
cat > "$T/prod/bin/chromium" <<'FAKE'
#!/usr/bin/env bash
has_ns=0; for a in "$@"; do [ "$a" = "--no-sandbox" ] && has_ns=1; done
mode=$(cat "$(dirname "$0")/mode" 2>/dev/null || echo success)
if [ "$has_ns" = 1 ]; then echo '<html><body>ok</body></html>'; exit 0; fi
case "$mode" in
  success) echo '<html><body>ok</body></html>'; exit 0 ;;
  seccomp) echo '<html></html>'; echo 'seccomp-bpf failure in syscall nr=0xde' >&2; exit 1 ;;
  *) echo unknown >&2; exit 1 ;;
esac
FAKE
chmod +x "$T/prod/bin/chromium"
echo success > "$T/prod/bin/mode"

# 替身 runuser：跳过 -u <user> --，直接执行后面命令
cat > "$T/bin/runuser" <<'RU'
#!/usr/bin/env bash
if [ "${1:-}" = "-u" ]; then shift 3; fi
if [ "${1:-}" = "--" ]; then shift; fi
exec "$@"
RU
# 替身 timeout：FAKE_TIMEOUT=1 时模拟超时 124；否则跳过秒数参数执行
cat > "$T/bin/timeout" <<'TO'
#!/usr/bin/env bash
if [ -f "$(dirname "$0")/fake-timeout" ]; then exit 124; fi
shift
exec "$@"
TO
chmod +x "$T/bin/runuser" "$T/bin/timeout"

export VERIFY_BUILD_USER="$(id -un)" VERIFY_RUNUSER="$T/bin/runuser" VERIFY_TIMEOUT_CMD="$T/bin/timeout"

# T1 成功 → PASS
out=$(TMPDIR="$T/tmpdir" bash "$VERIFY" "$T/prod" "$T/helper/__chromium-suid-sandbox" 2>&1); rc=$?
if [ "$rc" = 0 ] && grep -q "总结论：PASS" <<<"$out"; then ok "T1 成功夹具 → PASS"; else bad "T1 成功夹具 → PASS"; echo "$out"; fi
if [ -z "$(ls -A "$T/tmpdir")" ]; then ok "T1b 临时目录已清理"; else bad "T1b 临时目录已清理"; fi

# T2 seccomp 错 → 主验 FAIL、对照 PASS、总 FAIL
echo seccomp > "$T/prod/bin/mode"
out=$(TMPDIR="$T/tmpdir" bash "$VERIFY" "$T/prod" "$T/helper/__chromium-suid-sandbox" 2>&1); rc=$?
if [ "$rc" = 1 ] && grep -q "主验：FAIL" <<<"$out" && grep -q "对照：PASS" <<<"$out" && grep -q "seccomp-bpf failure" <<<"$out"; then ok "T2 seccomp 夹具 → 主验 FAIL、对照 PASS"; else bad "T2 seccomp 夹具"; echo "$out"; fi
if [ -z "$(ls -A "$T/tmpdir")" ]; then ok "T2b 临时目录已清理"; else bad "T2b 临时目录已清理"; fi

# T3 超时 → FAIL（124）
echo success > "$T/prod/bin/mode"
touch "$T/bin/fake-timeout"; out=$(TMPDIR="$T/tmpdir" bash "$VERIFY" "$T/prod" "$T/helper/__chromium-suid-sandbox" 2>&1); rc=$?; rm -f "$T/bin/fake-timeout"
if [ "$rc" = 1 ] && grep -q "退出码 124" <<<"$out"; then ok "T3 超时夹具 → FAIL"; else bad "T3 超时夹具"; echo "$out"; fi
if [ -z "$(ls -A "$T/tmpdir")" ]; then ok "T3b 临时目录已清理"; else bad "T3b 临时目录已清理"; fi

# T4 缺助手 → 明确失败
rm -f "$T/prod/bin/mode"; printf '#!/bin/sh\necho noenv\n' > "$T/prod/bin/chromium"; chmod +x "$T/prod/bin/chromium"
out=$(TMPDIR="$T/tmpdir" bash "$VERIFY" "$T/prod" 2>&1); rc=$?
if [ "$rc" = 1 ] && grep -q "没找到 CHROME_DEVEL_SANDBOX" <<<"$out"; then ok "T4 缺助手 → 明确失败"; else bad "T4 缺助手"; echo "$out"; fi

# T5 包装脚本带单引号写法、只给产物路径 → 能解析出助手并 PASS
rm -f "$T/prod/bin/mode"
cat > "$T/prod/bin/chromium" <<QUOTED
#!/usr/bin/env bash
echo '<html><body>ok</body></html>'
QUOTED
chmod +x "$T/prod/bin/chromium"
echo "export CHROME_DEVEL_SANDBOX='$T/helper/__chromium-suid-sandbox'" >> "$T/prod/bin/chromium"
out=$(TMPDIR="$T/tmpdir" bash "$VERIFY" "$T/prod" 2>&1); rc=$?
if [ "$rc" = 0 ] && grep -q "总结论：PASS" <<<"$out"; then ok "T5 单引号写法 + 只给产物路径 → PASS"; else bad "T5 单引号写法"; echo "$out"; fi

# T6 清理断言：运行前后商店外 setuid 副本数不增加
before_setuid=$(find "$T" -type f -perm -4000 2>/dev/null | wc -l)
out=$(TMPDIR="$T/tmpdir" bash "$VERIFY" "$T/prod" 2>&1) || true
after_setuid=$(find "$T" -type f -perm -4000 2>/dev/null | wc -l)
[ "$before_setuid" = "$after_setuid" ] && ok "T6 运行前后 setuid 副本数不增加（$before_setuid）" || bad "T6 setuid 副本数增加（$before_setuid→$after_setuid）"

echo "SUMMARY pass=$PASS fail=$FAIL"
[ "$FAIL" -eq 0 ]
