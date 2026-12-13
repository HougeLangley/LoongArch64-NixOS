#!/usr/bin/env bash
# test-bootstrap-first-run.sh —— bootstrap-first-run.sh 的替身测试（不切换、不连真实机器）。
# 覆盖：窗口外不切换；--check 依赖与对齐；依赖缺失明确失败；--print-unit 含树外快照；
#       窗口内齐全 → 调用快照并走到 weekly 的切换（带 --max-jobs 0、审计单元名可注入）。
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
BOOT="$HERE/bootstrap-first-run.sh"
WS="$HERE/weekly-update.sh"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT; export T
PASS=0; FAIL=0
ok()  { PASS=$((PASS+1)); echo "  ok $PASS - $1"; }
bad() { FAIL=$((FAIL+1)); echo "  FAIL $FAIL - $1"; }
mkdir -p "$T/bin" "$T/tree/nixos/scripts" "$T/tree/nixos/cache-node" "$T/tree/desktop-update"
printf 'loongarch64\n' > "$T/tree/nixos/deploy-attr.txt"
printf 'align_src() { :; }\n' > "$T/tree/nixos/cache-node/align-common.sh"
printf '#!/usr/bin/env bash\nexit 0\n' > "$T/tree/nixos/scripts/apply-local-identity.sh"
printf '#!/usr/bin/env bash\nexit 0\n' > "$T/tree/nixos/scripts/check-identity-before-switch.sh"
cp "$WS" "$T/tree/desktop-update/weekly-update.sh"
chmod +x "$T/tree/nixos/scripts/"* "$T/tree/nixos/cache-node/"* "$T/tree/desktop-update/"*
git -C "$T/tree" init -q -b main && git -C "$T/tree" add -A && git -C "$T/tree" -c user.email=t@t -c user.name=t commit -qm base
git init -q --bare "$T/bare.git" && git -C "$T/tree" push -q "$T/bare.git" HEAD:refs/heads/main
git -C "$T/tree" remote add origin "$T/bare.git"
printf '{ "userName": "desktopuser", "authorizedKeys": ["ssh-ed25519 AAAA key01 desktop@t"] }\n' > "$T/desktop-identity.json"

# 替身：date 周日 06:10；nixos-rebuild 记录 switch；loginctl 无会话；systemctl 健康；sleep 立即返回
cat > "$T/bin/date" <<'DEOF'
#!/bin/sh
case "$*" in *+%u*) echo "7";; *+%a*) echo "Sun";; *+%H*) echo "06";; *) exec /usr/bin/date "$@";; esac
DEOF
cat > "$T/bin/nixos-rebuild" <<'NEOF'
#!/usr/bin/env bash
case "$*" in *dry-build*) : ;; *switch*) printf '%s\n' "$*" >> "$T/switch-args" ;; esac
exit 0
NEOF
cat > "$T/bin/loginctl" <<'LEOF'
#!/usr/bin/env bash
exit 0
LEOF
cat > "$T/bin/systemctl" <<'SEOF'
#!/usr/bin/env bash
case "$*" in
  *"is-system-running"*) echo running ;;
  *"is-active --quiet display-manager"*) exit 0 ;;
esac
exit 0
SEOF
cat > "$T/bin/sleep" <<'PEOF'
#!/usr/bin/env bash
exit 0
PEOF
chmod +x "$T/bin/"*

run_boot() {
  env DEPLOY_ROOT="$T/tree" DEPLOY_TREE="$T/tree/nixos" \
      ALIGN_LIB="$T/tree/nixos/cache-node/align-common.sh" \
      APPLY_IDENTITY="$T/tree/nixos/scripts/apply-local-identity.sh" \
      CHECK_IDENTITY="$T/tree/nixos/scripts/check-identity-before-switch.sh" \
      WEEKLY_UPDATE="$T/tree/desktop-update/weekly-update.sh" \
      IDENTITY_JSON="$T/desktop-identity.json" SNAP_WEEKLY="${SNAP_WEEKLY_OVERRIDE:-$T/snap-weekly.sh}" \
      STATUS_FILE="$T/status" LOG_FILE="$T/wlog" AUDIT_LOG="$T/audit.log" WEEKLY_AUDIT_LOG="$T/audit.log" \
      WEBHOOK_FILE="$T/no-webhook" HEALTH_CHECK_SEC=10 PROBE_RETRY_SEC=0 \
      WIN_START_H=0 WIN_END_H=8 PATH="$T/bin:$PATH" \
      bash "$BOOT" "$@" 2>&1
}

echo "== B1 窗口外 → 不切换 =="
cat > "$T/bin/date" <<'DEOF'
#!/bin/sh
case "$*" in *+%u*) echo "1";; *+%a*) echo "Mon";; *+%H*) echo "22";; *) exec /usr/bin/date "$@";; esac
DEOF
chmod +x "$T/bin/date"
out=$(run_boot); rc=$?
if [ "$rc" = "2" ] && printf '%s' "$out" | grep -q "窗口外"; then ok "B1 窗口外不切换"; else bad "B1（rc=$rc）"; fi
cat > "$T/bin/date" <<'DEOF'
#!/bin/sh
case "$*" in *+%u*) echo "7";; *+%a*) echo "Sun";; *+%H*) echo "06";; *) exec /usr/bin/date "$@";; esac
DEOF
chmod +x "$T/bin/date"

echo "== B2 --check 依赖与对齐都通过 =="
out=$(run_boot --check); rc=$?
if [ "$rc" = "0" ] && printf '%s' "$out" | grep -q "依赖校验通过" && printf '%s' "$out" | grep -q "已对齐 origin/main"; then ok "B2 --check 校验通过"; else bad "B2（rc=$rc）"; fi

echo "== B2b --check 未对齐 → 明确提示 =="
git -C "$T/tree" -c user.email=t@t -c user.name=t commit -q --allow-empty -m ahead
out=$(run_boot --check); rc=$?
if [ "$rc" = "2" ] && printf '%s' "$out" | grep -q "未对齐到 origin/main"; then ok "B2b 未对齐时拒绝"; else bad "B2b（rc=$rc）"; fi
git -C "$T/tree" reset -q --hard origin/main

echo "== B3 依赖路径缺失 → 明确失败 =="
BAD_ROOT="$T/no-such-root"
out=$(env DEPLOY_ROOT="$BAD_ROOT" WEEKLY_UPDATE="$BAD_ROOT/weekly.sh" bash "$BOOT" --check 2>&1); rc=$?
if [ "$rc" = "2" ] && printf '%s' "$out" | grep -q "依赖缺失"; then ok "B3 依赖缺失 → 明确失败"; else bad "B3（rc=$rc）"; fi

echo "== B4 --print-unit 含树外快照，且不再提供 --self-test =="
out=$(run_boot --print-unit); rc=$?
if printf '%s' "$out" | grep -q "systemd-run --unit=loongarch64nix-weekly-bootstrap" &&
   printf "%s" "$out" | grep -q "install -D -m 755" &&
   printf '%s' "$out" | grep -q "$T/snap-weekly.sh" &&
   printf '%s' "$out" | grep -q "WIN_START_H" &&
   printf '%s' "$out" | grep -q "/run/current-system/sw/bin"; then ok "B4 --print-unit 正常（快照+窗口+PATH）"; else bad "B4 --print-unit"; fi
if grep -q -- "--self-test" "$BOOT"; then bad "B4b 仍提供 --self-test"; else ok "B4b 已去掉 --self-test（不会在真机误触发切换）"; fi

echo "== B5 窗口内齐全 → 快照被执行并走到切换（--max-jobs 0、审计单元名 bootstrap） =="
export DRY_LIST=__COMPLETE__   # 新路径级探测的注入点：明确「齐全」（替身 nix 不可用时用此哨兵）
: > "$T/switch-args"
out=$(run_boot); rc=$?
if [ "$rc" = "0" ] && printf '%s' "$out" | grep -q "周更快照" && printf '%s' "$out" | grep -q "首次切换流程结束"; then ok "B5 走到快照与流程结束"; else bad "B5（rc=$rc out=$(printf '%s' "$out" | tail -1)）"; fi
if grep -q -- "--max-jobs 0" "$T/switch-args" 2>/dev/null; then ok "B5b 切换带 --max-jobs 0"; else bad "B5b 切换参数不对"; fi
if grep -q "weekly-bootstrap-first.service" "$T/audit.log" 2>/dev/null; then ok "B5c 审计行记录一次性单元名"; else bad "B5c 审计行不对"; fi
if grep -q "state=updated" "$T/status" 2>/dev/null; then ok "B5d 状态记录 updated"; else bad "B5d 状态记录不对（$(cat "$T/status" 2>/dev/null | tr '\n' ' ')）"; fi
[ -x "$T/snap-weekly.sh" ] && ok "B5e 快照文件存在且可执行" || bad "B5e 快照文件不存在"
echo "== B6 快照目录不存在时（打印命令的 install -D 与运行路径）仍能创建并执行 =="
if printf '%s' "$(run_boot --print-unit)" | grep -q "install -D -m 755"; then ok "B6a 打印命令用 install -D（自动建上级目录）"; else bad "B6a 打印命令缺 -D"; fi
if printf '%s' "$(run_boot --print-unit)" | grep -q -- "--setenv=DEPLOY_TREE="; then ok "B6b 打印命令传 DEPLOY_TREE"; else bad "B6b 缺 DEPLOY_TREE"; fi
# 模拟打印命令的快照步骤：目标父目录不存在
if install -D -m 755 "$BOOT" "$T/absent-print/deep/boot.sh" 2>/dev/null && [ -x "$T/absent-print/deep/boot.sh" ]; then ok "B6c install -D 在不存在目录下成功（与打印命令同一写法）"; else bad "B6c install -D 失败"; fi
: > "$T/switch-args"
out=$(SNAP_WEEKLY_OVERRIDE="$T/absent-run/deep/snap-weekly.sh" run_boot); rc=$?
if [ "$rc" = "0" ] && [ -x "$T/absent-run/deep/snap-weekly.sh" ] && grep -q -- "--max-jobs 0" "$T/switch-args" 2>/dev/null; then ok "B6d 运行路径在快照目录不存在时仍能快照并走到切换"; else bad "B6d（rc=$rc）"; fi

echo "== B7 --print-unit 是一次性时点，不是每周重复规则 =="
out=$(run_boot --print-unit)
if printf '%s' "$out" | grep -q "2026-12-20 00:30:00"; then ok "B7 默认一次性时点为 2026-12-20 00:30"; else bad "B7 一次性时点不对"; fi
if printf '%s' "$out" | grep -q "Sun \*-\*-\*"; then bad "B7 仍是每周重复规则"; else ok "B7 不是每周重复规则"; fi
out=$(BOOTSTRAP_AT="2026-12-20 01:15:00" run_boot --print-unit)
if printf '%s' "$out" | grep -q "2026-12-20 01:15:00"; then ok "B7b BOOTSTRAP_AT 可覆盖时点"; else bad "B7b 覆盖不生效"; fi

echo; echo "===== bootstrap 自测结果：$PASS 过 / $FAIL 失败 ====="
[ "$FAIL" = "0" ] && echo "BOOTSTRAP_ALL_OK" || echo "BOOTSTRAP_HAS_FAILURE"
exit "$FAIL"
