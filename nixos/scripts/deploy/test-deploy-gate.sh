#!/usr/bin/env bash
# deploy-gate.sh 的自测夹具：在临时目录里把每种情况走一遍，不碰真的 /root/deploy、不碰系统。
#
# 夹具在 PATH 最前面放了两个替身：nix（按 $FAKE_OUT 的内容回答「求值结果」，$FAKE_RC 非零时假装求值失败）
# 和 nixos-rebuild（只碰一个标记文件）。所以就算在有真的 nixos-rebuild 的机器上跑，也绝不会切换系统。
# 用法：bash test-deploy-gate.sh        （退出码 0 = 全部通过）
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GATE="$HERE/deploy-gate.sh"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
export DEPLOY_DIR="$T/deploy" DEPLOY_OPERATOR=""
mkdir -p "$T/bin"
printf '#!/usr/bin/env bash\ntouch %s/eval-called\n[ -s "%s/eval.rc" ] && exit "$(cat %s/eval.rc)"\ncat %s/eval.out\n' "$T" "$T" "$T" "$T" > "$T/bin/nix"
printf '#!/usr/bin/env bash\ntouch %s/nixos-rebuild-called\nexit 0\n' "$T" > "$T/bin/nixos-rebuild"
chmod +x "$T/bin/"*
export PATH="$T/bin:$PATH"
# 部署树：一个真正的临时 git 仓库（带裸 origin），供部署树本地状态检查用
mkdir -p "$T/tree/nixos"
printf '{ }\n' > "$T/tree/nixos/flake.nix"
printf '# 部署树本地的身份配置（按约定不入库）\n' > "$T/tree/nixos/configuration.nix"
git -C "$T/tree" init -q -b main
git -C "$T/tree" config user.email fixture@example.invalid
git -C "$T/tree" config user.name fixture
git -C "$T/tree" add -A
git -C "$T/tree" commit -qm base
git init -q --bare "$T/origin.git"
git -C "$T/tree" remote add origin "$T/origin.git"
git -C "$T/tree" push -q origin main
export DEPLOY_FLAKE="$T/tree/nixos"
eval_is() { printf '%s\n' "$1" > "$T/eval.out"; : > "$T/eval.rc"; rm -f "$T/eval-called"; }
A=/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-nixos-system-test-A
B=/nix/store/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb-nixos-system-test-B
C=/nix/store/cccccccccccccccccccccccccccccccccccc-nixos-system-test-C
D=/nix/store/dddddddddddddddddddddddddddddddddddddd-nixos-system-test-D
eval_is "$A"
pass=0; fail=0
ok()   { pass=$((pass+1)); echo "  ✓ $1"; }
bad()  { fail=$((fail+1)); echo "  ✗ $1"; }
check() { if [ "$2" = "$3" ]; then ok "$1（退出码 $3）"; else bad "$1（期望退出码 $2，实际 $3）"; fi; }
has()  { echo "$1" | grep -q -- "$2" && ok "$3" || bad "$3"; }
aud() { grep -q -- "$1" "$DEPLOY_DIR/deploy.log" 2>/dev/null && ok "审计里有：$1" || bad "审计里缺：$1"; }
state_of() { awk -F'\t' -v c="$1" '$2==c{st=$4} END{print st}' "$DEPLOY_DIR/smoke-ok.txt" 2>/dev/null; }

echo "== T1 没有放行记录时发起切换：被拒绝，命令不执行"
rm -f "$T/marker" "$T/nixos-rebuild-called"
out="$("$GATE" switch --operator 甲 --closure "$A" -- sh -c "touch $T/marker; echo 不该出现" 2>&1)"; rc=$?
check "拒绝切换" 4 "$rc"
has "$out" "拒绝切换" "有拒绝输出"
has "$out" "smoke-ok.txt（0 条可用）" "正确显示可用记录条数"
[ -e "$T/marker" ] && bad "命令被执行了" || ok "被包装的命令没有执行"
aud "action=switch.*result=refused_no_release"

echo "== T2 登记放行：演练不写记录，正式写"
out="$("$GATE" release --closure "$A" --operator 甲 --note 演练 --dry-run 2>&1)"; rc=$?
check "演练登记" 0 "$rc"; [ -e "$DEPLOY_DIR/smoke-ok.txt" ] && bad "演练却写了记录" || ok "演练没有写记录"
printf '试启动日志（%s）：进程 deepseek-harness-desktop 正常运行 40 秒\n' "$A" > "$T/trial-a.log"
"$GATE" release --closure "$A" --operator 甲 --note "试启动通过" --evidence "$T/trial-a.log" >/dev/null 2>&1; check "正式登记" 0 "$?"
out="$("$GATE" status 2>/dev/null)"; echo "$out" | grep -q "ACTIVE" && ok "状态里能看到可用记录" || bad "状态里看不到记录"
"$GATE" release --closure "/etc/hostname" --operator 甲 >/dev/null 2>&1; check "不是系统闭包路径会被拒" 2 "$?"
echo "== T2.5 试启动证据核验（2026-12-11 加）"
out="$("$GATE" release --closure "$B" --operator 甲 --evidence "$T/no-such-trial.log" --note x 2>&1)"; rc=$?
check "证据文件不存在被拒" 2 "$rc"; has "$out" "试启动证据文件不存在——$T/no-such-trial.log" "拒绝原因写明缺失的文件"
: > "$T/empty-trial.log"
out="$("$GATE" release --closure "$B" --operator 甲 --evidence "$T/empty-trial.log" --note x 2>&1)"; rc=$?
check "证据文件为空被拒" 2 "$rc"; has "$out" "试启动证据文件为空" "拒绝原因写明空文件"
printf '试启动日志（不含闭包路径）：应用运行正常\n' > "$T/trial-nohash.log"
"$GATE" release --closure "$B" --operator 甲 --note 试启动通过 --evidence "$T/trial-nohash.log" >/dev/null 2>&1; check "存在且非空的证据照常放行" 0 "$?"
grep -q "证据中未发现目标闭包路径" "$DEPLOY_DIR/smoke-ok.txt" && ok "无哈希证据如实标注「未发现目标闭包路径」" || bad "记录缺「未发现目标闭包路径」标注"
grep -q "证据中含目标闭包路径" "$DEPLOY_DIR/smoke-ok.txt" && ok "含哈希证据标注「含目标闭包路径」" || bad "记录缺「含目标闭包路径」标注"

echo "== T3 有放行记录：演练模式走通，不执行、不作废"
rm -f "$T/marker" "$T/nixos-rebuild-called"
out="$("$GATE" switch --operator 甲 --closure "$A" --dry-run -- sh -c "touch $T/marker" 2>&1)"; rc=$?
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
out="$("$GATE" switch --operator 甲 --closure "$A" -- sh -c "touch $T/marker" 2>&1)"; rc=$?
check "切换成功" 0 "$rc"; has "$out" "无法知道这条命令会切到哪里" "带自定义命令时有醒目提示"
[ -e "$T/marker" ] && ok "命令被执行" || bad "命令没有执行"
[ "$(state_of "$A")" = CONSUMED ] && ok "放行记录已作废（CONSUMED）" || bad "放行记录没有作废（$(state_of "$A")）"
"$GATE" switch --operator 甲 --closure "$A" -- true >/dev/null 2>&1; check "同一闭包再切被拒（记录已作废）" 4 "$?"
out="$("$GATE" switch --operator 甲 -- sh -c "touch $T/marker" 2>&1)"; rc=$?
check "自定义命令但不给 --closure：拒绝" 2 "$rc"; has "$out" "必须用 --closure" "说明了要指明核对哪个闭包"

echo "== T5b 不带 -- 命令：选用原有切换命令（演练，不执行）"
"$GATE" release --closure "$D" --operator 甲 >/dev/null 2>&1
eval_is "$D"; rm -f "$T/nixos-rebuild-called"
out="$("$GATE" switch --operator 甲 --closure "$D" --dry-run 2>&1)"; rc=$?
check "--closure 与求值结果一致：演练走通" 0 "$rc"
has "$out" "nixos-rebuild switch --flake" "默认命令就是原有的切换命令"
[ -e "$T/nixos-rebuild-called" ] && bad "演练却执行了命令" || ok "演练没有执行命令"
[ "$(state_of "$D")" = ACTIVE ] && ok "演练后放行记录仍可用" || bad "演练后记录被作废了"
out="$("$GATE" switch --operator 甲 --dry-run 2>&1)"; check "不带 --closure：直接用求值结果核对，演练走通" 0 "$rc"
eval_is "$A"

echo "== T6 对抗用例：登记了 A，部署树求值出来的是没放行的 B，带 --closure A 切换 → 必须拒绝、什么都不执行"
eval_is "$B"; rm -f "$T/marker" "$T/nixos-rebuild-called"
out="$("$GATE" switch --operator 甲 --closure "$A" 2>&1)"; rc=$?
check "拒绝切换" 2 "$rc"
has "$out" "不一致" "说明了 --closure 与求值结果不一致"
has "$out" "实际会切到的）：$B" "指出了实际会切到的闭包"
[ -e "$T/nixos-rebuild-called" ] || [ -e "$T/marker" ] && bad "却执行了切换命令" || ok "没有执行任何命令"
aud "action=switch.*result=refused_crosscheck.*evaluated=$B"
eval_is "$A"
"$GATE" release --closure "$C" --operator 甲 >/dev/null 2>&1
rm -f "$T/marker"
out="$("$GATE" switch --operator 甲 --closure "$C" -- sh -c "touch $T/marker" 2>&1)"; rc=$?
check "带自定义命令又带 --closure：不交叉核对（命令可能针对别的部署树），照常执行" 0 "$rc"
has "$out" "无法知道这条命令会切到哪里" "带自定义命令时有醒目提示"
[ -e "$T/marker" ] && ok "自定义命令被执行（这是操作人自己的责任，脚本已提示）" || bad "自定义命令没有执行"
eval_is "$A"
"$GATE" revoke --closure "$C" --operator 甲 >/dev/null 2>&1

echo "== T7 命令成功但当前系统不是放行的闭包：标成 MISMATCH，status 醒目显示"
"$GATE" release --closure "$B" --operator 甲 >/dev/null 2>&1
ln -sfn "$A" "$T/cur"
out="$("$GATE" switch --operator 甲 --closure "$B" -- sh -c "exit 0" 2>&1)"; rc=$?
check "命令本身成功" 0 "$rc"
has "$out" "不是放行的闭包" "有告警"
has "$out" "没试启动过的系统" "说明现在跑的是没试启动过的系统"
[ "$(state_of "$B")" = MISMATCH ] && ok "放行记录标成 MISMATCH" || bad "放行记录状态不对（$(state_of "$B")）"
out="$("$GATE" status 2>/dev/null)"; has "$out" "!! MISMATCH" "status 里醒目显示"
aud "result=closure_mismatch"
"$GATE" switch --operator 甲 --closure "$B" -- true >/dev/null 2>&1; check "MISMATCH 的记录不能再用（切换被拒）" 4 "$?"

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
"$GATE" release --closure "$C" --operator 甲 >/dev/null 2>&1
"$GATE" revoke --closure "$C" --operator 甲 --note "登记错了" >/dev/null 2>&1; check "撤销" 0 "$?"
"$GATE" switch --operator 甲 --closure "$C" -- true >/dev/null 2>&1; check "撤销后切换被拒" 4 "$?"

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
"$GATE" sync --operator 甲 -- echo clean-sync >/dev/null 2>&1; check "部署树干净时同步照常" 0 "$?"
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

echo
echo "通过 $pass 项，失败 $fail 项"
[ "$fail" -eq 0 ]
