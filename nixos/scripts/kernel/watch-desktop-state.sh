#!/usr/bin/env bash
# #82/#83/#96：台式机状态看守（青岚 agent-17，2026-12-10 建；2026-12-11 按卡 #96 加了模块检查和「只看一次」模式）。
# 只记录、不改动。看的五件事：内核版本、系统代次、应用菜单里有没有原生 DSH 桌面、开机菜单里有没有 7.3.7 回滚项、
# 系统状态，以及微信、QQ 依赖的内核模块 la_ow_syscall 有没有加载成功。
#
# 为什么盯这个模块：它给旧世界的程序补系统调用。实时内核把一个内核函数内联掉之后，模块的加载方式改成了
# 「由服务从 /proc/kallsyms 取地址再插入」（docs/19 §19.3），这是内核升级后最可能悄悄失效的一环——
# 模块没加载时微信、QQ 会起不来，而系统本身显示一切正常。
#
# 用法：
#   watch-desktop-state.sh           每 5 分钟看一次，只在状态变化时往日志写一行（原来的行为）
#   watch-desktop-state.sh --once    只看一次，把这一行打到标准输出，不写日志。退出码：
#                                        0 一切正常；31 la_ow_syscall 模块未加载；32 系统状态不是 running
#                                     （夜间巡检从笔记本上经 ssh 调用它：ssh root@台式机 'bash -s -- --once' < 本脚本）
# 有告警时这一行以「!! 告警：…」开头，并往系统日志写一条错误级别的记录（标签 kernel-watch，journalctl -t kernel-watch 能查到）。
#   被判为告警的三件事：la_ow_syscall 未加载；系统状态不是 running；原生 DSH 桌面命令不在系统里（只标记，不改变退出码）。
# 环境变量：K83_WATCH_LOG（日志路径，默认 /root/k83-evidence/watch.log）、K83_WATCH_INTERVAL（间隔秒数，默认 300）。
#   自测夹具用的替身：WATCH_MODULE_DIR（默认 /sys/module）、WATCH_SYSTEM_STATE（代替 systemctl is-system-running 的输出）、
#   WATCH_DSH_BIN（默认 /run/current-system/sw/bin/deepseek-harness-desktop）、WATCH_NO_LOGGER=1（不往系统日志写）。
export NIX_CONFIG="experimental-features = nix-command flakes"
ONCE=0
[ "${1:-}" = "--once" ] && ONCE=1
case "${1:-}" in ""|--once) ;; -h|--help) sed -n '2,23p' "$0" | sed 's/^# \{0,1\}//'; exit 0;; *) echo "用法: $0 [--once]" >&2; exit 2;; esac
L="${K83_WATCH_LOG:-/root/k83-evidence/watch.log}"
INTERVAL="${K83_WATCH_INTERVAL:-300}"
MODULE_DIR="${WATCH_MODULE_DIR:-/sys/module}"
DSH_BIN="${WATCH_DSH_BIN:-/run/current-system/sw/bin/deepseek-harness-desktop}"

state_once() {  # 打印一行状态；有告警时行首加「!! 告警」。返回值：0 正常 / 31 模块未加载 / 32 系统状态不是 running
  local k g d r f m alerts="" rc=0
  k=$(uname -r)
  g=$(readlink -f /nix/var/nix/gcroots/current-system 2>/dev/null | cut -c11-19)
  d=$([ -e "$DSH_BIN" ] && echo yes || echo NO)
  r=$(bootctl list --no-pager 2>/dev/null | grep -c "Linux 7.3.7")
  if [ -n "${WATCH_SYSTEM_STATE:-}" ]; then f="$WATCH_SYSTEM_STATE"; else f=$(systemctl is-system-running 2>/dev/null); fi
  if [ -d "$MODULE_DIR/la_ow_syscall" ]; then m=已加载; else m=未加载; fi
  # 前五项的名字和顺序从 2026-12-10 起一直没变（旧日志能对照）；la_ow 是 #96 新加的，放在最后
  line="kernel=$k gen=$g dsh_desktop=$d rollback_7.3.7_entries=$r state=$f la_ow=$m"
  [ "$m" = 已加载 ] || { alerts="${alerts}微信、QQ 依赖的内核模块 la_ow_syscall 未加载；"; rc=31; }
  [ "$f" = running ] || { alerts="${alerts}系统状态是 $f（不是 running）；"; [ "$rc" -eq 0 ] && rc=32; }
  [ "$d" = yes ] || alerts="${alerts}原生 DSH 桌面命令不在系统里；"
  if [ -n "$alerts" ]; then
    line="!! 告警：$alerts | $line"
    if [ "${WATCH_NO_LOGGER:-}" != 1 ] && command -v logger >/dev/null 2>&1; then
      logger -t kernel-watch -p user.err -- "台式机内核看守：$alerts（$line）"
    fi
  fi
  printf '%s\n' "$line"
  return "$rc"
}

if [ "$ONCE" = 1 ]; then state_once; exit $?; fi
mkdir -p "$(dirname "$L")"
last=""
while :; do
  line="$(state_once)"
  if [ "$line" != "$last" ]; then echo "$(date '+%F %T') $line" >> "$L"; last="$line"; fi
  sleep "$INTERVAL"
done
