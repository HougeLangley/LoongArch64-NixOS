#!/usr/bin/env bash
# deploy-gate.sh 的自测夹具：在临时目录里把每种情况走一遍，不碰真的 /root/deploy、不碰系统。
#
# 夹具在 PATH 最前面放了两个替身：nix（按 $FAKE_OUT 的内容回答「求值结果」，$FAKE_RC 非零时假装求值失败）
# 和 nixos-rebuild（只碰一个标记文件）。所以就算在有真的 nixos-rebuild 的机器上跑，也绝不会切换系统。
# 用法：bash test-deploy-gate.sh        （退出码 0 = 全部通过）
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GATE="$HERE/deploy-gate.sh"
# 仓库根：按仓库布局（本文件在 nixos/scripts/deploy/ 下）向上三层；三个文件平铺落地在 /root/deploy
# 时没有这个层级——这时按 DEPLOY_GATE_REPO_ROOT，或按 gate.env 里的 DEPLOY_FLAKE 推导（部署树是一份完整检出）。
has_identity_script() { [ -n "${1:-}" ] && [ -f "$1/nixos/scripts/apply-local-identity.sh" ]; }
REPO_ROOT=""
# 只认绝对路径的候选：DEPLOY_FLAKE 为空时 dirname 给出 "."，会相对「当前目录」去匹配——
# 从 /root 运行时曾因此选中 /root 下一份过时的目录拷贝，导致身份脚本用例成批误报。
absolute_or_skip() { case "${1:-}" in /*) return 0 ;; *) return 1 ;; esac; }
for cand in "${DEPLOY_GATE_REPO_ROOT:-}" \
            "$(cd "$HERE/../../.." 2>/dev/null && pwd)" \
            "$(dirname "${DEPLOY_FLAKE:-}")" \
            "$(dirname "$(sed -nE 's/^DEPLOY_FLAKE="?([^"]+)"?/\1/p' "${DEPLOY_GATE_ENV:-/root/deploy/gate.env}" 2>/dev/null | head -n1)")" \
            /root/nixos-git; do   # 最后一项与 deploy-gate.sh 的内置默认部署树一致（台式机不建 gate.env）
  absolute_or_skip "$cand" || continue
  if has_identity_script "$cand"; then REPO_ROOT="$cand"; break; fi
done
[ -n "$REPO_ROOT" ] || REPO_ROOT="${DEPLOY_GATE_REPO_ROOT:-$(cd "$HERE/../../.." 2>/dev/null && pwd)}"
case "$REPO_ROOT" in /*) ;; *) echo "仓库根不是绝对路径：'$REPO_ROOT'（自测中止）" >&2; exit 2 ;; esac
APPLY_IDENTITY="$REPO_ROOT/nixos/scripts/apply-local-identity.sh"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT

export DEPLOY_DIR="$T/deploy" DEPLOY_OPERATOR=""
# 既有用例默认按构建机目标跑（不受台式机的周日窗口与「不得本地编译」两道闸影响）；
# 台式机两道闸的用例在文末 TW/TS/TI-python 段用 DEPLOY_KIND=desktop 单独覆盖。
export DEPLOY_KIND=laptop
mkdir -p "$T/bin"
cat > "$T/bin/nix" <<'NXSHIM'
#!/usr/bin/env bash
if printf "%s" "$*" | grep -q "systemd.timers"; then cat "$TIMERS_JSON" 2>/dev/null; exit 0; fi
if [ "$1" = "build" ]; then
  touch __T__/dryrun-called
  printf '%s\n' "$*" > __T__/dryrun-args
  [ -s "__T__/dryrun.rc" ] && exit "$(cat "__T__/dryrun.rc")"
  cat "__T__/dryrun.out" 2>/dev/null
  exit 0
fi
touch __T__/eval-called
[ -s "__T__/eval.rc" ] && exit "$(cat __T__/eval.rc)"
cat __T__/eval.out
NXSHIM
cat > "$T/bin/nixos-rebuild" <<'RBSHIM'
#!/usr/bin/env bash
touch __T__/nixos-rebuild-called
echo "$*" >> __T__/nixos-rebuild-args
exit 0
RBSHIM
cat > "$T/bin/systemctl" <<'SYSCTL'
#!/usr/bin/env bash
case "$*" in
  *OnCalendar*)
    cat "$CURCAL" 2>/dev/null
    exit 0 ;;
  *LastTriggerUSec*)
    t="${2%%.*}"
    e=$(grep -F "$t" "$STAMPS" 2>/dev/null | awk '{print $2}')
    [ -n "$e" ] && date -d "@$e" "+%a %Y-%m-%d %H:%M:%S %Z"
    exit 0 ;;
esac
exit 0
SYSCTL
sed -i "s|__T__|$T|g" "$T/bin/nix" "$T/bin/nixos-rebuild" "$T/bin/systemctl"
chmod +x "$T/bin/nix" "$T/bin/nixos-rebuild" "$T/bin/systemctl"
echo "SHIM 尺寸: $(wc -c < "$T/bin/nix" 2>&1)" >> /tmp/nx221-sizes.txt
# 定时器补跑检查（本轮 前的实现依赖 nix/systemctl 替身；起）不再用 nix/systemctl 替身：用例自建闭包单元文件与 stamp 目录，见 TA 段。
chmod +x "$T/bin/"*
export PATH="$T/bin:$PATH"
# 部署树：一个真正的临时 git 仓库（带裸 origin），供部署树本地状态检查用
mkdir -p "$T/tree/nixos/modules"
printf '{ }\n' > "$T/tree/nixos/flake.nix"
printf '# 部署树本地的身份配置（按约定不入库）\n' > "$T/tree/nixos/configuration.nix"
# 公开仓库里的占位身份（提交进夹具：强制检出会回到这个状态，正是「回填被冲掉」的形态）
printf '{\n  userName = "user";\n  adminKeys = [\n  ];\n}\n' > "$T/tree/nixos/modules/users.nix"
git -C "$T/tree" init -q -b main
git -C "$T/tree" config user.email fixture@example.invalid
git -C "$T/tree" config user.name fixture
git -C "$T/tree" add -A
git -C "$T/tree" commit -qm base
git init -q --bare "$T/origin.git"
git -C "$T/tree" remote add origin "$T/origin.git"
git -C "$T/tree" push -q origin main
export DEPLOY_FLAKE="$T/tree/nixos"
# 身份文件默认指到一个不存在的路径（自测不读本机真实身份文件）；需要自动套用的用例单独覆盖
export DEPLOY_IDENTITY="$T/no-such-identity.json"
# 把夹具部署树回填成「已套用本地身份」（未提交的本地修改，模拟 apply-local-identity 的产物）
fixture_identity_backfill() {
  printf '{\n  userName = "fixture-user";\n  adminKeys = [\n    "ssh-ed25519 AAAA fixture@test"\n  ];\n}\n' > "$T/tree/nixos/modules/users.nix"
}
fixture_identity_backfill
eval_is() { printf '%s\n' "$1" > "$T/eval.out"; : > "$T/eval.rc"; rm -f "$T/eval-called"; }
A=/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-nixos-system-test-A
B=/nix/store/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb-nixos-system-test-B
C=/nix/store/cccccccccccccccccccccccccccccccccccc-nixos-system-test-C
D=/nix/store/dddddddddddddddddddddddddddddddddddddd-nixos-system-test-D
eval_is "$A"
pass=0; fail=0
ok()   { pass=$((pass+1)); echo "  ✓ $1"; }
bad()  { fail=$((fail+1)); echo "  ✗ $1"; }

# 仓库根必须是绝对路径，且不随调用者的当前目录变化（从 /root 运行时曾选中 /root 下一份过时的目录拷贝）
case "$REPO_ROOT" in /*) ok "仓库根是绝对路径：$REPO_ROOT" ;; *) bad "仓库根不是绝对路径：'$REPO_ROOT'" ;; esac
check() { if [ "$2" = "$3" ]; then ok "$1（退出码 $3）"; else bad "$1（期望退出码 $2，实际 $3）"; fi; }
has()  { echo "$1" | grep -q -- "$2" && ok "$3" || bad "$3"; }
aud() { grep -q -- "$1" "$DEPLOY_DIR/deploy.log" 2>/dev/null && ok "审计里有：$1" || bad "审计里缺：$1"; }
state_of() { awk -F'\t' -v c="$1" '$2==c{st=$4} END{print st}' "$DEPLOY_DIR/smoke-ok.txt" 2>/dev/null; }

echo "== T1 没有放行记录时发起切换：被拒绝，命令不执行"
rm -f "$T/marker" "$T/nixos-rebuild-called"
out="$("$GATE" switch --operator 甲 --accept-timer-catchup --closure "$A" -- sh -c "touch $T/marker; echo 不该出现" 2>&1)"; rc=$?
check "拒绝切换" 4 "$rc"
has "$out" "拒绝切换" "有拒绝输出"
has "$out" "smoke-ok.txt（0 条可用）" "正确显示可用记录条数"
[ -e "$T/marker" ] && bad "命令被执行了" || ok "被包装的命令没有执行"
aud "action=switch.*result=refused_no_release"

echo "== T2 登记放行：演练不写记录，正式写"
out="$("$GATE" release --closure "$A" --operator 甲 --note 演练 --accept-timer-catchup --dry-run 2>&1)"; rc=$?
check "演练登记" 0 "$rc"; [ -e "$DEPLOY_DIR/smoke-ok.txt" ] && bad "演练却写了记录" || ok "演练没有写记录"
printf '试启动日志（%s）：进程 deepseek-harness-desktop 正常运行 40 秒\n' "$A" > "$T/trial-a.log"
"$GATE" release --closure "$A" --operator 甲 --accept-timer-catchup --note "试启动通过" --evidence "$T/trial-a.log" >/dev/null 2>&1; check "正式登记" 0 "$?"
out="$("$GATE" status 2>/dev/null)"; echo "$out" | grep -q "ACTIVE" && ok "状态里能看到可用记录" || bad "状态里看不到记录"
"$GATE" release --closure "/etc/hostname" --operator 甲 --accept-timer-catchup >/dev/null 2>&1; check "不是系统闭包路径会被拒" 2 "$?"
echo "== T2.5 试启动证据核验（2026-12-11 加）"
out="$("$GATE" release --closure "$B" --operator 甲 --accept-timer-catchup --evidence "$T/no-such-trial.log" --note x 2>&1)"; rc=$?
check "证据文件不存在被拒" 2 "$rc"; has "$out" "试启动证据文件不存在——$T/no-such-trial.log" "拒绝原因写明缺失的文件"
: > "$T/empty-trial.log"
out="$("$GATE" release --closure "$B" --operator 甲 --accept-timer-catchup --evidence "$T/empty-trial.log" --note x 2>&1)"; rc=$?
check "证据文件为空被拒" 2 "$rc"; has "$out" "试启动证据文件为空" "拒绝原因写明空文件"
printf '试启动日志（不含闭包路径）：应用运行正常\n' > "$T/trial-nohash.log"
"$GATE" release --closure "$B" --operator 甲 --accept-timer-catchup --note 试启动通过 --evidence "$T/trial-nohash.log" >/dev/null 2>&1; check "存在且非空的证据照常放行" 0 "$?"
grep -q "证据中未发现目标闭包路径" "$DEPLOY_DIR/smoke-ok.txt" && ok "无哈希证据如实标注「未发现目标闭包路径」" || bad "记录缺「未发现目标闭包路径」标注"
grep -q "证据中含目标闭包路径" "$DEPLOY_DIR/smoke-ok.txt" && ok "含哈希证据标注「含目标闭包路径」" || bad "记录缺「含目标闭包路径」标注"

echo "== T3 有放行记录：演练模式走通，不执行、不作废"
rm -f "$T/marker" "$T/nixos-rebuild-called"
out="$("$GATE" switch --operator 甲 --accept-timer-catchup --closure "$A" --dry-run -- sh -c "touch $T/marker" 2>&1)"; rc=$?
check "演练走通" 0 "$rc"
has "$out" "演练" "标明是演练"
[ -e "$T/marker" ] || [ -e "$T/nixos-rebuild-called" ] && bad "演练却执行了命令" || ok "演练没有执行命令"
[ "$(state_of "$A")" = ACTIVE ] && ok "演练后放行记录仍可用" || bad "演练后记录被作废了"
aud "action=switch.*result=dryrun_ok"

echo "== T4 一边占着锁，另一边再发起：第二个立即退出，而且不去求值"
ln -sfn "$A" "$T/cur"; export DEPLOY_CURRENT_SYSTEM="$T/cur"
"$GATE" sync --operator 乙 -- sleep 4 >/dev/null 2>&1 &
bg=$!
for i in $(seq 1 30); do [ -e "$DEPLOY_DIR/deploy.lock.holder" ] && break; sleep 0.1; done
rm -f "$T/eval-called"
t0=$(date +%s%N)
out="$("$GATE" switch --operator 甲 --dry-run 2>&1)"; rc=$?
t1=$(date +%s%N); ms=$(( (t1-t0)/1000000 ))
check "锁被占时切换被拒" 3 "$rc"
has "$out" "锁从 20" "说明了锁从几点开始被占"
has "$out" "执行人：乙" "说明了是谁占着"
has "$out" "对方在跑：sleep 4" "说明了对方在跑什么"
[ "$(grep -c "^命令" "$DEPLOY_DIR/deploy.lock.holder")" = 1 ] && ok "持有者信息里命令只写一行" || bad "持有者信息里命令重复"
[ "$ms" -lt 1500 ] && ok "立即退出（${ms} 毫秒，没有等对方）" || bad "等了 ${ms} 毫秒"
[ -e "$T/eval-called" ] && bad "锁没拿到却去求值了" || ok "锁没拿到就不求值（先拿锁再求值）"
st="$("$GATE" status 2>/dev/null)"; echo "$st" | grep -q "正被占用" && ok "占锁期间 status 显示被占用" || bad "占锁期间 status 没显示被占用"
has "$st" "执行人	乙" "status 里能看到占用者"
wait $bg 2>/dev/null
[ -e "$DEPLOY_DIR/deploy.lock.holder" ] && bad "对方结束后持有者信息没清理" || ok "对方结束后持有者信息已清理"
st="$("$GATE" status 2>/dev/null)"; echo "$st" | grep -q "没有被占" && ok "对方结束后 status 显示没有被占" || bad "对方结束后 status 仍显示被占"

echo "== T5 真实切换（用替身命令）：执行、作废放行记录、再切被拒"
rm -f "$T/marker"
out="$("$GATE" switch --operator 甲 --accept-timer-catchup --closure "$A" -- sh -c "touch $T/marker" 2>&1)"; rc=$?
check "切换成功" 0 "$rc"; has "$out" "无法知道这条命令会切到哪里" "带自定义命令时有醒目提示"
[ -e "$T/marker" ] && ok "命令被执行" || bad "命令没有执行"
[ "$(state_of "$A")" = CONSUMED ] && ok "放行记录已作废（CONSUMED）" || bad "放行记录没有作废（$(state_of "$A")）"
"$GATE" switch --operator 甲 --accept-timer-catchup --closure "$A" -- true >/dev/null 2>&1; check "同一闭包再切被拒（记录已作废）" 4 "$?"
out="$("$GATE" switch --operator 甲 -- sh -c "touch $T/marker" 2>&1)"; rc=$?
check "自定义命令但不给 --closure：拒绝" 2 "$rc"; has "$out" "必须用 --closure" "说明了要指明核对哪个闭包"

echo "== T5b 不带 -- 命令：选用原有切换命令（演练，不执行）"
"$GATE" release --closure "$D" --operator 甲 --accept-timer-catchup >/dev/null 2>&1
eval_is "$D"; rm -f "$T/nixos-rebuild-called"
out="$("$GATE" switch --operator 甲 --accept-timer-catchup --closure "$D" --dry-run 2>&1)"; rc=$?
check "--closure 与求值结果一致：演练走通" 0 "$rc"
has "$out" "nixos-rebuild switch --flake" "默认命令就是原有的切换命令"
[ -e "$T/nixos-rebuild-called" ] && bad "演练却执行了命令" || ok "演练没有执行命令"
[ "$(state_of "$D")" = ACTIVE ] && ok "演练后放行记录仍可用" || bad "演练后记录被作废了"
out="$("$GATE" switch --operator 甲 --accept-timer-catchup --dry-run 2>&1)"; check "不带 --closure：直接用求值结果核对，演练走通" 0 "$rc"
eval_is "$A"

echo "== T6 对抗用例：登记了 A，部署树求值出来的是没放行的 B，带 --closure A 切换 → 必须拒绝、什么都不执行"
eval_is "$B"; rm -f "$T/marker" "$T/nixos-rebuild-called"
out="$("$GATE" switch --operator 甲 --accept-timer-catchup --closure "$A" 2>&1)"; rc=$?
check "拒绝切换" 2 "$rc"
has "$out" "不一致" "说明了 --closure 与求值结果不一致"
has "$out" "实际会切到的）：$B" "指出了实际会切到的闭包"
[ -e "$T/nixos-rebuild-called" ] || [ -e "$T/marker" ] && bad "却执行了切换命令" || ok "没有执行任何命令"
aud "action=switch.*result=refused_crosscheck.*evaluated=$B"
eval_is "$A"
"$GATE" release --closure "$C" --operator 甲 --accept-timer-catchup >/dev/null 2>&1
rm -f "$T/marker"
out="$("$GATE" switch --operator 甲 --accept-timer-catchup --closure "$C" -- sh -c "touch $T/marker" 2>&1)"; rc=$?
check "带自定义命令又带 --closure：不交叉核对（命令可能针对别的部署树），照常执行" 0 "$rc"
has "$out" "无法知道这条命令会切到哪里" "带自定义命令时有醒目提示"
[ -e "$T/marker" ] && ok "自定义命令被执行（这是操作人自己的责任，脚本已提示）" || bad "自定义命令没有执行"
eval_is "$A"
"$GATE" revoke --closure "$C" --operator 甲 >/dev/null 2>&1

echo "== T7 命令成功但当前系统不是放行的闭包：标成 MISMATCH，status 醒目显示"
"$GATE" release --closure "$B" --operator 甲 --accept-timer-catchup >/dev/null 2>&1
ln -sfn "$A" "$T/cur"
out="$("$GATE" switch --operator 甲 --accept-timer-catchup --closure "$B" -- sh -c "exit 0" 2>&1)"; rc=$?
check "命令本身成功" 0 "$rc"
has "$out" "不是放行的闭包" "有告警"
has "$out" "没试启动过的系统" "说明现在跑的是没试启动过的系统"
[ "$(state_of "$B")" = MISMATCH ] && ok "放行记录标成 MISMATCH" || bad "放行记录状态不对（$(state_of "$B")）"
out="$("$GATE" status 2>/dev/null)"; has "$out" "!! MISMATCH" "status 里醒目显示"
aud "result=closure_mismatch"
"$GATE" switch --operator 甲 --accept-timer-catchup --closure "$B" -- true >/dev/null 2>&1; check "MISMATCH 的记录不能再用（切换被拒）" 4 "$?"

echo "== T8 绕过：不写原因被拒；写原因可执行并留痕"
"$GATE" bypass --operator 甲 -- true >/dev/null 2>&1; check "不写原因被拒" 5 "$?"
rm -f "$T/marker"
"$GATE" bypass --operator 甲 --reason "演练：故障恢复" -- sh -c "touch $T/marker" >/dev/null 2>&1; check "写原因后执行" 0 "$?"
[ -e "$T/marker" ] && ok "命令被执行" || bad "命令没有执行"
aud "action=bypass.*result=ok"; aud "reason=演练：故障恢复"

echo "== T8b 绕过时可等待锁：--wait 秒数内对方结束就能继续"
"$GATE" sync --operator 乙 -- sleep 1 >/dev/null 2>&1 &
bg=$!
for i in $(seq 1 20); do [ -e "$DEPLOY_DIR/deploy.lock.holder" ] && break; sleep 0.05; done
t0=$(date +%s%N)
"$GATE" bypass --operator 甲 --reason "演练：等锁" --wait 5 -- true >/dev/null 2>&1; rc=$?
t1=$(date +%s%N); ms=$(( (t1-t0)/1000000 ))
check "等到了锁并执行" 0 "$rc"
[ "$ms" -ge 500 ] && ok "确实等了对方（${ms} 毫秒）" || bad "没有等对方（${ms} 毫秒）"
wait $bg 2>/dev/null

echo "== T9 撤销放行"
"$GATE" release --closure "$C" --operator 甲 --accept-timer-catchup >/dev/null 2>&1
"$GATE" revoke --closure "$C" --operator 甲 --note "登记错了" >/dev/null 2>&1; check "撤销" 0 "$?"
"$GATE" switch --operator 甲 --accept-timer-catchup --closure "$C" -- true >/dev/null 2>&1; check "撤销后切换被拒" 4 "$?"

echo "== T10 不写执行人：拒绝"
"$GATE" switch --closure "$A" -- true >/dev/null 2>&1; check "缺执行人被拒" 2 "$?"

echo "== T11 求不出目标闭包：以退出码 2 结束，不带空闭包往下走"
printf '1\n' > "$T/eval.rc"
out="$("$GATE" switch --operator 甲 2>&1)"; rc=$?
check "求值失败即止" 2 "$rc"
has "$out" "没有执行任何命令" "说明没有执行命令"
has "$out" "求值时的报错" "带出求值的报错"
tail -1 "$DEPLOY_DIR/deploy.log" | grep -q "refused_no_release" && bad "求值失败却记成了拒绝切换" || ok "没有误记成拒绝切换"
: > "$T/eval.rc"

echo "== T12 残留的持有者信息：下一个拿到锁的人清理并留痕"
mkdir -p "$DEPLOY_DIR"; printf '开始时间\t某个过去的时间\n进程号\t1\n' > "$DEPLOY_DIR/deploy.lock.holder"
out="$("$GATE" gc --operator 丙 -- true 2>&1)"; rc=$?
check "回收动作走通" 0 "$rc"
has "$out" "上一任持有者" "提示清理了残留信息"
aud "result=stale_holder_cleaned"
[ -e "$DEPLOY_DIR/deploy.lock.holder" ] && bad "残留信息还在" || ok "残留信息已清掉"

echo "== T13 垃圾回收与同步没给命令：拒绝"
"$GATE" gc --operator 丙 >/dev/null 2>&1; check "gc 缺命令" 2 "$?"
"$GATE" sync --operator 丙 >/dev/null 2>&1; check "sync 缺命令" 2 "$?"

echo "== T14 未带证据的登记如实标注（放在无证据登记发生之后）"
grep -q "核验：未提供试启动证据文件" "$DEPLOY_DIR/smoke-ok.txt" && ok "未带证据的登记如实标注「未提供」" || bad "未带证据的登记缺「未提供」标注"

echo "== T15 部署树本地状态检查（2026-12-11 加）"
"$GATE" sync --operator 甲 -- echo clean-sync >/dev/null 2>&1; check "部署树只有预期回填改动时同步照常" 0 "$?"
# 约定本地文件（真实路径带 nixos/ 前缀）有未提交改动：不加确认也放行
printf 'local identity\n' >> "$T/tree/nixos/configuration.nix"
"$GATE" sync --operator 甲 -- echo x >/dev/null 2>&1; check "约定文件的未提交改动不拦（带前缀路径）" 0 "$?"
git -C "$T/tree" checkout -q -- nixos/configuration.nix
# 未跟踪文件不算违规（同步命令不会动它们）
printf 'stray\n' > "$T/tree/nixos/untracked-stray.txt"
"$GATE" sync --operator 甲 -- echo x >/dev/null 2>&1; check "未跟踪文件不拦" 0 "$?"
rm -f "$T/tree/nixos/untracked-stray.txt"
# 非约定文件的未提交改动：默认拒绝，显式确认后放行
printf 'local change\n' >> "$T/tree/nixos/flake.nix"
"$GATE" sync --operator 甲 -- echo x >/dev/null 2>&1; rc=$?
check "已跟踪文件未提交改动被拦" 2 "$rc"
"$GATE" sync --operator 甲 --discard-local -- echo discard-ok >/dev/null 2>&1; check "未提交改动显式确认后放行" 0 "$?"
aud "action=sync.*result=discard_confirmed.*operator=甲"
# 只在本机的提交：默认拒绝，显式确认后放行
git -C "$T/tree" add -A; git -C "$T/tree" commit -qm "只在本机的提交：本地改动"
"$GATE" sync --operator 甲 -- echo x >/dev/null 2>&1; rc=$?
check "只在本机的提交被拦" 2 "$rc"
"$GATE" sync --operator 甲 --discard-local -- echo x >/dev/null 2>&1; check "本地提交显式确认后放行" 0 "$?"
aud "result=discard_confirmed.*只在本机的提交"

# gate.env（按机器持久配置，2026-12-12 加）：三种情况
# 情况 1：无配置文件 → 默认行为不变（流程照常、无配置读取副作用）
mkdir -p "$T/gateenv-dir"
export DEPLOY_GATE_ENV="$T/gateenv-dir/gate.env"; rm -f "$DEPLOY_GATE_ENV"
eval_is "$A"; : > "$T/eval.rc"
# 前段用例在树上留了「只在本机的提交」——先重置回 origin/main，给本组一个干净起点
git -C "$T/tree" reset -q --hard origin/main
out="$("$GATE" sync --operator 甲 -- echo gateenv-default-ok 2>&1)"; rc=$?
check "gate.env 不存在时默认行为不变" 0 "$rc"
# 情况 2：配置文件指定另一路径（被正确采用）
mkdir -p "$T/tree2/nixos"; printf '{ }\n' > "$T/tree2/nixos/flake.nix"
git -C "$T/tree2" init -q -b main; git -C "$T/tree2" config user.email f@e.invalid; git -C "$T/tree2" config user.name f
git -C "$T/tree2" add -A; git -C "$T/tree2" commit -qm tree2
git init -q --bare "$T/tree2-origin.git"
git -C "$T/tree2" remote add origin "$T/tree2-origin.git"
git -C "$T/tree2" push -q origin main
printf 'DEPLOY_FLAKE=%s/tree2/nixos\n' "$T" > "$DEPLOY_GATE_ENV"
unset DEPLOY_FLAKE
eval_is "$A"; : > "$T/eval.rc"
out="$("$GATE" sync --operator 甲 -- echo tree2-ok 2>&1)"; rc=$?
check "gate.env 指定另一路径被采用（tree2 干净时放行）" 0 "$rc"
printf 'local change\n' >> "$T/tree2/nixos/flake.nix"
eval_is "$A"; : > "$T/eval.rc"
out="$("$GATE" sync --operator 甲 -- echo x 2>&1)"; rc=$?
check "gate.env 的路径真被检查（tree2 脏时被拒）" 2 "$rc"
has "$out" "未同步到主线的本地内容" "拒绝原因指向 tree2 的本地改动"
# 情况 3：配置文件指向非 git 目录 → 明确拒绝并提示（含当前取值与 README 指向）
rm -rf "$T/notagit"; mkdir -p "$T/notagit/nixos"
printf 'DEPLOY_FLAKE=%s/notagit/nixos\n' "$T" > "$DEPLOY_GATE_ENV"
eval_is "$A"; : > "$T/eval.rc"
out="$("$GATE" sync --operator 甲 -- echo x 2>&1)"; rc=$?
check "gate.env 指向非 git 目录被拒" 2 "$rc"
has "$out" "不是 git 仓库" "有明确拒绝输出"
has "$out" "README.md" "提示里指向 README"
unset DEPLOY_GATE_ENV
# gate.env 段把树 reset 回了占位身份、也 unset 了 DEPLOY_FLAKE——给后面的 release 用例恢复夹具树与回填
export DEPLOY_FLAKE="$T/tree/nixos"
fixture_identity_backfill

# 定时器补跑检查（本轮重写）：夹具与环境无关——用例自建闭包单元文件与 stamp 目录
# （GATE_STAMP_DIR 注入），不读机器真实状态、不依赖 python3/nix；含反例。
mk_timer_unit() { # $1=closure $2=单元名(不含.timer) $3=Persistent $4=OnCalendar $5=是否挂timers.target(0/1)
  mkdir -p "$1/etc/systemd/system"
  { echo "[Timer]"; echo "OnCalendar=$4"; echo "Persistent=$3"; echo "[Install]";     [ "$5" = "1" ] && echo "WantedBy=timers.target"; } > "$1/etc/systemd/system/$2.timer"
}
mk_stamp() { mkdir -p "$STAMPDIR"; touch -d "$1" "$STAMPDIR/stamp-loongarch64nix-update.timer"; }
STAMPDIR="$T/stampdir"; export GATE_STAMP_DIR="$STAMPDIR"; export GATE_STORE_ROOT="$T/store"
A_TA="$T/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-nixos-system-test-A"   # TA/TC/TD/TF 共用的闭包路径，各用例重建其单元文件

echo "== TA 周日 18:00、戳在 6 天前（上次触发早于最近应触发）→ 拦；带确认参数放行并记审计 =="
mk_timer_unit "$A_TA" loongarch64nix-update true "Sun *-*-* 18:00:00" 1
mk_stamp "7 days ago"
unset ACCEPT_TIMER_CATCHUP
out="$("$GATE" release --closure "$A_TA" --operator 甲 --note n1 2>&1)"; rc=$?
check "TA 检出补跑时拒绝登记" 2 "$rc"
has "$out" "会立刻补跑" "有醒目告警"
has "$out" "--accept-timer-catchup" "提示确认参数"
has "$out" "定时器补跑检查清单" "有清单输出"
[ -f "$DEPLOY_DIR/smoke-ok.txt" ] && ok "拒绝未写放行记录" || bad "拒绝却写了放行记录"
out="$("$GATE" release --closure "$A_TA" --operator 甲 --note n2 --accept-timer-catchup 2>&1)"; rc=$?
check "TA 带确认参数后放行" 0 "$rc"
aud "timer_catchup.*accepted"

echo "== TA2/TA3/TA4 别名与星期前缀形态（daily/weekly/Fri 前缀）=="
mk_timer_unit "$A_TA" loongarch64nix-update true "daily" 1
mk_stamp "30 minutes ago"
out="$("$GATE" release --closure "$A_TA" --operator 甲 --note n2b --accept-timer-catchup 2>&1)"; rc=$?
check "TA2 daily 别名（戳在今日 00:00 后）放行" 0 "$rc"
mk_timer_unit "$A_TA" loongarch64nix-update true "weekly" 1
mk_stamp "3 days ago"
out="$("$GATE" release --closure "$A_TA" --operator 甲 --note n2c --accept-timer-catchup 2>&1)"; rc=$?
check "TA3 weekly 别名（戳在上周日 00:00 后）放行" 0 "$rc"
mk_timer_unit "$A_TA" loongarch64nix-update true "Fri *-*-* 05:00:00" 1
mk_stamp "7 days ago"
unset ACCEPT_TIMER_CATCHUP
out="$("$GATE" release --closure "$A_TA" --operator 甲 --note n2d 2>&1)"; rc=$?
check "TA4 Fri 前缀、戳早于最近周五 05:00 → 拦" 2 "$rc"
has "$out" "早于最近应触发时刻" "Fri 前缀按星期推算"

echo "== TB 周日 18:00、戳在 1 小时前（不早于最近应触发）→ 放行且无告警 =="
mk_stamp "1 hour ago"
unset ACCEPT_TIMER_CATCHUP
out="$("$GATE" release --closure "$A_TA" --operator 甲 --note n3 2>&1)"; rc=$?
check "TB 戳较新时不拦" 0 "$rc"
echo "$out" | grep -q "检出会立刻补跑" && bad "TB 误告警" || ok "TB 无补跑告警"
has "$out" "无会立刻补跑的定时器" "有无风险结论"

echo "== TC 新启用（目标机无触发戳）→ 按会补跑拦 =="
rm -rf "$STAMPDIR"
out="$("$GATE" release --closure "$A_TA" --operator 甲 --note n4 2>&1)"; rc=$?
check "TC 无戳按保守拒绝" 2 "$rc"
has "$out" "没有该定时器的触发戳" "说明新启用即会补跑"

echo "== TD 无法推算的 OnCalendar 形态 → 如实报无法推算并按保守拦 =="
mk_timer_unit "$A_TA" loongarch64nix-update true "*:0/5" 1
out="$("$GATE" release --closure "$A_TA" --operator 甲 --note n5 2>&1)"; rc=$?
check "TD 无法推算按保守拒绝" 2 "$rc"
has "$out" "无法推算" "如实说明推算不了"

echo "== TF Persistent=false → 无风险放行，清单列出 =="
mk_timer_unit "$A_TA" loongarch64nix-update false "Sun *-*-* 18:00:00" 1
out="$("$GATE" release --closure "$A_TA" --operator 甲 --note n6 2>&1)"; rc=$?
check "TF Persistent=false 放行" 0 "$rc"
has "$out" "不会补跑，无风险" "清单说明 Persistent=false 无风险"

echo "== TE 闭包里没有单元文件 → 回退读运行系统并说明口径（宿主机实况）=="
out="$("$GATE" release --closure "$T/store/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb-nixos-system-test-empty" --operator 甲 --note n7 2>&1)"; rc=$?
echo "[TE-debug] out=$out"
if [ -d /run/current-system/etc/systemd/system ] && ls /run/current-system/etc/systemd/system/*.timer >/dev/null 2>&1; then
  has "$out" "改按当前运行系统" "有回退口径说明"
  case "$rc" in 0|2) ok "TE 回退到运行系统后按其定时器实况给出结论（rc=$rc）";; *) bad "TE 异常退出码 $rc";; esac
else
  has "$out" "都没有定时器单元文件" "如实说明两处都取不到"
  check "TE 两处都取不到时按保守拒绝" 2 "$rc"
fi

# 同步命令在部署树内执行（2026-12-12 加）：不依赖调用者的当前目录
echo "== TG timers 只读子命令：单独跑补跑检查（不需要 --operator）+反例 =="
mk_timer_unit "$A_TA" loongarch64nix-update true "Sun *-*-* 18:00:00" 1
mk_stamp "7 days ago"
unset ACCEPT_TIMER_CATCHUP
out="$("$GATE" timers --closure "$A_TA" 2>&1)"; rc=$?
check "TG1 timers 检出会补跑时 rc=1" 1 "$rc"
has "$out" "定时器补跑检查清单" "有清单输出"
has "$out" "会立刻补跑" "有醒目告警"
mk_timer_unit "$A_TA" loongarch64nix-update false "Sun *-*-* 18:00:00" 1
out="$("$GATE" timers --closure "$A_TA" 2>&1)"; rc=$?
check "TG2 timers 无风险时 rc=0 放行" 0 "$rc"
has "$out" "无会立刻补跑的定时器" "有无风险结论"
out="$("$GATE" timers 2>&1)"; rc=$?
check "TG3 缺 --closure 被拒" 2 "$rc"
has "$out" "timers 需要 --closure" "提示用法"
out="$("$GATE" timers --closure /run/current-system 2>&1)"; rc=$?
check "TG4 closure 格式错被拒" 2 "$rc"
has "$out" "要填系统闭包路径" "有明确拒绝与格式说明"
out="$("$GATE" timers --closure "$A_TA" --accept-timer-catchup 2>&1)"; rc=$?
check "TG5 timers 拒绝 --accept-timer-catchup（只读入口不接受确认）" 2 "$rc"
has "$out" "不接受 --accept-timer-catchup" "提示只读入口不接受确认参数"

echo "== T224 同步命令 cd 到部署树：不依赖调用者当前目录 =="
out="$(cd /tmp && DEPLOY_FLAKE="$T/tree/nixos" "$GATE" sync --operator 甲 --discard-local -- pwd 2>&1)"; rc=$?
check "T224 sync 带命令走通（退出码 0）" 0 "$rc"
echo "$out" | grep -qF "$T/tree/nixos" && ok "T224 命令在部署树内执行（pwd 指向部署树）" || bad "T224 命令不在部署树内执行"
aud "action=sync.*result=ok"
out="$(cd /tmp && DEPLOY_FLAKE="$T/tree/nixos" "$GATE" sync --operator 甲 --discard-local -- printf '[%s]\n' 'a b' 2>&1)"; rc=$?
check "T224b 带空格参数 sync 走通" 0 "$rc"
printf '%s\n' "$out" | grep -qF '[a b]' && ok "带空格参数原样传出（一行 [a b]）" || bad "带空格参数被拆坏"
printf '%s\n' "$out" | grep -qF 'a]n[b]' && bad "出现参数拆坏痕迹" || ok "无拆坏痕迹"
out="$(cd /tmp && DEPLOY_FLAKE="$T/tree/nixos" "$GATE" sync --operator 甲 --discard-local -- printf '%s\n' 'say "hi"' 2>&1)"; rc=$?
check "T224c 含双引号参数 sync 走通" 0 "$rc"
printf '%s\n' "$out" | grep -qF 'say "hi"' && ok "含双引号参数不被拆（say "hi" 原样）" || bad "含双引号参数被拆"

echo "== TI 本地身份两道保护（sync 后自动恢复 / release 前检查；独立夹具）=="
# 独立夹具：提交的是占位身份（userName=user、adminKeys 空），回填是未提交的本地修改——
# 这正是「强制检出把回填冲掉」的形态。部署树里的 apply 脚本用桩：记录调用参数并按身份文件改写配置。
# 前面的定时器用例把 GATE_STORE_ROOT 指到了替身目录；本段用真实形态的 /nix/store 闭包路径，恢复默认。
unset GATE_STORE_ROOT
IDREPO="$T/idrepo"; IDTREE="$IDREPO/nixos"
mkdir -p "$IDTREE/modules/desktop" "$IDTREE/scripts"
printf '{ }\n' > "$IDTREE/flake.nix"
printf '{\n  userName = "user";\n  adminKeys = [\n  ];\n}\n' > "$IDTREE/modules/users.nix"
printf '{\n  home-manager.users.user = { };\n}\n' > "$IDTREE/configuration.nix"
printf '{\n  home.username = "user";\n  home.homeDirectory = "/home/user";\n}\n' > "$IDTREE/modules/home.nix"
printf '{\n  user = "user";\n}\n' > "$IDTREE/modules/desktop/gnome.nix"
cat > "$IDTREE/scripts/apply-local-identity.sh" <<'IDAPPLY'
#!/usr/bin/env bash
set -euo pipefail
tree="$1"; ident="$2"
echo "APPLY $tree $ident" >> "${ID_APPLY_LOG:?}"
name="$(sed -nE 's/.*"userName"[[:space:]]*:[[:space:]]*"([^"]+)".*/\1/p' "$ident" | head -1)"
[ -n "$name" ] || { echo "夹具 apply：身份文件缺 userName" >&2; exit 1; }
printf '{\n  userName = "%s";\n  adminKeys = [\n    "ssh-ed25519 AAAA fixture@test"\n  ];\n}\n' "$name" > "$tree/modules/users.nix"
sed -i "s/^\(\s*home-manager\.users\.\)[A-Za-z_][A-Za-z0-9_-]*/\1$name/" "$tree/configuration.nix"
sed -i "s/^\(\s*home\.username\s*=\s*\)\"[^\"]*\";/\1\"$name\";/; s|^\(\s*home\.homeDirectory\s*=\s*\)\"/home/[^\"]*\";|\1\"/home/$name\";|" "$tree/modules/home.nix"
sed -i "s/^\(\s*user\s*=\s*\)\"[^\"]*\";/\1\"$name\";/" "$tree/modules/desktop/gnome.nix"
exit 0
IDAPPLY
chmod +x "$IDTREE/scripts/apply-local-identity.sh"
git -C "$IDREPO" init -q -b main
git -C "$IDREPO" config user.email fixture@example.invalid
git -C "$IDREPO" config user.name fixture
git -C "$IDREPO" add -A
git -C "$IDREPO" commit -qm base
git init -q --bare "$T/idorigin.git"
git -C "$IDREPO" remote add origin "$T/idorigin.git"
git -C "$IDREPO" push -q origin main
export ID_APPLY_LOG="$T/id-apply-calls"; rm -f "$ID_APPLY_LOG"
ID_GOOD="$T/id-identity-good.json"
printf '{ "userName": "fixture-id", "authorizedKeys": ["ssh-ed25519 AAAA fixture@test"] }\n' > "$ID_GOOD"
ID_BAD="$T/id-identity-bad.json"
printf '{ "authorizedKeys": [] }\n' > "$ID_BAD"

# TI1：部署树仍是公开占位身份 → release 必须被拒，且不写放行记录
before="$(grep -cF "$A" "$DEPLOY_DIR/smoke-ok.txt" 2>/dev/null || true)"
out="$(DEPLOY_FLAKE="$IDTREE" "$GATE" release --closure "$A" --operator 甲 --accept-timer-catchup 2>&1)"; rc=$?
check "TI1 未回填身份时 release 被拒" 2 "$rc"
has "$out" "部署树未回填本地身份" "拒绝文案点明未回填"
has "$out" "占位值 user" "说明 userName 仍是占位值"
after="$(grep -cF "$A" "$DEPLOY_DIR/smoke-ok.txt" 2>/dev/null || true)"
[ "$before" = "$after" ] && ok "TI1 拒绝未写放行记录" || bad "TI1 拒绝却写了放行记录"

# TI1b：用户名换了但公钥为空 → 仍算未回填
printf '{\n  userName = "someone";\n  adminKeys = [\n  ];\n}\n' > "$IDTREE/modules/users.nix"
out="$(DEPLOY_FLAKE="$IDTREE" "$GATE" release --closure "$A" --operator 甲 --accept-timer-catchup 2>&1)"; rc=$?
check "TI1b 公钥为空仍被拒" 2 "$rc"
has "$out" "adminKeys 为空" "说明公钥为空"
git -C "$IDREPO" checkout -q -- nixos/modules/users.nix

# TI2：占位树 + 身份文件 → sync 自动套用，apply 被真实调用（断言参数），之后 release 放行
out="$(DEPLOY_FLAKE="$IDTREE" DEPLOY_IDENTITY="$ID_GOOD" "$GATE" sync --operator 甲 -- true 2>&1)"; rc=$?
check "TI2 占位树 + 身份文件 → sync 自动恢复（rc=0）" 0 "$rc"
has "$out" "已重新套用本地身份" "打印「已重新套用本地身份」"
grep -q 'userName = "fixture-id"' "$IDTREE/modules/users.nix" && ok "树里 userName 已按身份文件套用" || bad "树里身份没套用"
grep -qF "APPLY $IDTREE $ID_GOOD" "$ID_APPLY_LOG" 2>/dev/null && ok "apply 脚本被真实调用且参数正确" || bad "apply 调用参数不对"
aud "action=sync.*result=identity_applied"
out="$(DEPLOY_FLAKE="$IDTREE" "$GATE" release --closure "$A" --operator 甲 --accept-timer-catchup 2>&1)"; rc=$?
check "TI2b 回填后 release 放行" 0 "$rc"
has "$out" "本地身份检查通过" "release 打印身份检查通过"

# TI3：回填被强制检出冲掉后再 sync → 自动恢复（这是今天事故的形态）
git -C "$IDREPO" checkout -q -- nixos/modules/users.nix nixos/configuration.nix nixos/modules/home.nix nixos/modules/desktop/gnome.nix
grep -q 'userName = "user"' "$IDTREE/modules/users.nix" && ok "TI3 前置：回填已被冲掉（回到占位值）" || bad "TI3 前置：回填没被冲掉"
rm -f "$ID_APPLY_LOG"
out="$(DEPLOY_FLAKE="$IDTREE" DEPLOY_IDENTITY="$ID_GOOD" "$GATE" sync --operator 甲 -- true 2>&1)"; rc=$?
check "TI3 回填被冲掉后再 sync → 自动恢复（rc=0）" 0 "$rc"
has "$out" "已重新套用本地身份" "打印恢复提示"
grep -q 'userName = "fixture-id"' "$IDTREE/modules/users.nix" && ok "树里身份已恢复" || bad "树里身份没恢复"
grep -qF "APPLY $IDTREE $ID_GOOD" "$ID_APPLY_LOG" 2>/dev/null && ok "恢复时 apply 被再次调用" || bad "恢复时 apply 调用缺失"

# TI4：无身份文件 → sync 不误拦（如实说明），但同步后仍未回填 → release 仍拒绝
git -C "$IDREPO" checkout -q -- nixos/modules/users.nix nixos/configuration.nix nixos/modules/home.nix nixos/modules/desktop/gnome.nix
out="$(DEPLOY_FLAKE="$IDTREE" DEPLOY_IDENTITY="$T/no-such-identity.json" "$GATE" sync --operator 甲 -- true 2>&1)"; rc=$?
check "TI4 无身份文件时 sync 不误拦（rc=0）" 0 "$rc"
has "$out" "未发现身份文件" "如实说明未套用"
grep -q 'userName = "user"' "$IDTREE/modules/users.nix" && ok "无身份文件时没有误改树" || bad "无身份文件却改了树"
out="$(DEPLOY_FLAKE="$IDTREE" "$GATE" release --closure "$A" --operator 甲 --accept-timer-catchup 2>&1)"; rc=$?
check "TI4b 同步后仍未回填 → release 仍被拒" 2 "$rc"
has "$out" "部署树未回填本地身份" "仍然拒绝并说明原因"

# TI5：身份文件在但套用失败 → sync 非零退出、审计留痕（不能假装成功）
out="$(DEPLOY_FLAKE="$IDTREE" DEPLOY_IDENTITY="$ID_BAD" "$GATE" sync --operator 甲 -- true 2>&1)"; rc=$?
check "TI5 身份套用失败 → sync 非零退出" 2 "$rc"
has "$out" "自动恢复本地身份失败" "说明失败原因"
aud "action=sync.*result=identity_apply_failed"

# TI6：预期回填文件列出并标注、不拦；非预期本地改动仍按原规则拦截
out="$(DEPLOY_FLAKE="$IDTREE" DEPLOY_IDENTITY="$ID_GOOD" "$GATE" sync --operator 甲 -- true 2>&1)"; rc=$?
check "TI6 恢复回填后 sync 正常（rc=0）" 0 "$rc"
printf 'local home-manager tweak\n' >> "$IDTREE/configuration.nix"
out="$(DEPLOY_FLAKE="$IDTREE" DEPLOY_IDENTITY="$T/no-such-identity.json" "$GATE" sync --operator 甲 -- true 2>&1)"; rc=$?
check "TI6b 预期回填改动不拦（rc=0）" 0 "$rc"
has "$out" "预期的身份回填" "列出并标注预期改动"
has "$out" "modules/users.nix" "列出回填文件名"
printf 'local flake tweak\n' >> "$IDTREE/flake.nix"
out="$(DEPLOY_FLAKE="$IDTREE" DEPLOY_IDENTITY="$T/no-such-identity.json" "$GATE" sync --operator 甲 -- true 2>&1)"; rc=$?
check "TI6c 非预期本地改动仍被拦" 2 "$rc"
has "$out" "未同步到主线的本地内容" "给出漂移清单"

echo "== TW 台式机窗口门禁（仅 desktop 目标；Human 规定：周日 00:00–08:00）=="
SAT_2100="$(date -d '2026-12-12 21:00' +%s)"
SUN_0100="$(date -d '2026-12-13 01:00' +%s)"
SUN_0759="$(date -d '2026-12-13 07:59' +%s)"
SUN_0800="$(date -d '2026-12-13 08:00' +%s)"
E="/nix/store/eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee-nixos-system-test-E"
eval_is "$E"
# release（登记）不受窗口限制：周六夜里照样能登记
out="$(DEPLOY_KIND=desktop DEPLOY_WINDOW_NOW="$SAT_2100" "$GATE" release --closure "$E" --operator 甲 --accept-timer-catchup 2>&1)"; rc=$?
check "TW1 release 不受窗口限制（周六登记成功）" 0 "$rc"
# 窗口外切换：拒绝，且发生在求值/拿锁之前
rm -f "$T/eval-called" "$T/nixos-rebuild-called" "$T/marker"
out="$(DEPLOY_KIND=desktop DEPLOY_WINDOW_NOW="$SAT_2100" "$GATE" switch --operator 甲 --accept-timer-catchup 2>&1)"; rc=$?
check "TW2 窗口外 switch 被拒" 2 "$rc"
has "$out" "窗口外无例外" "提示写明窗口外无例外"
has "$out" "周日 00:00–08:00" "提示写明允许窗口"
[ -e "$T/eval-called" ] && bad "TW2 拒绝前却去求值了" || ok "TW2 拒绝发生在求值之前（没有碰部署树）"
aud "action=switch.*result=refused_window"
# 窗口右边界 08:00 已经出窗口
out="$(DEPLOY_KIND=desktop DEPLOY_WINDOW_NOW="$SUN_0800" "$GATE" switch --operator 甲 --accept-timer-catchup 2>&1)"; rc=$?
check "TW3 周日 08:00 已出窗口（拒绝）" 2 "$rc"
has "$out" "窗口外无例外" "边界时刻按窗口外处理"
# 窗口内且全部可替代：演练走通
rm -f "$T/dryrun.out" "$T/dryrun.rc"; eval_is "$E"
out="$(DEPLOY_KIND=desktop DEPLOY_WINDOW_NOW="$SUN_0759" "$GATE" switch --operator 甲 --accept-timer-catchup --dry-run 2>&1)"; rc=$?
check "TW4 周日窗口内（07:59）且全部可替代：演练走通" 0 "$rc"
has "$out" "可替代性检查通过" "打印可替代性检查通过"
has "$out" "（演练）" "是演练"
[ -e "$T/nixos-rebuild-called" ] && bad "TW4 演练却执行了切换" || ok "TW4 演练没有执行切换"
# 笔记本目标不受窗口限制
out="$(DEPLOY_KIND=laptop DEPLOY_WINDOW_NOW="$SAT_2100" "$GATE" switch --operator 甲 --accept-timer-catchup --dry-run 2>&1)"; rc=$?
check "TW5 笔记本目标窗口外不受限" 0 "$rc"

echo "== TS 台式机可替代性检查（需要本地构建就拒绝并列出清单）=="
F2="/nix/store/ffffffffffffffffffffffffffffffff-nixos-system-test-F"
eval_is "$F2"
"$GATE" release --closure "$F2" --operator 甲 --accept-timer-catchup >/dev/null 2>&1
cat > "$T/dryrun.out" <<'EOF'
these 38 paths will be fetched (570.0 MiB download, 1.5 GiB unpacked):
  /nix/store/zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz-fetchable-a

error: some paths would require local builds; these paths don't know how to build these paths:
  /nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-qq-3.2.35
  /nix/store/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb-wechat-4.1.13
EOF
out="$(DEPLOY_KIND=desktop DEPLOY_WINDOW_NOW="$SUN_0100" "$GATE" switch --operator 甲 --accept-timer-catchup --dry-run 2>&1)"; rc=$?
check "TS1 路径级缺失：拒绝" 1 "$rc"
has "$out" "会落到本地编译" "说明会落到本地编译"
has "$out" "先在笔记本上补齐/重新发布这些产物" "提示补齐产物后窗口内切换"
has "$out" "qq-3.2.35" "清单含 qq 包名"
has "$out" "wechat-4.1.13" "清单含 wechat 包名"
[ -e "$T/dryrun-called" ] && ok "确实做了 dry-run 检查" || bad "没做 dry-run 检查"
grep -qF "$F2" "$T/dryrun-args" \
  && ok "可替代性检查的 dry-run 目标是求值出的闭包路径（先 eval 后按路径判据）" || bad "dry-run 目标不是求值出的闭包路径"
[ -e "$T/nixos-rebuild-called" ] && bad "TS1 拒绝了却执行了切换" || ok "TS1 没有执行切换"
aud "action=switch.*result=refused_local_build"
# dry-run 本身失败：不能当成「可替代」，保守拒绝
printf '1\n' > "$T/dryrun.rc"
out="$(DEPLOY_KIND=desktop DEPLOY_WINDOW_NOW="$SUN_0100" "$GATE" switch --operator 甲 --accept-timer-catchup --dry-run 2>&1)"; rc=$?
check "TS2 dry-run 失败：保守拒绝" 2 "$rc"
has "$out" "无法完成可替代性检查" "说明无法判断并拒绝"
rm -f "$T/dryrun.rc" "$T/dryrun.out"
# 全部可替代：演练走通
eval_is "$F2"
out="$(DEPLOY_KIND=desktop DEPLOY_WINDOW_NOW="$SUN_0100" "$GATE" switch --operator 甲 --accept-timer-catchup --dry-run 2>&1)"; rc=$?
check "TS3 全部可替代：演练走通" 0 "$rc"
has "$out" "不需要本地构建" "说明不需要本地编译"
# 台式机自定义命令无法确认目标闭包：拒绝
rm -f "$T/marker"
out="$(DEPLOY_KIND=desktop DEPLOY_WINDOW_NOW="$SUN_0100" "$GATE" switch --operator 甲 --accept-timer-catchup --closure "$F2" -- sh -c "touch $T/marker" 2>&1)"; rc=$?
check "TS4 台式机自定义命令被拒" 2 "$rc"
has "$out" "自定义命令" "说明自定义命令无法确认目标"
[ -e "$T/marker" ] && bad "TS4 命令被执行了" || ok "TS4 没有执行命令"
# 笔记本目标：即使 dry-run 说会构建也不受影响
printf 'these 1 derivations will be built:\n  /nix/store/cccccccccccccccccccccccccccccccc-foo-1.0.drv\n\n' > "$T/dryrun.out"
out="$(DEPLOY_KIND=laptop DEPLOY_WINDOW_NOW="$SAT_2100" "$GATE" switch --operator 甲 --accept-timer-catchup --closure "$F2" --dry-run 2>&1)"; rc=$?
check "TS5 笔记本目标不受可替代性检查约束" 0 "$rc"
has "$out" "（演练）" "笔记本目标照常演练"
rm -f "$T/dryrun.out"

echo "== TMc 切换命令硬设置：台式机带 --max-jobs 0（禁止本地构建），笔记本不带 =="
G3="/nix/store/99999999999999999999999999999999-nixos-system-test-G"
H3="/nix/store/88888888888888888888888888888888-nixos-system-test-H"
eval_is "$G3"; "$GATE" release --closure "$G3" --operator 甲 --accept-timer-catchup >/dev/null 2>&1
rm -f "$T/nixos-rebuild-args" "$T/dryrun.out" "$T/dryrun.rc"
out="$(DEPLOY_KIND=desktop DEPLOY_WINDOW_NOW="$SUN_0100" "$GATE" switch --operator 甲 --accept-timer-catchup 2>&1)"; rc=$?
check "TMc1 台式机窗口内、可替代时真正切换走通" 0 "$rc"
grep -q -- "--max-jobs 0" "$T/nixos-rebuild-args" 2>/dev/null \
  && ok "TMc1 台式机切换命令带 --max-jobs 0（硬禁止本地构建）" || bad "TMc1 台式机切换命令没带 --max-jobs 0"
grep -q "switch --flake" "$T/nixos-rebuild-args" 2>/dev/null \
  && ok "TMc1 仍是默认的 nixos-rebuild switch --flake" || bad "TMc1 切换命令不对"
eval_is "$H3"; "$GATE" release --closure "$H3" --operator 甲 --accept-timer-catchup >/dev/null 2>&1
rm -f "$T/nixos-rebuild-args"
out="$(DEPLOY_KIND=laptop DEPLOY_WINDOW_NOW="$SAT_2100" "$GATE" switch --operator 甲 --accept-timer-catchup 2>&1)"; rc=$?
check "TMc2 笔记本目标真正切换走通" 0 "$rc"
grep -q -- "--max-jobs" "$T/nixos-rebuild-args" 2>/dev/null \
  && bad "TMc2 笔记本切换命令被误加了 max-jobs 限制" || ok "TMc2 笔记本切换命令不带 --max-jobs（构建机允许本地构建）"

echo "== TI2 本地身份回填不依赖 python3（台式机没有 python3）=="
IDT2="$T/idtree2"
mkdir -p "$IDT2/modules/desktop"
printf '{\n  userName = "user";\n  adminKeys = [ ];\n  passwordHash = "$6$orig$orig";\n}\n' > "$IDT2/modules/users.nix"
printf '{\n  home-manager.users.user = { };\n}\n' > "$IDT2/configuration.nix"
printf '{\n  home.username = "user";\n  home.homeDirectory = "/home/user";\n}\n' > "$IDT2/modules/home.nix"
printf '{\n  user = "user";\n}\n' > "$IDT2/modules/desktop/gnome.nix"
printf '{ "userName": "fixture-user", "authorizedKeys": ["ssh-ed25519 AAAAC3Nza fixture@test"], "passwordHash": "$6$newhash$new" }\n' > "$T/id2.json"
mkdir -p "$T/toolbin"
for c in bash mktemp grep sed awk wc head rm mv cat; do
  p="$(command -v "$c")"
  [ -n "$p" ] && ln -sf "$p" "$T/toolbin/$c"
done
[ -z "$(env PATH="$T/toolbin" command -v python3 2>/dev/null)" ] && ok "TI2 测试 PATH 里确实没有 python3" || bad "TI2 测试 PATH 里还有 python3"
[ -f "$APPLY_IDENTITY" ] && ok "找到身份回填脚本（$APPLY_IDENTITY）" || bad "找不到身份回填脚本：仓库根解析为「$REPO_ROOT」——平铺落地时请设 DEPLOY_GATE_REPO_ROOT，或确认 gate.env 里的 DEPLOY_FLAKE 指向部署树"
if [ -f "$APPLY_IDENTITY" ]; then
  out="$(env PATH="$T/toolbin" bash "$APPLY_IDENTITY" "$IDT2" "$T/id2.json" 2>&1)"; rc=$?
  check "TI2 无 python3 的 PATH 下身份回填成功" 0 "$rc"
  has "$out" "authorizedKeys=1 条" "打印套用结果（不泄露公钥内容）"
  grep -q 'userName = "fixture-user"' "$IDT2/modules/users.nix" && ok "users.nix 用户名已套用" || bad "users.nix 用户名没套用"
  grep -qF 'ssh-ed25519 AAAAC3Nza fixture@test' "$IDT2/modules/users.nix" && ok "users.nix 公钥已写入" || bad "users.nix 公钥没写入"
  grep -qF 'passwordHash = "$6$newhash$new";' "$IDT2/modules/users.nix" && ok "users.nix 密码哈希已替换" || bad "users.nix 密码哈希没替换"
  grep -q 'home-manager.users.fixture-user' "$IDT2/configuration.nix" && ok "configuration.nix home-manager 已改" || bad "configuration.nix 没改"
  grep -q 'home.username = "fixture-user"' "$IDT2/modules/home.nix" && ok "home.nix 用户名已改" || bad "home.nix 用户名没改"
  grep -q 'user = "fixture-user"' "$IDT2/modules/desktop/gnome.nix" && ok "gnome.nix 自动登录已改" || bad "gnome.nix 没改"
  printf '{ "authorizedKeys": [] }\n' > "$T/id2-bad.json"
  out="$(env PATH="$T/toolbin" bash "$APPLY_IDENTITY" "$IDT2" "$T/id2-bad.json" 2>&1)"; rc=$?
  check "TI2 反例：身份文件缺 userName → 拒绝" 1 "$rc"
  has "$out" "没有 userName" "说明拒绝原因"
else
  bad "身份回填脚本找不到，本段其余断言未执行（见上一条的原因与办法）"
fi


echo
echo "通过 $pass 项，失败 $fail 项"
[ "$fail" -eq 0 ]
