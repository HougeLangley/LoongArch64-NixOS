#!/usr/bin/env bash
# watch-desktop-state.sh 的自测夹具：用替身目录模拟「模块已加载 / 未加载」「系统状态正常 / 不正常」，
# 验证「只看一次」模式的输出与退出码，以及循环模式「只在变化时写一行」。不碰系统、不写系统日志、不碰真日志。
# 用法：bash test-watch-desktop-state.sh        （退出码 0 = 全部通过）
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
W="$HERE/watch-desktop-state.sh"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
export WATCH_NO_LOGGER=1 WATCH_SYSTEM_STATE=running WATCH_DSH_BIN="$T/假桌面命令"; : > "$WATCH_DSH_BIN"
mkdir -p "$T/mod-loaded/la_ow_syscall" "$T/mod-missing"
pass=0; fail=0
ok()  { pass=$((pass+1)); echo "  ✓ $1"; }
bad() { fail=$((fail+1)); echo "  ✗ $1"; }
check() { if [ "$2" = "$3" ]; then ok "$1（退出码 $3）"; else bad "$1（期望退出码 $2，实际 $3）"; fi; }
has() { printf '%s' "$1" | grep -q -- "$2" && ok "$3" || bad "$3"; }
hasnot() { printf '%s' "$1" | grep -q -- "$2" && bad "$3" || ok "$3"; }
BASE='^kernel=[^ ]+ gen=[^ ]* dsh_desktop=(yes|NO) rollback_7.3.7_entries=[0-9]+ state=[^ ]+'

echo "== T1 一切正常：模块已加载、系统 running"
out="$(WATCH_MODULE_DIR="$T/mod-loaded" "$W" --once 2>/dev/null)"; rc=$?
check "退出码 0" 0 "$rc"
has "$out" " la_ow=已加载$" "记录了 la_ow=已加载"
printf '%s\n' "$out" | grep -Eq "$BASE la_ow=" && ok "原有五项（内核版本、代次、桌面包、回滚项、系统状态）名字和顺序不变，新项排在最后" || bad "原有记录项被改动或顺序变了：$out"
hasnot "$out" "告警" "没有告警标记"

echo "== T2 模块未加载：醒目标出并以 31 退出"
out="$(WATCH_MODULE_DIR="$T/mod-missing" "$W" --once 2>/dev/null)"; rc=$?
check "退出码 31" 31 "$rc"
has "$out" "^!! 告警：.*la_ow_syscall 未加载" "行首是「!! 告警」并指明模块未加载"
has "$out" " la_ow=未加载$" "记录了 la_ow=未加载"
printf '%s\n' "$out" | grep -q -- " | kernel=" && ok "告警之后仍带着完整的原有一行" || bad "丢了原有的状态行"

echo "== T3 系统状态不是 running：以 32 退出"
out="$(WATCH_MODULE_DIR="$T/mod-loaded" WATCH_SYSTEM_STATE=degraded "$W" --once 2>/dev/null)"; rc=$?
check "退出码 32" 32 "$rc"
has "$out" "系统状态是 degraded" "告警里写明了实际状态"

echo "== T4 模块未加载且系统不正常：以 31 退出，两条告警都列出"
out="$(WATCH_MODULE_DIR="$T/mod-missing" WATCH_SYSTEM_STATE=failed "$W" --once 2>/dev/null)"; rc=$?
check "退出码 31（模块优先）" 31 "$rc"
has "$out" "la_ow_syscall 未加载" "列出模块告警"
has "$out" "系统状态是 failed" "列出系统状态告警"

echo "== T5 循环模式：状态不变时只写一行，带时间前缀，格式与原有一致"
LOG="$T/watch.log"
K83_WATCH_LOG="$LOG" K83_WATCH_INTERVAL=0.2 WATCH_MODULE_DIR="$T/mod-loaded" "$W" & bg=$!
sleep 1.2; kill "$bg" 2>/dev/null; wait "$bg" 2>/dev/null
n=$(grep -c . "$LOG" 2>/dev/null || echo 0)
[ "$n" = 1 ] && ok "1 秒多的循环只写了 1 行（只在变化时写）" || bad "写了 $n 行（应只有 1 行）"
grep -Eq "^[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2} ${BASE#^} la_ow=已加载$" "$LOG" && ok "这一行是：时间 + 原有五项 + la_ow" || bad "日志行格式不对：$(cat "$LOG")"

echo "== T6 循环模式：模块状态变了才写第二行，而且是告警行"
: > "$LOG"; mkdir -p "$T/mod-flap/la_ow_syscall"
K83_WATCH_LOG="$LOG" K83_WATCH_INTERVAL=0.2 WATCH_MODULE_DIR="$T/mod-flap" "$W" & bg=$!
sleep 0.6; rmdir "$T/mod-flap/la_ow_syscall"; sleep 0.8; kill "$bg" 2>/dev/null; wait "$bg" 2>/dev/null
n=$(grep -c . "$LOG" 2>/dev/null || echo 0)
[ "$n" = 2 ] && ok "变化后写了第 2 行（共 $n 行）" || bad "应有 2 行，实际 $n 行：$(cat "$LOG")"
tail -n 1 "$LOG" | grep -q "!! 告警：.*la_ow_syscall 未加载" && ok "第 2 行是告警行" || bad "第 2 行不是告警行"
hasnot "$(cat "$LOG")" "/root/k83-evidence" "没有写到真实的日志路径"

echo "== T8 桌面包命令不在系统里：标出告警，但退出码仍是 0（这张卡只把模块和系统状态算作要通知的告警）"
out="$(WATCH_MODULE_DIR="$T/mod-loaded" WATCH_DSH_BIN="$T/没有这个命令" "$W" --once 2>/dev/null)"; rc=$?
check "退出码 0" 0 "$rc"
has "$out" "原生 DSH 桌面命令不在系统里" "有标记"
has "$out" "dsh_desktop=NO" "记录了 dsh_desktop=NO"

echo "== T7 用法检查"
"$W" --瞎参数 >/dev/null 2>&1; check "不认识的参数" 2 "$?"
"$W" --help >/dev/null 2>&1; check "--help" 0 "$?"

echo
echo "通过 $pass 项，失败 $fail 项"
[ "$fail" -eq 0 ]
