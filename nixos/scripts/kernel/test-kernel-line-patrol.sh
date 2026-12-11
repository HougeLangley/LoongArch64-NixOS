#!/usr/bin/env bash
# 巡检里「内核线检查」的自测夹具（#96）：不联网、不连台式机、不写系统日志、不碰生产目录。
# 从 nixos/cache-node/check-updates.sh 里原样取出要测的部分来跑：
#   A. 整理 nvchecker 结果的那段 python：认得 2.x 的 {"version":2,"data":{…}} 外壳；个别条目没查到要列出来；
#      一条都没查到要算「取不到」（退出码 3），而且不覆盖上次的记录。
#   B. kernel-line-checks.sh（被巡检脚本加载的库）：kernel.org 有新版 / 取不到、台式机模块未加载 / ssh 连不上，
#      各发什么告警、写什么文件；一切正常时不发告警。用假的 ssh、假的 logger、模拟的 kernel.org 数据。
#   C. 整个巡检脚本端到端跑一遍（换成临时的源码、状态、输出目录；nvchecker、ssh、logger 都是替身）：
#      告警不会让巡检失败；nvchecker 一条都没查到时有告警；库里文件缺失时也有告警。
# 用法：bash test-kernel-line-patrol.sh        （退出码 0 = 全部通过）
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CU="$HERE/../../cache-node/check-updates.sh"
LIB="$HERE/kernel-line-checks.sh"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
pass=0; fail=0
ok()  { pass=$((pass+1)); echo "  ✓ $1"; }
bad() { fail=$((fail+1)); echo "  ✗ $1"; }
check() { if [ "$2" = "$3" ]; then ok "$1（退出码 $3）"; else bad "$1（期望退出码 $2，实际 $3）"; fi; }
has() { printf '%s' "$1" | grep -q -- "$2" && ok "$3" || bad "$3"; }
hasnot() { printf '%s' "$1" | grep -q -- "$2" && bad "$3" || ok "$3"; }
jget() {  # 读 JSON 里的一个字段，路径写成 "['a']['b']"：有 python3 用 python3，没有就用 jq（台式机有 jq、没有 python3）
  if command -v python3 >/dev/null 2>&1; then
    python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(eval("d"+sys.argv[2]))' "$1" "$2" 2>/dev/null
  else
    jq -r "$(printf '%s' "$2" | sed -E "s/\['([A-Za-z0-9_-]+)'\]/.\1/g")" "$1" 2>/dev/null | sed -E 's/^"(.*)"$/\1/'
  fi
}
mkrel() { printf '{"releases": [{"moniker": "stable", "version": "%s", "released": {"isodate": "2026-12-20"}}], "latest_stable": {"version": "%s"}}\n' "$1" "$1"; }

bash -n "$CU" || { echo "check-updates.sh 语法不过"; exit 1; }
# A、C 两段要用 python3（巡检脚本自己就靠 python3 整理结果，生产上跑在笔记本上）。台式机上没有 python3，
# 这两段在那儿明确跳过并写明原因，不算通过也不算失败；B 段不需要 python3，哪儿都能跑。
HAVE_PYTHON=0; command -v python3 >/dev/null 2>&1 && HAVE_PYTHON=1
bash -n "$LIB" || { echo "kernel-line-checks.sh 语法不过"; exit 1; }

if [ "$HAVE_PYTHON" = 1 ]; then
############ A. nvchecker 结果整理 ############
sed -n "/^python3 - \"\$STATE\" \"\$OUT\" \"\$SRC\/nvchecker.toml\" <<'PYEOF'/,/^PYEOF$/p" "$CU" | sed '1d;$d' > "$T/collect.py"
[ -s "$T/collect.py" ] || { echo "没能从 check-updates.sh 里抽出整理结果的那段 python"; exit 1; }
cat > "$T/nvchecker.toml" <<'TOML'
[a]                     # 普通条目（带行尾注释，真实配置里每一节都有）
source = "github"
github = "x/y"
use_latest_release = true
risk = "auto"

[kernel-stable]                            # 内核
source = "regex"
url = "https://www.kernel.org/releases.json"
regex = '"version":\s*"([0-9]+\.[0-9]+\.[0-9]+)"'
risk = "manual"
TOML
mkdir -p "$T/state" "$T/out"; : > "$T/state/nvchecker.log"
run_collect() { python3 "$T/collect.py" "$T/state" "$T/out" "$T/nvchecker.toml"; }

echo "== A1 外壳解包 + 个别条目没查到：a 从 1.0 变 1.1，kernel-stable 这次没结果"
printf '%s\n' '{"version": 2, "data": {"a": "1.0", "kernel-stable": "7.3.8"}}' > "$T/state/nvchecker-old.json"
printf '%s\n' '{"version": 2, "data": {"a": "1.1"}}' > "$T/state/nvchecker-new.json"
out="$(run_collect)"; rc=$?
check "整理成功" 0 "$rc"
has "$out" '"a": {"old": "1.0", "new": "1.1"' "认出了 a 的变化（之前因为外壳的问题永远认不出）"
has "$out" "FAILED: kernel-stable" "列出了没查到的条目"
[ "$(jget "$T/out/status.json" "['upstream']")" = partial ] && ok "status.json 标成 partial" || bad "status.json 没标 partial"
[ "$(jget "$T/out/status.json" "['failed']")" = "['kernel-stable']" ] && ok "status.json 的 failed 是 [kernel-stable]" || bad "failed 不对"
[ "$(jget "$T/out/status.json" "['versions']['a']")" = 1.1 ] && ok "versions 里是条目本身，不再是外壳" || bad "versions 还是外壳"
[ "$(jget "$T/out/status.json" "['risk']['kernel-stable']")" = manual ] && ok "带行尾注释的小节也认得（风险等级读出来了）" || bad "小节没认出来"
hasnot "$(cat "$T/state/nvchecker-old.json")" '"data"' "上次记录按解包后的内容保存"

echo "== A2 一条都没查到：算「取不到」，不覆盖上次记录"
cp "$T/state/nvchecker-old.json" "$T/old-before.json"
printf '%s\n' '{"version": 2, "data": {}}' > "$T/state/nvchecker-new.json"
printf '%s\n' 'kernel-stable: no-result error=HTTP 599: Resolving timed out after 20093 milliseconds' >> "$T/state/nvchecker.log"
out="$(run_collect)"; rc=$?
check "退出码 3（取不到）" 3 "$rc"
has "$out" "一条都没查到" "明说一条都没查到"
[ "$(jget "$T/out/status.json" "['upstream']")" = unknown ] && ok "status.json 标成 unknown" || bad "status.json 没标 unknown"
[ "$(jget "$T/out/status.json" "['last_known']['a']")" = 1.1 ] && ok "带着上次成功的结果" || bad "没带上次的结果"
cmp -s "$T/old-before.json" "$T/state/nvchecker-old.json" && ok "没有覆盖上次的记录" || bad "覆盖了上次的记录"
has "$(jget "$T/out/status.json" "['log_tail']")" "Resolving timed out" "日志尾巴里能看到原因"

echo "== A3 上次记录是旧的平铺格式（没有外壳）也能读"
printf '%s\n' '{"a": "1.1", "kernel-stable": "7.3.8"}' > "$T/state/nvchecker-old.json"
printf '%s\n' '{"version": 2, "data": {"a": "1.1", "kernel-stable": "7.3.8"}}' > "$T/state/nvchecker-new.json"
out="$(run_collect)"; rc=$?
check "整理成功" 0 "$rc"
has "$out" "no changes" "没变化就说没变化"
[ "$(jget "$T/out/status.json" "['upstream']")" = ok ] && ok "status.json 标成 ok" || bad "status.json 没标 ok"

else echo "== A. nvchecker 结果整理：跳过——本机没有 python3（这一段在生产里跑在笔记本的巡检里）"; fi

############ B. kernel-line-checks.sh（库） ############
mkdir -p "$T/src/cache-node" "$T/src/scripts/kernel" "$T/src/packages/linux-kernel-org" "$T/bin" "$T/outB"
cp "$HERE/check-kernel-update.sh" "$HERE/watch-desktop-state.sh" "$LIB" "$T/src/scripts/kernel/"
cp "$HERE/../../packages/linux-kernel-org/default.nix" "$T/src/packages/linux-kernel-org/"
cat > "$T/bin/ssh" <<'STUB'
#!/usr/bin/env bash
# 假的 ssh：吃掉喂进来的脚本，按 $TEST_SSH_RC 退出；$TEST_SSH_OUT 是台式机「回显」的那一行
cat > /dev/null
printf '%s\n' "${TEST_SSH_OUT:-kernel=7.3.8 gen=abcdefghi dsh_desktop=yes rollback_7.3.7_entries=1 state=running la_ow=已加载}"
exit "${TEST_SSH_RC:-0}"
STUB
cat > "$T/bin/logger" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "${@: -1}" >> "${TEST_LOGGER_FILE:?}"      # 只记消息本身（最后一个参数），不记选项
STUB
chmod +x "$T/bin/"*
export PATH="$T/bin:$PATH" TEST_LOGGER_FILE="$T/logger.log" KERNEL_CHECK_NO_JQ=1
export SRC="$T/src/cache-node" OUT="$T/outB" KERNEL_UPDATE_PROXY=""   # 不联网：数据一律来自下面的模拟文件
# shellcheck disable=SC1090
. "$LIB"
type kernel_line >/dev/null 2>&1 || { echo "库里没有 kernel_line"; exit 1; }
mkrel 7.3.8 > "$T/rel.json"; export KERNEL_RELEASES="$T/rel.json" TEST_SSH_RC=0 TEST_SSH_OUT=""
: > "$T/logger.log"

echo "== B1 一切正常：配方 7.3.8，kernel.org 最新 7.3.8；台式机模块已加载"
out="$(kernel_line 2>&1)"; rc=$?
check "函数正常返回" 0 "$rc"
has "$out" "新版本=没有新版" "汇总行写明没有新版"
has "$out" "台式机模块=正常（模块 已加载）" "汇总行写明模块已加载"
[ -s "$T/logger.log" ] && bad "一切正常却发了告警：$(cat "$T/logger.log")" || ok "没有发告警"
[ "$(jget "$T/outB/kernel-update.json" "['exit_code']")" = 0 ] && ok "kernel-update.json 记了退出码 0" || bad "kernel-update.json 不对"
[ "$(jget "$T/outB/kernel-update.json" "['result']['latest_stable']")" = 7.3.8 ] && ok "kernel-update.json 里有最新稳定版号" || bad "kernel-update.json 里没有版本号"
[ "$(jget "$T/outB/desktop-state.json" "['status']")" != "" ] && ok "desktop-state.json 已写出" || bad "desktop-state.json 没写"

echo "== B2 kernel.org 出了同系列补丁版 7.3.9：发 kernel-update 告警"
: > "$T/logger.log"; mkrel 7.3.9 > "$T/rel.json"
out="$(kernel_line 2>&1)"
has "$out" "新版本=有新版" "汇总行写明有新版"
has "$(cat "$T/logger.log")" "^\[kernel-update\] kernel.org 有比配方新的稳定版" "告警写明 kernel.org 有新版"
has "$(cat "$T/logger.log")" "内核升级操作清单" "告警里指向升级清单"
[ "$(jget "$T/outB/kernel-update.json" "['exit_code']")" = 10 ] && ok "kernel-update.json 记了退出码 10" || bad "kernel-update.json 不对"

echo "== B3 取不到 kernel.org 的数据：发「取不到」告警，不能说成没有新版"
: > "$T/logger.log"; export KERNEL_RELEASES="$T/根本不存在.json"
out="$(kernel_line 2>&1)"
has "$out" "新版本=取不到" "汇总行写明取不到"
has "$(cat "$T/logger.log")" "^\[kernel-update\] 取不到 kernel.org 的版本数据" "告警写明取不到"
hasnot "$(cat "$T/logger.log")" "有比配方新的稳定版" "没有误报成有新版"
hasnot "$out" "新版本=没有新版" "汇总行里没有被说成没有新版"
[ "$(jget "$T/outB/kernel-update.json" "['exit_code']")" = 20 ] && ok "kernel-update.json 记了退出码 20" || bad "kernel-update.json 不对"
export KERNEL_RELEASES="$T/rel.json"

echo "== B4 台式机上模块未加载（看守脚本以 31 返回）：发 desktop-module 告警"
: > "$T/logger.log"; mkrel 7.3.8 > "$T/rel.json"
export TEST_SSH_RC=31 TEST_SSH_OUT="!! 告警：微信、QQ 依赖的内核模块 la_ow_syscall 未加载； | kernel=7.3.8 gen=x dsh_desktop=yes rollback_7.3.7_entries=1 state=running la_ow=未加载"
out="$(kernel_line 2>&1)"
has "$out" "台式机模块=模块未加载" "汇总行写明模块未加载"
has "$(cat "$T/logger.log")" "^\[desktop-module\] 台式机 .*la_ow_syscall 未加载" "告警写明哪台机器、哪个模块没加载"
[ "$(jget "$T/outB/desktop-state.json" "['ssh_exit']")" = 31 ] && ok "desktop-state.json 记了 31" || bad "desktop-state.json 不对"

echo "== B5 连不上台式机（ssh 以 255 返回）：发「取不到台式机状态」告警"
: > "$T/logger.log"; export TEST_SSH_RC=255 TEST_SSH_OUT="ssh: connect to host 192.0.2.1 port 22: No route to host"
out="$(kernel_line 2>&1)"
has "$out" "台式机模块=取不到" "汇总行写明取不到"
has "$(cat "$T/logger.log")" "^\[desktop-unreachable\] 取不到台式机" "告警写明取不到台式机状态"
export TEST_SSH_RC=0 TEST_SSH_OUT=""

echo "== B6 源码副本还没有这两个脚本：发「脚本缺失」告警，不能静默跳过"
: > "$T/logger.log"
mv "$T/src/scripts/kernel/check-kernel-update.sh" "$T/ck.bak"; mv "$T/src/scripts/kernel/watch-desktop-state.sh" "$T/w.bak"
out="$(kernel_line 2>&1)"
has "$(cat "$T/logger.log")" "^\[kernel-update\] 找不到 .*check-kernel-update.sh：源码副本还没更新" "告警说明检查脚本缺失"
has "$(cat "$T/logger.log")" "^\[desktop-module\] 找不到 .*watch-desktop-state.sh：源码副本还没更新" "告警说明看守脚本缺失"
mv "$T/ck.bak" "$T/src/scripts/kernel/check-kernel-update.sh"; mv "$T/w.bak" "$T/src/scripts/kernel/watch-desktop-state.sh"

echo "== B7 演练时设了 UPDATE_CHECK_NO_LOGGER=1：告警只打到输出，不进系统日志"
: > "$T/logger.log"; mkrel 7.3.9 > "$T/rel.json"
out="$(UPDATE_CHECK_NO_LOGGER=1 kernel_line 2>&1)"
has "$out" "!! 告警 \[kernel-update\]" "输出里仍有告警行"
[ -s "$T/logger.log" ] && bad "演练却往系统日志写了东西" || ok "没有往系统日志写"

if [ "$HAVE_PYTHON" = 1 ]; then
############ C. 整个巡检脚本端到端（替身：nvchecker / ssh / logger） ############
cp "$CU" "$T/check-updates.sh"
cat > "$T/bin/nvchecker" <<'STUB'
#!/usr/bin/env bash
# 假的 nvchecker：从生效配置里读出 newver 的路径，把 $TEST_NV_DATA 写成 2.x 格式的记录文件；日志写到 $TEST_NV_LOG
newver="$(sed -n 's/^newver = "\(.*\)"$/\1/p' "$2")"   # 调用形式是 nvchecker -c <生效配置>
printf '{"version": 2, "data": %s}\n' "${TEST_NV_DATA:-{\}}" > "$newver"
printf '%s\n' "${TEST_NV_LOG:-}" > "$(dirname "$newver")/nvchecker.log"
exit 0
STUB
chmod +x "$T/bin/nvchecker"
cp "$T/nvchecker.toml" "$T/src/cache-node/nvchecker.toml"
unset KERNEL_RELEASES
run_patrol() {  # 在临时的源码/状态/输出目录里跑真正的巡检脚本
  # 默认值单独赋：写进 ${变量:-默认值} 里的话，默认值自带的右花括号会被 bash 当成展开的结尾（踩过）
  local nv_data="${TEST_NV_DATA:-}" nv_log="${TEST_NV_LOG:-}"
  [ -n "$nv_data" ] || nv_data='{"a": "1.1", "kernel-stable": "7.3.8"}'
  env PATH="$PATH" TEST_LOGGER_FILE="$T/logger.log" UPDATE_CHECK_SKIP_MOUNT=1 \
      UPDATE_CHECK_SRC="$T/src/cache-node" UPDATE_CHECK_STATE="$T/stateC" UPDATE_CHECK_OUT="$T/outC" \
      KERNEL_RELEASES="$T/rel.json" TEST_SSH_RC="${TEST_SSH_RC:-0}" TEST_SSH_OUT="${TEST_SSH_OUT:-}" \
      TEST_NV_DATA="$nv_data" TEST_NV_LOG="$nv_log" \
      bash "$T/check-updates.sh" 2>&1
}

echo "== C1 正常一夜：上游有结果、内核没新版、台式机模块已加载 → 退出码 0，没有告警"
rm -rf "$T/stateC" "$T/outC"; mkdir -p "$T/stateC" "$T/outC"; : > "$T/logger.log"; mkrel 7.3.8 > "$T/rel.json"
out="$(run_patrol)"; rc=$?
check "巡检成功结束" 0 "$rc"
[ -s "$T/logger.log" ] && bad "却发了告警：$(cat "$T/logger.log")" || ok "没有告警"
for f in status.json updates.json kernel-update.json desktop-state.json; do
  [ -s "$T/outC/$f" ] && ok "写了 $f" || bad "没有写 $f"
done
has "$out" "内核线检查：新版本=没有新版" "汇总行写明没有新版"

echo "== C2 有情况的一夜：kernel.org 出了 7.3.9、台式机模块未加载 → 两条告警，但巡检本身仍以 0 结束（只告警，不让后面的发布停下来）"
: > "$T/logger.log"; mkrel 7.3.9 > "$T/rel.json"
out="$(TEST_SSH_RC=31 TEST_SSH_OUT="!! 告警：la_ow_syscall 未加载 | kernel=7.3.8 state=running la_ow=未加载" run_patrol)"; rc=$?
check "巡检仍成功结束" 0 "$rc"
has "$(cat "$T/logger.log")" "^\[kernel-update\] kernel.org 有比配方新的稳定版" "发了内核新版本的告警"
has "$(cat "$T/logger.log")" "^\[desktop-module\] .*la_ow_syscall 未加载" "发了台式机模块的告警"
[ "$(jget "$T/outC/kernel-update.json" "['exit_code']")" = 10 ] && ok "kernel-update.json 记了 10" || bad "kernel-update.json 不对"

echo "== C3 nvchecker 一条都没查到（像 2026-12-11 02:30 那次）→ 发「取不到上游版本」告警，内核线检查照常做"
: > "$T/logger.log"; mkrel 7.3.8 > "$T/rel.json"
out="$(TEST_NV_DATA='{}' TEST_NV_LOG='kernel-stable: no-result error=HTTP 599: Resolving timed out after 20093 milliseconds' run_patrol)"; rc=$?
check "巡检仍成功结束" 0 "$rc"
has "$(cat "$T/logger.log")" "^\[upstream-versions\] 取不到上游版本" "发了取不到上游版本的告警"
has "$out" "NO-DATA" "输出里明说一条都没查到"
[ "$(jget "$T/outC/status.json" "['upstream']")" = unknown ] && ok "status.json 标成 unknown（不再是「成功但为空」）" || bad "status.json 没标 unknown"
has "$out" "内核线检查：新版本=没有新版" "内核线检查没有被跳过"

echo "== C4 个别条目没查到（kernel-stable 域名解析超时）→ 发告警并点名"
: > "$T/logger.log"
out="$(TEST_NV_DATA='{"a": "1.1"}' TEST_NV_LOG='kernel-stable: no-result' run_patrol)"; rc=$?
check "巡检成功结束" 0 "$rc"
has "$(cat "$T/logger.log")" "^\[upstream-versions\] 这些上游版本没查到（不是没有新版）：kernel-stable" "点名 kernel-stable 没查到"

echo "== C5 源码副本还没有 kernel-line-checks.sh → 发「找不到」告警，巡检其余部分照常"
: > "$T/logger.log"
mv "$T/src/scripts/kernel/kernel-line-checks.sh" "$T/lib.bak"
out="$(run_patrol)"; rc=$?
mv "$T/lib.bak" "$T/src/scripts/kernel/kernel-line-checks.sh"
check "巡检成功结束" 0 "$rc"
has "$(cat "$T/logger.log")" "^\[kernel-line\] 找不到 .*kernel-line-checks.sh" "明说内核线检查没人看"
else echo "== C. 整个巡检脚本端到端：跳过——本机没有 python3（巡检在生产里跑在笔记本上）"; fi

echo
echo "通过 $pass 项，失败 $fail 项"
[ "$fail" -eq 0 ]
