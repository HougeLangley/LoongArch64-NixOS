#!/usr/bin/env bash
# 巡检里的「内核线检查」（#96）：被 nixos/cache-node/check-updates.sh 在运行时加载（. 本文件），然后调用 kernel_line。
# 只检查、只告警——不下载、不改配方、不升级、不改构建与发布。放在这里而不是写进巡检脚本，是因为巡检脚本被内联进系统闭包，
# 改它要重新切换；这份文件是从源码副本里加载的，源码副本更新后即生效。
#
# 需要调用方提供（环境变量）：
#   SRC  巡检脚本所在的目录（…/nixos/cache-node）；本文件在它旁边的 scripts/kernel/ 下
#   OUT  状态目录（结果文件写在这里，随 status/ 一起同步到分发服务器）
# 可选：
#   KERNEL_WATCH_DESKTOP   台式机的 ssh 目标，默认 root@192.168.50.14
#   KERNEL_UPDATE_PROXY    查 kernel.org 直连失败后才走的代理
#   UPDATE_CHECK_NO_LOGGER=1   不往系统日志写（演练用）
#   UNSTABLE_NOTIFY       告警脚本路径；有就同时调用它
# 用到的三个小函数 log / json_str / alert 也定义在这里（调用方在本文件之前还没有它们时，自己定义了简版的话会被这里的覆盖，内容相同）。
#
# 做两件事：
#   ① kernel.org 有没有比配方新的稳定版 —— 调 check-kernel-update.sh，结果写 kernel-update.json；
#      有新版（退出码 10/11）、取不到（20）、脚本出错，都发告警。
#   ② 台式机上微信、QQ 依赖的内核模块 la_ow_syscall 有没有加载 —— 把 watch-desktop-state.sh 喂给台式机上的 bash
#      只读地跑一次（ssh … 'bash -s -- --once' < 脚本），不往台式机装任何东西；结果写 desktop-state.json；
#      模块未加载（31）、系统状态异常（32）、连不上台式机，都发告警——连不上要说「取不到」，不能说成正常。

log() { echo "[$(date -u +%FT%TZ)] $*"; }
json_str() { printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' | tr '\n\t\r' '   '; }   # 放进 JSON 字符串前只转义引号、反斜杠和换行
alert() {  # alert <对象> <说明>：系统日志里一条错误级别记录；配了告警脚本就再调它。告警发不出去也不中断巡检。
  log "!! 告警 [$1] $2"
  [ "${UPDATE_CHECK_NO_LOGGER:-}" = 1 ] || logger -t loongarch64nix-check-updates -p user.err -- "[$1] $2" || true
  if [ -n "${UNSTABLE_NOTIFY:-}" ] && [ -x "${UNSTABLE_NOTIFY}" ]; then
    "$UNSTABLE_NOTIFY" --stage update-check --pkg "$1" --error "$2" --exit 1 || true
  fi
}

kernel_line() {
  local KS="$SRC/../scripts/kernel" KR="$SRC/../packages/linux-kernel-org/default.nix"
  local now out rc detail kstat="?" dstat="?" desk="${KERNEL_WATCH_DESKTOP:-root@192.168.50.14}"
  now="$(date -u +%FT%TZ)"
  # ① kernel.org 有没有比配方新的稳定版（只检查、不下载、不改配方）
  if [ -f "$KS/check-kernel-update.sh" ]; then
    rc=0; out="$(bash "$KS/check-kernel-update.sh" --recipe "$KR" ${KERNEL_UPDATE_PROXY:+--proxy "$KERNEL_UPDATE_PROXY"} --json 2>/dev/null)" || rc=$?
    detail="$(printf '%s' "$out" | sed -nE 's/.*"detail":"([^"]*)".*/\1/p')"
    printf '{"checked_at":"%s","exit_code":%s,"result":%s}\n' "$now" "$rc" "${out:-null}" > "$OUT/kernel-update.json"
    case "$rc" in
      0)     kstat="没有新版（$detail）"; log "内核新版本：$kstat";;
      10|11) kstat="有新版"; alert kernel-update "kernel.org 有比配方新的稳定版：$detail 升级步骤见 docs/19-kernel.md「内核升级操作清单」";;
      20)    kstat="取不到"; alert kernel-update "取不到 kernel.org 的版本数据（不是没有新版）：$detail";;
      *)     kstat="检查出错"; alert kernel-update "内核新版本检查脚本出错（退出码 $rc）：${detail:-$(printf '%s' "$out" | head -c 160)}";;
    esac
  else
    kstat="脚本缺失"
    alert kernel-update "找不到 $KS/check-kernel-update.sh：源码副本还没更新到含它的版本，内核新版本没人看"
  fi
  # ② 台式机上 la_ow_syscall 模块有没有加载
  if [ -f "$KS/watch-desktop-state.sh" ]; then
    rc=0; out="$(ssh -o BatchMode=yes -o ConnectTimeout=10 -o StrictHostKeyChecking=accept-new "$desk" 'bash -s -- --once' < "$KS/watch-desktop-state.sh" 2>&1)" || rc=$?
    case "$rc" in
      0)  dstat="正常（模块 $(printf '%s' "$out" | sed -nE 's/.*la_ow=([^ ]+).*/\1/p')）"; log "台式机模块：$out";;
      31) dstat="模块未加载"; alert desktop-module "台式机 $desk 上微信、QQ 依赖的内核模块 la_ow_syscall 未加载：$out";;
      32) dstat="系统状态异常"; alert desktop-state "台式机 $desk 系统状态不是 running：$out";;
      *)  dstat="取不到"; alert desktop-unreachable "取不到台式机 $desk 的状态（ssh 退出码 $rc）：$(printf '%s' "$out" | tail -n 1 | cut -c1-160)";;
    esac
    printf '{"checked_at":"%s","status":"%s","ssh_exit":%s,"line":"%s"}\n' "$now" "$dstat" "$rc" "$(json_str "$out")" > "$OUT/desktop-state.json"
  else
    dstat="脚本缺失"
    alert desktop-module "找不到 $KS/watch-desktop-state.sh：源码副本还没更新到含它的版本，台式机模块没人看"
  fi
  log "内核线检查：新版本=$kstat；台式机模块=$dstat"
}
