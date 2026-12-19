#!/usr/bin/env bash
# check-weekly-readiness.sh 的测试：替身顶替 check-desktop-closure.sh/systemctl/notify，不连真实机器。
# 覆盖：就绪→不告警；缺产物→weekly-readiness 告警且含数量；分发服务器不可达→「无法判断」告警；
#       发布作业上次失败 / deploy-attr 不可读 → 未就绪；--check-only 不发告警；模块定时器接线。
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
CHECK="$HERE/check-weekly-readiness.sh"
MODULE="$HERE/../modules/unstable-build.nix"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
pass=0; fail=0
ok() { pass=$((pass+1)); echo "  ✓ $1"; }
bad() { fail=$((fail+1)); echo "  ✗ $1"; }
has() { if grep -qF "$2" <<<"$1"; then ok "$3"; else bad "$3（未找到：$2）"; fi; }
lacks() { if grep -qF "$2" <<<"$1"; then bad "$3（不应出现：$2）"; else ok "$3"; fi; }
mkdir -p "$T/src/nixos" "$T/bin" "$T/base"
printf 'loongarch64\n' > "$T/src/nixos/deploy-attr.txt"
printf 'x\n' > "$T/identity.json"
printf '0\n' > "$T/closure-rc"
printf '0\n' > "$T/eval-rc"
printf '' > "$T/eval-out"
cat > "$T/closure.sh" <<'CSH'
#!/usr/bin/env bash
echo "closure-called $*" >> "$T/closure-calls"
cat "$T/closure-out" 2>/dev/null
exit "$(cat "$T/closure-rc")"
CSH
cat > "$T/bin/systemctl" <<'SSH'
#!/usr/bin/env bash
printf '%s\n' "${FIXTURE_PUB_RESULT:-success}"
SSH
cat > "$T/notify.sh" <<'NSH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$T/notify-calls"
NSH
chmod +x "$T/closure.sh" "$T/bin/systemctl" "$T/notify.sh"
cat > "$T/eval.sh" <<'ESH'
#!/usr/bin/env bash
echo "eval-called $*" >> "$T/eval-calls"
cat "$T/eval-out" 2>/dev/null
exit "$(cat "$T/eval-rc" 2>/dev/null || echo 0)"
ESH
chmod +x "$T/eval.sh"

run_check() {
  PATH="$T/bin:$PATH" T="$T" UNSTABLE_BASE="$T/base" UNSTABLE_WEEKLY_SRC="$T/src" \
  UNSTABLE_WEEKLY_IDENTITY="$T/identity.json" UNSTABLE_WEEKLY_CLOSURE_CHECK="$T/closure.sh" \
  UNSTABLE_WEEKLY_EVAL_CHECK="$T/eval.sh" \
  UNSTABLE_WEEKLY_ATTR_FILE="${ATTR_FILE:-$T/src/nixos/deploy-attr.txt}" \
  UNSTABLE_NOTIFY="$T/notify.sh" UNSTABLE_WEEKLY_READY_LOG="$T/ready.log" \
  UNSTABLE_PUBLISH_UNIT="loongarch64nix-publish.service" \
  bash "$CHECK" "${1:-}" 2>&1
}

echo "== W1 就绪 → 不告警 =="
: > "$T/notify-calls"; : > "$T/closure-calls"; : > "$T/eval-calls"; printf '0\n' > "$T/closure-rc"; printf '' > "$T/closure-out"; printf '0\n' > "$T/eval-rc"; printf '' > "$T/eval-out"
out="$(run_check)"; rc=$?
[ "$rc" = "0" ] && ok "W1 退出 0" || bad "W1 退出码 $rc"
has "$out" "台式机周更就绪" "W1 输出就绪"
[ -s "$T/notify-calls" ] && bad "W1 不应告警" || ok "W1 没有告警"
grep -q -- "--tmp-tree" "$T/closure-calls" && ok "W1 完整性检查用临时副本模式" || bad "W1 未用 --tmp-tree"

echo "== W2 缺产物 → weekly-readiness 告警且含数量 =="
: > "$T/notify-calls"; printf '1\n' > "$T/closure-rc"
printf '本周因缺产物未更新：a、b、c\n  - a：属于顶层包 x\n      路径：/nix/store/a\n  - b：属于顶层包 y\n      路径：/nix/store/b\n  - c：属于顶层包 z\n      路径：/nix/store/c\n' > "$T/closure-out"
out="$(run_check)"; rc=$?
[ "$rc" = "1" ] && ok "W2 退出 1" || bad "W2 退出码 $rc"
grep -q -- "--stage weekly-readiness" "$T/notify-calls" && ok "W2 走 weekly-readiness 类别" || bad "W2 类别不对"
grep -q -- "--exit 1" "$T/notify-calls" && ok "W2 告警退出码 1" || bad "W2 告警退出码不对"
grep -q "缺 6 个路径" "$T/notify-calls" && ok "W2 正文含缺失数量" || bad "W2 缺少数量的正文（$(cat "$T/notify-calls")）"
grep -q "周日照常会跳过本周" "$T/notify-calls" && ok "W2 写明后果" || bad "W2 未写后果"

echo "== W3 分发服务器不可达 → 「无法判断」告警，不冒充缺失 =="
: > "$T/notify-calls"; printf '2\n' > "$T/closure-rc"; printf '✗ 无法判断：分发服务器不可达\n' > "$T/closure-out"
out="$(run_check)"; rc=$?
[ "$rc" = "2" ] && ok "W3 退出 2" || bad "W3 退出码 $rc"
grep -q -- "--exit 2" "$T/notify-calls" && ok "W3 告警退出码 2" || bad "W3 告警退出码不对"
grep -q "无法判断" "$T/notify-calls" && ok "W3 文案是「无法判断」" || bad "W3 文案不是无法判断"

echo "== W4 发布作业上次失败 → 未就绪（不跑完整性也不冒充无法判断） =="
: > "$T/notify-calls"; : > "$T/closure-calls"; printf '0\n' > "$T/closure-rc"
out="$(FIXTURE_PUB_RESULT=failed run_check)"; rc=$?
[ "$rc" = "1" ] && ok "W4 退出 1" || bad "W4 退出码 $rc"
grep -q "Result=failed" "$T/notify-calls" && ok "W4 写明发布作业上次失败" || bad "W4 原因不对"
[ -s "$T/closure-calls" ] && bad "W4 不应再跑完整性检查" || ok "W4 前置失败就不再查完整性"

echo "== W5 deploy-attr 不可读 → 未就绪 =="
: > "$T/notify-calls"
out="$(ATTR_FILE="$T/no-attr.txt" run_check)"; rc=$?
[ "$rc" = "1" ] && ok "W5 退出 1" || bad "W5 退出码 $rc"
grep -q "deploy-attr.txt 不可读" "$T/notify-calls" && ok "W5 原因明确" || bad "W5 原因不对"

echo "== W6 --check-only 不发告警 =="
: > "$T/notify-calls"; printf '1\n' > "$T/closure-rc"
out="$(run_check --check-only)"; rc=$?
[ "$rc" = "1" ] && ok "W6 仍返回未就绪" || bad "W6 退出码 $rc"
[ -s "$T/notify-calls" ] && bad "W6 预演不应告警" || ok "W6 预演没有告警"
has "$out" "预演模式" "W6 说明预演"

echo "== W7 模块接线（周六 20:00、不补跑） =="
has "$(cat "$MODULE")" "loongarch64nix-weekly-readiness" "W7 模块含就绪巡检单元"
has "$(cat "$MODULE")" "Sat *-*-* 20:00:00" "W7 周六 20:00 触发"
has "$(cat "$MODULE")" "Persistent = false" "W7 不补跑"

echo "== W8 运行时闭包齐全但求值输入缺失 → 未就绪；补发后 PASS =="
: > "$T/notify-calls"; : > "$T/eval-calls"; printf '0\n' > "$T/closure-rc"; printf '' > "$T/closure-out"
printf '1\n' > "$T/eval-rc"; printf 'FAIL  求值输入缺失：1/2 条不在缓存\n' > "$T/eval-out"
out="$(run_check)"; rc=$?
[ "$rc" = "1" ] && ok "W8a 求值输入缺失 → 退出 1" || bad "W8a 退出码 $rc"
grep -q "求值输入不完整" "$T/notify-calls" && ok "W8a 告警写明求值输入不完整" || bad "W8a 告警文案不对（$(cat "$T/notify-calls")）"
grep -q -- "--eval-inputs-only" "$T/eval-calls" && ok "W8a 调用 readiness-check --eval-inputs-only" || bad "W8a 未调用求值输入检查"
printf '0\n' > "$T/eval-rc"; printf 'PASS  求值输入在缓存：2/2 全部 200\n' > "$T/eval-out"
: > "$T/notify-calls"
out="$(run_check)"; rc=$?
[ "$rc" = "0" ] && ok "W8b 补发后求值输入可取 → 退出 0" || bad "W8b 退出码 $rc"
[ -s "$T/notify-calls" ] && bad "W8b 就绪不应告警" || ok "W8b 没有告警"
has "$out" "求值输入可取" "W8b 输出写明求值输入可取"

echo
echo "通过 $pass 项，失败 $fail 项"
[ "$fail" -eq 0 ]
