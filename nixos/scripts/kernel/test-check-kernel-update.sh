#!/usr/bin/env bash
# check-kernel-update.sh 的自测夹具：用模拟数据把「有新版 / 没有新版 / 取不到」三种情形都走一遍，
# 并且确认它只检查、不改动任何东西。不联网（最后一项可选的真实查询除外），不碰系统。
# 用法：bash test-check-kernel-update.sh          （退出码 0 = 全部通过）
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CHK="$HERE/check-kernel-update.sh"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
pass=0; fail=0
ok()  { pass=$((pass+1)); echo "  ✓ $1"; }
bad() { fail=$((fail+1)); echo "  ✗ $1"; }
check() { if [ "$2" = "$3" ]; then ok "$1（退出码 $3）"; else bad "$1（期望退出码 $2，实际 $3）"; fi; }
has() { printf '%s' "$1" | grep -q -- "$2" && ok "$3" || bad "$3"; }
hasnot() { printf '%s' "$1" | grep -q -- "$2" && bad "$3" || ok "$3"; }

mkrel() {  # mkrel <文件> <最新稳定版> <stable 发布日期> [本系列补丁版]
  local f="$1" v="$2" d="$3" same="${4:-}"
  {
    printf '{"releases": [{"moniker": "mainline", "version": "%s-rc1", "iseol": false, "released": {"timestamp": 1, "isodate": "2026-12-20"}},\n' "$(( ${v%%.*} + 1 ))"
    printf ' {"moniker": "stable", "version": "%s", "iseol": false, "released": {"timestamp": 2, "isodate": "%s"}},\n' "$v" "$d"
    [ -n "$same" ] && printf ' {"moniker": "longterm", "version": "%s", "iseol": false, "released": {"timestamp": 3, "isodate": "2026-12-21"}},\n' "$same"
    printf ' {"moniker": "longterm", "version": "6.12.121", "iseol": false, "released": {"timestamp": 4, "isodate": "2026-12-19"}}],\n'
    printf ' "latest_stable": {"version": "%s"}}\n' "$v"
  } > "$f"
}
mkrecipe() { printf '{\n  pname = "linux";\n  version = "%s";\n  src = { url = "mirror://kernel/linux/kernel/v7.x/linux-${version}.tar.xz"; sha256 = "sha256-AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="; };\n}\n' "$1" > "$1.tmp"; mv "$1.tmp" "$2"; }

R="$T/recipe.nix"; REAL="$(cd "$HERE/../../packages/linux-kernel-org" && pwd)/default.nix"
run_both() {  # run_both <标签> <期望退出码> <数据文件或网址> <配方> ：两条解析路径（有 jq / 强制不用 jq）各跑一遍，返回最后一次的人读输出与 JSON
  local label="$1" want="$2" rel="$3" rec="$4" out rc jout jrc
  for mode in "${KERNEL_CHECK_NO_JQ:+onlysed}" auto; do
    [ "$mode" = onlysed ] && continue
    if [ "$mode" = auto ]; then
      out="$(KERNEL_CHECK_NO_JQ=1 "$CHK" --releases "$rel" --recipe "$rec" 2>&1)"; rc=$?
      jout="$(LC_ALL=C KERNEL_CHECK_NO_JQ=1 "$CHK" --releases "$rel" --recipe "$rec" --json 2>&1)"; jrc=$?
      [ "$rc" = "$want" ] && [ "$jrc" = "$want" ] && ok "$label：不用 jq 的解析路径，人读与 JSON 两种输出都是退出码 $want" || bad "$label：不用 jq 的路径退出码不对（人读 $rc，JSON $jrc，期望 $want）"
      RUN_OUT="$out"; RUN_JSON="$jout"
    else
      out="$("$CHK" --releases "$rel" --recipe "$rec" 2>&1)"; rc=$?
      jout="$("$CHK" --releases "$rel" --recipe "$rec" --json 2>&1)"; jrc=$?
      [ "$rc" = "$want" ] && [ "$jrc" = "$want" ] && ok "$label：有 jq 的解析路径，退出码 $want" || bad "$label：有 jq 的路径退出码不对（人读 $rc，JSON $jrc，期望 $want）"
      command -v jq >/dev/null 2>&1 || ok "（本机没有 jq，有 jq 的路径留给有 jq 的机器跑）"
      RUN_OUT_AUTO="$out"; RUN_JSON_AUTO="$jout"
    fi
  done
}
command -v jq >/dev/null 2>&1 || HAVE_JQ=0 || HAVE_JQ=1

echo "== T1 没有新版：配方 7.3.8，kernel.org 最新稳定版也是 7.3.8"
mkrel "$T/same.json" 7.3.8 2026-12-06; mkrecipe 7.3.8 "$R"
run_both "T1" 0 "$T/same.json" "$R"
has "$RUN_OUT" "已是最新" "结论写的是「已是最新」"
has "$RUN_OUT" "2026-12-06 发布" "带上了发布日期"
has "$RUN_JSON" '"status":"ok"' "JSON 状态 ok"
has "$RUN_OUT" "第 3 行" "指出了配方里版本号在第几行"

echo "== T2 有新版（同系列补丁版）：配方 7.3.8，最新稳定版 7.3.9"
mkrel "$T/patch.json" 7.3.9 2026-12-13
run_both "T2" 10 "$T/patch.json" "$R"
has "$RUN_OUT" "有新版可用" "醒目写出「有新版可用」"
has "$RUN_OUT" "7.3.9" "写出了新版本号"
has "$RUN_OUT" "内核升级操作清单" "指向升级清单"
has "$RUN_JSON" '"status":"new-patch"' "JSON 状态 new-patch"

echo "== T2b 补丁版位数的比较：配方 7.3.9，最新 7.3.10（不能按字符串比）"
mkrel "$T/p10.json" 7.3.10 2026-12-20; mkrecipe 7.3.9 "$T/r9.nix"
run_both "T2b" 10 "$T/p10.json" "$T/r9.nix"
has "$RUN_OUT" "有新版可用" "7.3.10 被认成比 7.3.9 新"

echo "== T3 有新版（新系列）：配方 7.3.8，最新稳定版 7.4.1，本系列还有补丁版 7.3.9"
mkrel "$T/series.json" 7.4.1 2026-12-28 7.3.9
run_both "T3" 11 "$T/series.json" "$R"
has "$RUN_OUT" "新的系列 7.4.1" "说明上游进入了新系列"
has "$RUN_OUT" "本系列也出了补丁版 7.3.9" "同时指出本系列的补丁版"
has "$RUN_JSON" '"status":"new-series"' "JSON 状态 new-series"

echo "== T4 取不到（一）：数据文件不存在"
run_both "T4" 20 "$T/根本不存在.json" "$R"
has "$RUN_OUT" "取不到" "明确写出「取不到」"
hasnot "$RUN_OUT" "结论：" "不下「结论」（不说没有新版，也不说已是最新）"
has "$RUN_OUT" "文件不存在" "本地路径不存在时直说文件不存在（不当成网址去联网）"
has "$RUN_JSON" '"status":"unknown"' "JSON 状态 unknown"

echo "== T5 取不到（二）：网址连不上（本机一个不肯连接的端口），重试 2 次"
t0=$(date +%s)
run_both "T5" 20 "http://127.0.0.1:9/nope.json" "$R"
t1=$(date +%s)
has "$RUN_OUT" "试了 [1-9][0-9]* 次" "写出了试了几次（必须真的试过）"
has "$RUN_OUT" "取不到 kernel.org 的版本数据（试了 [0-9]* 次）：curl" "带着最后一次的错误原因（之前这里会是空的）"
has "$RUN_OUT" "这不是「没有新版」" "直接告诉人这不是没有新版"
[ $((t1-t0)) -lt 60 ] && ok "没有长时间卡住（$((t1-t0)) 秒，含两种输出各一遍）" || bad "卡了 $((t1-t0)) 秒"

echo "== T6 取不到（三）：取回来但看不懂（不是 JSON）"
printf 'upstream maintenance\n' > "$T/bad.txt"
run_both "T6" 20 "$T/bad.txt" "$R"
has "$RUN_OUT" "认不出" "说明认不出数据"

echo "== T7 取不到（四）：空文件"
: > "$T/empty.json"
run_both "T7" 20 "$T/empty.json" "$R"
has "$RUN_OUT" "空内容" "说明取回的是空内容"

echo "== T8 配方比上游还新（钉了预发布或上游回退）：7.3.9 对 7.3.8"
mkrecipe 7.3.9 "$T/r9b.nix"
run_both "T8" 0 "$T/same.json" "$T/r9b.nix"
has "$RUN_OUT" "不低于" "说明配方不低于最新稳定版，不用动"

echo "== T9 配方里没有版本号：以用法错误结束"
printf '{ pname = "linux"; }\n' > "$T/noversion.nix"
"$CHK" --releases "$T/same.json" --recipe "$T/noversion.nix" >/dev/null 2>&1; check "配方缺版本号" 2 "$?"
"$CHK" --releases "$T/same.json" --recipe "$T/没有这个配方.nix" >/dev/null 2>&1; check "配方文件不存在" 2 "$?"
"$CHK" --瞎参数 >/dev/null 2>&1; check "不认识的参数" 2 "$?"

echo "== T10 只检查、不改动：配方文件的哈希前后一致，当前目录与配方目录没有多出文件"
before_recipe="$(sha256sum "$REAL" | cut -c1-64)"
before_cwd="$(ls -A "$T" | sort | tr '\n' ' ')"; before_dir="$(ls -A "$(dirname "$REAL")" | sort | tr '\n' ' ')"
cd "$T"; "$CHK" --releases "$T/patch.json" --recipe "$R" >/dev/null 2>&1; "$CHK" --releases "$T/没有.json" --recipe "$R" >/dev/null 2>&1; cd "$HERE"
[ "$(sha256sum "$REAL" | cut -c1-64)" = "$before_recipe" ] && ok "仓库里的真实配方没被改动" || bad "仓库里的真实配方被改了"
[ "$(ls -A "$T" | sort | tr '\n' ' ')" = "$before_cwd" ] && ok "运行目录没有多出文件（没有下载任何东西）" || bad "运行目录多出了文件"
[ "$(ls -A "$(dirname "$REAL")" | sort | tr '\n' ' ')" = "$before_dir" ] && ok "配方所在目录没有多出文件" || bad "配方所在目录多出了文件"

echo "== T11 中文不会被弄坏（在 C 语言环境下输出 JSON）"
out="$(LC_ALL=C KERNEL_CHECK_NO_JQ=1 "$CHK" --releases "$T/patch.json" --recipe "$R" --json)"
has "$out" "补丁版" "C 语言环境下 JSON 里中文结论完好"
if command -v python3 >/dev/null 2>&1; then
  python3 - "$out" <<'PY' && ok "JSON 能被标准库解析" || bad "JSON 不合法"
import json, sys
d = json.loads(sys.argv[1]); assert d["status"] == "new-patch" and d["latest_stable"] == "7.3.9"
PY
elif command -v jq >/dev/null 2>&1; then
  j="$(printf '%s' "$out" | jq -r 'if (.status == "new-patch" and .latest_stable == "7.3.9") then .status else "bad" end' 2>&1)"
  [ "$j" = new-patch ] && ok "JSON 能被 jq 解析（本机没有 python3）" || bad "JSON 不合法：$j"
else
  ok "（本机既没有 python3 也没有 jq，跳过解析验证）"
fi

if [ "${K96_REAL_NETWORK:-0}" = 1 ]; then
  echo "== T12 真实查询 kernel.org（可选）"
  "$CHK"; rc=$?
  case "$rc" in 0|10|11) ok "真实查询成功，退出码 $rc";; 20) ok "真实查询取不到（退出码 20）——属于 T4–T7 已覆盖的情形，当时网络不通";; *) bad "真实查询退出码异常：$rc";; esac
fi

echo
echo "通过 $pass 项，失败 $fail 项"
[ "$fail" -eq 0 ]
