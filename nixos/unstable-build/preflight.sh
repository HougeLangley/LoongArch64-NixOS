#!/usr/bin/env bash
# 夜间管线「运行前预检」一键脚本：宿主机运行，经 ssh 对构建机只读执行。
# 用法：./preflight.sh            （目标构建机可用环境变量 LAPTOP 覆盖，默认 root@192.168.50.244）
# 退出码：0 = 无异常；1 = 有异常（异常判定见 ANOMALY 段与下方阈值）。
# 测试：PREFLIGHT_NOW 可注入固定「现在」（date 可解析的时间串），测试用替身 ssh，不连真机。
set -u

LAPTOP="${LAPTOP:-root@192.168.50.244}"
SSH_OPTS="-o BatchMode=yes -o ConnectTimeout=10"
# 阈值（脚本顶部集中写明）：磁盘可用低于此 GB 数记异常
DISK_MIN_GB="${DISK_MIN_GB:-5}"
# heavy 闭包需要联网下载的第三方安装包主机（发布作业用）。
# 清单口径：优先从对齐源码树静态扫出「安装包类下载地址」的主机（.exe/.zip/.dmg/.deb/.rpm/.AppImage），
# 扫描为空时回退到此固定清单；heavy 闭包新增或更换下载源时两者择一更新（可环境变量 HEAVY_DOWNLOAD_HOSTS 覆盖）。
HEAVY_DOWNLOAD_HOSTS="${HEAVY_DOWNLOAD_HOSTS-github.com dldir1v6.qq.com qqdl.gtimg.cn repo.aosc.io pubwps-wps365-obs.wpscdn.cn}"
# E3 只扫包定义（*.nix）里的下载地址；测试可覆盖扫描目录，避免把文档里的网页链接当下载主机。
DL_SCAN_DIR="${DL_SCAN_DIR:-/srv/loongarch64nix-src/nixos}"
# 结尾锚定：扩展名后必须是引号/空格/右括号或行尾，避免 lists.debian.org/... 被截成 lists.deb。
DL_URL_RE='https?://[^" ]+[.](exe|zip|dmg|deb|rpm|AppImage)([" )]|$)' 
# 分发服务器（发布作业 rsync 的目标）：优先取本目录 publish.sh 的 UNSTABLE_VPS 默认值，
# 可环境变量 DIST_HOST 覆盖；只显示主机：端口，不显示用户名。
DIST_HOST="${DIST_HOST-}"
# 夜间窗口：当天 18:00 至次日 20:00
# 段窗口估算口径（预算来自首夜实测与运行时目录的核实值）：段1 01:00 起约 270–300 分钟（约至 05:30–06:00）、
# 段2 07:30 起约 240 分钟（约至 11:30）、段3 13:00 起约 240 分钟（约至 17:00）、heavy 周日 19:00 起约 300 分钟（约至 24:00）。

NOW_EPOCH=$(if [ -n "${PREFLIGHT_NOW:-}" ]; then date -d "$PREFLIGHT_NOW" +%s; else date +%s; fi)
TODAY=$(date -d "@$NOW_EPOCH" +%F)
WIN_START="$TODAY 18:00"
TOMORROW=$(date -d "@$((NOW_EPOCH + 86400))" +%F)
WIN_END="$TOMORROW 20:00"
WIN_START_E=$(date -d "$WIN_START" +%s)
WIN_END_E=$(date -d "$WIN_END" +%s)
WEEKDAY=$(date -d "@$NOW_EPOCH" +%a)

NOTE=0; ANOM=0
note()  { NOTE=$((NOTE+1));  printf '  [注意] %s\n' "$*"; }
anom()  { ANOM=$((ANOM+1));  printf '  [异常] %s\n' "$*"; }
ok()    { printf '  [正常] %s\n' "$*"; }
hr()    { printf '\n== %s ==\n' "$*"; }

rsh() { ssh $SSH_OPTS "$LAPTOP" "$@"; }
# 指定主机的只读 ssh（用于台式机状态记录；rsh 固定 LAPTOP）
rsh_to() { local host="$1"; shift; ssh $SSH_OPTS "$host" "$@"; }

# 端点探测：超时 10 秒、最多试 2 次；输出「可达（耗时 Xs）」或「不可达」
probe() {  # $1 = 完整 URL
  local out rc i
  for i in 1 2; do
    out=$(rsh "curl -sS -o /dev/null --max-time 10 -f -w '%{time_total}' '$1' 2>/dev/null")
    rc=$?
    if [ "$rc" = 0 ] && [ -n "$out" ]; then echo "可达（耗时 ${out}s）"; return 0; fi
  done
  echo "不可达"; return 1
}
# 下载主机探测：对主机根路径发起请求，任何 HTTP 响应都算可达
# （只有连接失败/超时/对端中断才算不可达——下载站根路径常见 403/404 不算失败）
probe_host() {  # $1 = 主机名
  local out rc i
  for i in 1 2; do
    out=$(rsh "curl -sS -o /dev/null --max-time 10 -w '%{http_code} %{time_total}' 'https://$1/' 2>/dev/null")
    rc=$?
    if [ "$rc" = 0 ] && [ -n "$out" ]; then echo "可达（HTTP ${out%% *}，耗时 ${out#* }s）"; return 0; fi
  done
  echo "不可达"; return 1
}
# 分发服务器探测：连 TCP 22 并读 SSH 横幅（纯只读，不认证不写远端）
ssh_banner() {  # $1 = 主机
  local banner rc i
  for i in 1 2; do
    banner=$(rsh "timeout 10 bash -c 'exec 3<>/dev/tcp/$1/22 && head -c 16 <&3' 2>/dev/null" 2>/dev/null)
    case "$banner" in SSH-*) echo "可达（拿到 SSH 横幅）"; return 0 ;; esac
  done
  echo "不可达（TCP 22 可连但拿不到 SSH 横幅，通路在抖）"; return 1
}
# 替换源主机名提取（含凭证的 URL 只留主机名）
subst_hosts() {
  rsh "nix config show substituters 2>/dev/null" 2>/dev/null | tr ' ' '\n' | while IFS= read -r u; do
    [ -n "$u" ] || continue
    case "$u" in *"@ "*|*@*) cred="（含凭证，只显示主机名）";; *) cred="";; esac
    host=$(printf '%s' "$u" | sed -E 's#^[a-z]+://##' | cut -d/ -f1 | sed 's/^.*@//; s/:.*//')
    printf '%s\t%s\n' "$host" "$cred"
  done | sort -u
}

hr "A. 今夜定时器与并行作业（窗口：$WIN_START → $WIN_END）"
printf '  估算口径：段窗口按预算推算（段1 01:00+270–300min、段2 07:30+240min、段3 13:00+240min、heavy 周日19:00+300min）；并行作业的触发时刻落在某段窗口内即记一条注意。\n'
TIMERS=$(rsh "systemctl list-timers --all --no-pager" 2>/dev/null) || TIMERS=""
IS_SUNDAY=0; [ "$WEEKDAY" = "Sun" ] && IS_SUNDAY=1
# 段窗口（分钟-of-day）：段1 60–360（01:00+300）、段2 450–690、段3 780–1020、heavy（周日）1140–1440
in_window() {  # 参数：epoch 时间戳 → 是否落在今夜窗口
  local e="$1"; [ "$e" -ge "$WIN_START_E" ] && [ "$e" -le "$WIN_END_E" ]
}
seg_overlap() {  # 参数：触发时刻的分钟-of-day + 是否周日 → 输出重叠的段名清单
  local m="$1" sun="$2" hits=""
  if [ "$m" -ge 60 ] && [ "$m" -le 360 ]; then hits="$hits 段1(01:00起约至05:30–06:00)"; fi
  if [ "$m" -ge 450 ] && [ "$m" -le 690 ]; then hits="$hits 段2(07:30起约至11:30)"; fi
  if [ "$m" -ge 780 ] && [ "$m" -le 1020 ]; then hits="$hits 段3(13:00起约至17:00)"; fi
  if [ "$sun" = 1 ] && [ "$m" -ge 1140 ] && [ "$m" -le 1440 ]; then hits="$hits heavy(周日19:00起约至24:00)"; fi
  printf '%s' "$hits"
}
printf '%s\n' "$TIMERS" | while IFS= read -r line; do
  unit=$(printf '%s' "$line" | awk '{for(i=1;i<=NF;i++) if ($i ~ /\.timer$/) print $i}')
  [ -n "$unit" ] || continue
  next=$(printf '%s' "$line" | awk '{print $1" "$2" "$3}')
  case "$next" in *"-"*) : ;; *) continue ;; esac
  e=$(date -d "$next" +%s 2>/dev/null) || continue
  in_window "$e" || continue
  tm=$(date -d "$next" "+%H:%M")
  tday=$(date -d "$next" "+%a")
  is_sun=0; [ "$tday" = "Sun" ] && is_sun=1
  base="${unit%.timer}"
  case "$base" in
    *unstable-rev-check|*unstable-build|*unstable-build-cont1|*unstable-build-cont2|*unstable-build-heavy)
      printf '  [管线] %s → %s\n' "$unit" "$tm"
      continue ;;
    loongarch64nix-update)
      printf '  [自动切换] %s → %s（每周自动切换定时器）\n' "$unit" "$tm"
      per=$(rsh "systemctl show $unit -p Persistent" 2>/dev/null | cut -d= -f2)
      printf '           Persistent=%s；与 heavy 周日窗口的时间关系：%s\n' "${per:-?}" \
        "$( [ "$is_sun" = 1 ] && echo '同在周日，update 18:00 先于 heavy 19:00（间隔约 1 小时）' || echo "触发日为 $tday，与周日 heavy 窗口无重叠" )"
      continue ;;
    *publish*|*check-updates*|*gc*|*logrotate*|*tmpfiles*|*fstrim*|*nix-gc*) : ;;
    *) printf '  [其他] %s → %s\n' "$unit" "$tm"; continue ;;
  esac
  m=$(( 10#$(date -d "$next" "+%H") * 60 + 10#$(date -d "$next" "+%M") ))
  case "$base" in
    *publish*)
      note "并行作业 $unit → $tm：可能落入段 1 窗口（多数夜晚数分钟结束，偶发长跑约 5 小时；00:02 起长跑曾与段 1 重叠约 236 分钟）"
      continue ;;
  esac
  hits=$(seg_overlap "$m" "$is_sun")
  if [ -n "$hits" ]; then
    note "并行作业 $unit → $tm，与以下段窗口重叠：$hits（估算）"
  else
    ok "并行作业 $unit → $tm，不落在任何段窗口内"
  fi
done > /tmp/.pf_a.$$ 2>/dev/null
cat /tmp/.pf_a.$$
a_notes=$(grep -c '\[注意\]' /tmp/.pf_a.$$ 2>/dev/null || true)
NOTE=$((NOTE + ${a_notes:-0}))
rm -f /tmp/.pf_a.$$ 2>/dev/null || true

hr "B. 锁与进程"
for u in loongarch64nix-unstable-build loongarch64nix-unstable-build-cont1 loongarch64nix-unstable-build-cont2 loongarch64nix-unstable-build-heavy; do
  st=$(rsh "systemctl is-active $u" 2>/dev/null)
  [ "$st" = "active" ] && note "单元 $u 仍在运行（active）" || ok "单元 $u：$st"
done
procs=$(rsh "pgrep -fc '[r]un.py' || true" 2>/dev/null)
[ "${procs:-0}" -gt 0 ] 2>/dev/null && note "持锁的 run.py 进程数：$procs（>0）" || ok "run.py 进程数：${procs:-0}"
lock_state=$(rsh "if ! command -v lslocks >/dev/null 2>&1 && ! command -v fuser >/dev/null 2>&1; then echo unknown; exit 0; fi
if command -v lslocks >/dev/null 2>&1; then
  if lslocks -o PATH 2>/dev/null | grep -qxF '/srv/unstable-build/lock'; then echo held; else echo free; fi
else
  if fuser -s /srv/unstable-build/lock >/dev/null 2>&1; then echo held
  elif [ $? -eq 127 ]; then echo unknown
  else echo free; fi
fi" 2>/dev/null)
case "$lock_state" in
  held) anom "锁被运行器持有（/srv/unstable-build/lock 有内核锁记录）" ;;
  free) ok "锁空闲（/srv/unstable-build/lock 无持有者；lslocks/fuser 纯只读判断，不取锁）" ;;
  unknown) note "锁状态无法判断（lslocks/fuser 都不可用或执行出错）" ;;
esac

hr "C. 资源"
root_av=$(rsh "df -BG --output=avail / | tail -1" 2>/dev/null | tr -dc '0-9')
nix_av=$(rsh "df -BG --output=avail /nix 2>/dev/null | tail -1" 2>/dev/null | tr -dc '0-9')
[ "${root_av:-0}" -lt "$DISK_MIN_GB" ] 2>/dev/null && anom "根分区可用 ${root_av:-?}G < 阈值 ${DISK_MIN_GB}G" || ok "根分区可用 ${root_av:-?}G"
[ "${nix_av:-0}" -lt "$DISK_MIN_GB" ] 2>/dev/null && anom "/nix 可用 ${nix_av:-?}G < 阈值 ${DISK_MIN_GB}G" || ok "/nix 可用 ${nix_av:-?}G"
mem=$(rsh "free -m | awk 'NR==2{print \$7}'" 2>/dev/null)
swp=$(rsh "free -m | awk 'NR==3{print \$3}'" 2>/dev/null)
if [ -n "${mem:-}" ] && [ -n "${swp:-}" ]; then ok "内存可用 ${mem}M；交换已用 ${swp}M"
else note "无法读取内存/交换信息（free 解析为空）"; fi
oom=$(rsh "journalctl --since today --no-pager 2>/dev/null | grep -ci 'out of memory\|oom-kill' || true" 2>/dev/null)
[ "${oom:-0}" -gt 0 ] 2>/dev/null && anom "当日内存不足记录 ${oom} 条" || ok "当日内存不足记录 0 条"
failed=$(rsh "systemctl --failed --no-legend 2>/dev/null | wc -l" 2>/dev/null)
[ "${failed:-0}" -gt 0 ] 2>/dev/null && anom "失败单元 ${failed} 个" || ok "失败单元 0 个"

hr "D. 告警接线"
wcfg=$(rsh "test -f /etc/nix/loongarch64nix-unstable-webhook && stat -c %a /etc/nix/loongarch64nix-unstable-webhook || echo missing" 2>/dev/null)
if [ "$wcfg" = "missing" ]; then anom "webhook 文件缺失（/etc/nix/loongarch64nix-unstable-webhook）"
elif [ "$wcfg" = "600" ]; then ok "webhook 文件存在，权限 600（内容不回显）"
else note "webhook 文件存在但权限为 $wcfg（建议 600）"; fi
wrap=$(rsh "systemctl show loongarch64nix-unstable-build.service -p ExecStart --value 2>/dev/null" 2>/dev/null | grep -oE '/nix/store/[^ ]+' | head -1)
notify=$(rsh "grep -c 'UNSTABLE_NOTIFY' '$wrap' 2>/dev/null || true" 2>/dev/null)
[ "${notify:-0}" -gt 0 ] 2>/dev/null && ok "段单元告警接线在位（包装脚本 UNSTABLE_NOTIFY 出现 $notify 处）" || anom "段单元告警接线缺失（包装脚本无 UNSTABLE_NOTIFY：$wrap）"

hr "E. 队列与副本"
if [ -z "${wrap:-}" ]; then
  wrap=$(rsh "systemctl show loongarch64nix-unstable-build.service -p ExecStart --value 2>/dev/null" 2>/dev/null | grep -oE '/nix/store/[^ ]+' | head -1)
fi
store_q=$(rsh "grep -oE '/nix/store/[^ ]*queue[^ ]*' '$wrap' 2>/dev/null | head -1" 2>/dev/null)
if [ -z "$store_q" ]; then anom "未从段单元取到常规队列商店路径"
else
  if rsh "grep -q 'packages.loongarch64-linux.deepseek-harness-desktop' '$store_q' 2>/dev/null"; then ok "商店队列含桌面包（表达式为 packages.loongarch64-linux.…）"
  else anom "商店队列缺桌面包或表达式路径不对"; fi
  if rsh "grep -q 'telegram' '$store_q' 2>/dev/null"; then anom "商店队列仍含 telegram（应只在重包队列）"
  else ok "商店队列不含 telegram"; fi
  same=$(rsh "diff -q '$store_q' /srv/unstable-build/queue.jsonl >/dev/null 2>&1 && echo same || echo diff" 2>/dev/null)
  if [ "$same" = "same" ]; then ok "/srv 副本与商店文件一致"
  else note "/srv 副本与商店文件不一致（属预期：段单元启动时才覆盖副本）"; fi
fi
hv_q=$(rsh "grep -oE '/nix/store/[^ ]*queue-heavy[^ ]*' /srv/unstable-build-heavy/queue.jsonl 2>/dev/null | head -1" 2>/dev/null)
if rsh "grep -q 'telegram' /srv/unstable-build-heavy/queue.jsonl 2>/dev/null"; then ok "重包队列含 telegram"
else anom "重包队列缺 telegram（应恰含 telegram 条目）"; fi
hv_state=$(rsh "test -d /srv/unstable-build-heavy && echo yes || echo no" 2>/dev/null)
[ "$hv_state" = "yes" ] && ok "重包状态目录存在（/srv/unstable-build-heavy）" || anom "重包状态目录不存在"

hr "E2. 外部依赖可达性（在构建机上探测，超时 10 秒、每端点最多试 2 次）"
gh_api=$(probe "https://api.github.com")
printf '  GitHub API（api.github.com）→ %s\n' "$gh_api"
gh_git=$(probe "https://github.com/loongson-community/nixpkgs/info/refs?service=git-upload-pack")
printf '  GitHub git 端点（github.com）→ %s\n' "$gh_git"
gh_bad=0
case "$gh_api$gh_git" in *不可达*) gh_bad=1 ;; esac
if [ "$gh_bad" = 1 ]; then
  note "GitHub 不可达：版本检查将保持旧值；发布作业将取不到主线而中止；各段会跳过本轮构建（当夜无运行数据）"
fi
cache=$(probe "https://cache.nixos.org/nix-cache-info")
printf '  cache.nixos.org → %s\n' "$cache"
cache_bad=0
case "$cache" in *不可达*) cache_bad=1 ;; esac
subst_bad=0
subst_hosts | while IFS=$'\t' read -r host cred; do
  [ -n "$host" ] || continue
  [ "$host" = "cache.nixos.org" ] && continue
  st=$(probe "https://$host/nix-cache-info")
  printf '  替换源 %s → %s %s\n' "$host" "$st" "$cred"
done > /tmp/.pf_s.$$ 2>/dev/null
cat /tmp/.pf_s.$$
if grep -q '不可达' /tmp/.pf_s.$$ 2>/dev/null; then subst_bad=1; fi
rm -f /tmp/.pf_s.$$ 2>/dev/null || true
if [ "$cache_bad" = 1 ] || [ "$subst_bad" = 1 ]; then
  note "替换源不可达：需下载的包可能构建失败（已在本地商店/缓存的不受影响）"
fi
[ "$gh_bad" = 0 ] && [ "$cache_bad" = 0 ] && [ "$subst_bad" = 0 ] && ok "外部依赖全部可达"

hr "E3. 发布作业的第三方安装包下载主机（heavy 闭包）"
dl_hosts=$(rsh "grep -rhoE '$DL_URL_RE' --include='*.nix' '$DL_SCAN_DIR' 2>/dev/null" 2>/dev/null \
  | sed -E 's#^[a-z]+://([^/ ]*@)?##' | cut -d/ -f1 | sort -u)
if [ -n "$dl_hosts" ]; then
  list_src="从对齐源码树静态扫出的安装包下载地址主机（$DL_SCAN_DIR，仅包定义 *.nix）"
else
  dl_hosts="$HEAVY_DOWNLOAD_HOSTS"
  list_src="固定清单（脚本顶部 HEAVY_DOWNLOAD_HOSTS；对齐树扫描为空时回退）"
fi
printf '  清单口径：%s\n' "$list_src"
dl_bad=0; dl_n=0
for h in $dl_hosts; do
  dl_n=$((dl_n+1))
  st=$(probe_host "$h")
  printf '  下载主机 %s → %s\n' "$h" "$st"
  case "$st" in
    *不可达*)
      note "发布作业将在 $h 的下载处失败：系统闭包不构建、不签名、不发布（夜间各段的包构建不受影响）"
      dl_bad=1 ;;
  esac
done
if [ "$dl_n" = 0 ]; then
  note "无法列出第三方下载派生（清单为空），无法预判发布作业的下载可达性"
  dl_bad=1
fi
[ "$dl_bad" = 0 ] && [ "$dl_n" -gt 0 ] && ok "第三方安装包下载主机全部可达（$dl_n 个）"

hr "E4. 分发服务器（发布作业 rsync 目标，端口 22）"
if [ -z "$DIST_HOST" ]; then
  DIST_HOST=$(grep -oE 'UNSTABLE_VPS:-[^}]+' "$(dirname "$0")/publish.sh" 2>/dev/null | head -1 | sed 's/UNSTABLE_VPS:-//; s/^root@//')
fi
if [ -z "$DIST_HOST" ]; then
  note "无法确定分发服务器（publish.sh 不可读），无法预判分发步骤可达性"
else
  printf '  来源：publish.sh 的 UNSTABLE_VPS；探测对象：%s:22（只显示主机，不含用户名）\n' "$DIST_HOST"
  st=$(ssh_banner "$DIST_HOST")
  printf '  分发服务器 %s:22 → %s\n' "$DIST_HOST" "$st"
  case "$st" in
    *不可达*) note "发布作业将在分发步骤失败：已构建已签名的系统闭包留在本机，不会同步到分发服务器（夜间各段不受影响）" ;;
  esac
fi

hr "G. 台式机周更准备情况（只读）"
# 只读：窗口与提醒在本地算；上次结果经 ssh 只读台式机的状态记录；完整性用主线的检查脚本在台式机上
# 按台式机身份 + 部署属性求值并查分发服务器（该脚本会自己从 nixos/deploy-attr.txt 取属性）。
DESKTOP="${DESKTOP:-root@192.168.50.14}"    # 只用来读状态记录（只读）
DESKTOP_STATUS="${DESKTOP_STATUS:-/var/lib/loongarch64nix-weekly-update/status}"
# 完整性检查在笔记本（构建机）上跑：需要 nix 与已对齐的源码树；身份用笔记本上的台式机身份文件
# （QA 口径：--identity /root/identity/desktop-identity.json，属性由脚本自己从 nixos/deploy-attr.txt 取）。
LAPTOP_CHECK_SRC="${LAPTOP_CHECK_SRC:-/srv/loongarch64nix-src}"
LAPTOP_DESKTOP_IDENTITY="${LAPTOP_DESKTOP_IDENTITY:-/root/identity/desktop-identity.json}"
LAPTOP_CHECK="${LAPTOP_CHECK:-$LAPTOP_CHECK_SRC/nixos/cache-node/check-desktop-closure.sh}"

# G1 下次窗口：下一个周日 00:00（若现在正处在周日 00:00–08:00 窗口内，则显示窗口进行中）
now_wday=$(date -d "@$NOW_EPOCH" +%u)   # 1=Mon … 7=Sun（与 locale 无关）
now_h=$(date -d "@$NOW_EPOCH" +%H)
if [ "$now_wday" = "7" ] && [ "$now_h" -lt 8 ]; then
  win_start="$TODAY 00:00"; win_end="$TODAY 08:00"; open_now=1
else
  if [ "$now_wday" = "7" ]; then days_ahead=7; else days_ahead=$((7 - now_wday)); fi
  target_day=$(date -d "$TODAY +$days_ahead days" +%F)
  win_start="$target_day 00:00"; win_end="$target_day 08:00"; open_now=0
fi
if [ "$open_now" = "1" ]; then
  ok "下次窗口：正在进行中（${win_start} → 08:00），当前处在周日 00:00–08:00 的更新窗口内"
else
  wsec=$(( $(date -d "$win_start" +%s) - NOW_EPOCH ))
  if [ "$wsec" -ge 86400 ]; then when="约 $((wsec / 86400)) 天 $(( (wsec % 86400) / 3600 )) 小时后"
  elif [ "$wsec" -ge 3600 ]; then when="约 $((wsec / 3600)) 小时 $(( (wsec % 3600) / 60 )) 分钟后"
  else when="约 $((wsec / 60)) 分钟后"; fi
  ok "下次窗口：${win_start} → 08:00（$when；现在是 $(date -d "@$NOW_EPOCH" '+%F %H:%M %a')）"
fi

# G2 完整性：在笔记本上用主线检查脚本（--tmp-tree 只读模式，生产源码树零写入）按台式机身份 +
# 部署属性求值并逐路径查分发服务器。闭包已构建时约 10 分钟；SKIP_DESKTOP_CLOSURE=1 可跳过。
if [ "${SKIP_DESKTOP_CLOSURE:-0}" = "1" ]; then
  ok "完整性：已按 SKIP_DESKTOP_CLOSURE=1 跳过（本次不查分发服务器）"
else
  printf '  ℹ 完整性：开始检查（闭包已构建时约 10 分钟；结论在检查之后才下）\n'
  chk_out=$(rsh "export PATH=/run/current-system/sw/bin:\$PATH; bash '$LAPTOP_CHECK' --tmp-tree --src '$LAPTOP_CHECK_SRC' --identity '$LAPTOP_DESKTOP_IDENTITY'" 2>&1)
  chk_rc=$?
  old_check_note=0
  if printf '%s\n' "$chk_out" 2>/dev/null | grep -q "不认识的参数"; then old_check_note=1; fi
  chk_err_tail=$(printf '%s\n' "$chk_out" | grep -oE '不认识的参数：[^，。]*' | head -1)
  case "$chk_rc" in
    0) ok "完整性：台式机目标闭包全部能从分发服务器取到（按台式机身份 + deploy-attr 属性求值）" ;;
    1)
      missing_line=$(printf '%s\n' "$chk_out" | grep -E '本周因缺产物未更新：' | head -1)
      if [ -n "$missing_line" ]; then
        note "完整性：本周将因缺产物未更新：${missing_line#*本周因缺产物未更新：}（后果：本周台式机不更新，等下周；详见台式机上的完整性输出）"
        printf '%s\n' "$chk_out" | grep -E '^  - |^      路径：' | head -12 | sed 's/^/      /'
      else
        note "完整性：本周将因缺产物未更新（退出码 1，但输出里没有清单行，请看下面的原始输出）"
        printf '%s\n' "$chk_out" | grep -vE '^\s*$' | tail -4 | sed 's/^/      /'
      fi ;;
    2)
      note "完整性：无法判断（分发服务器不可达或查询失败，退出码 2）——后果：无法确认本周能否更新，不据此下结论；请看上面的输出与分发服务器状态"
      printf '%s\n' "$chk_out" | tail -4 | sed 's/^/      /' ;;
    3)
      if [ "$old_check_note" = "1" ]; then
        note "完整性：无法判断——源码树里的检查脚本还是旧版（不带 --identity/--tmp-tree），等源码树对齐后自动换新${chk_err_tail:+；$chk_err_tail}"
      elif printf '%s\n' "$chk_out" | grep -q '不在本机商店里'; then
        note "完整性：无法判断——发布作业尚未按新配置构建台式机闭包（等发布作业跑完再查；这不是异常）"
      elif printf '%s\n' "$chk_out" | grep -q '只读模式需要源码树是 git 仓库'; then
        note "完整性：无法判断——源码树不是 git 仓库，--tmp-tree 只读模式无法归档求值"
      else
        note "完整性：无法判断——检查脚本执行失败（退出码 3，环境/用法问题），本周能否更新未知"
      fi
      # 旧脚本的报错不外显（原因已在上面一句话说明）；其它情形保留原始输出末尾供排查
      [ "$old_check_note" = 1 ] || printf '%s\n' "$chk_out" | grep -vE '^\s*$' | tail -3 | sed 's/^/      /' ;;
    *)
      note "完整性：无法判断——检查脚本执行失败（退出码 $chk_rc），本周能否更新未知"
      printf '%s\n' "$chk_out" | grep -vE '^\s*$' | tail -3 | sed 's/^/      /' ;;
  esac
fi

# G3 上次结果：读台式机上的状态记录（KEY=VALUE；文件不存在 = 周更单元尚未启用）
status_txt=$(rsh_to "$DESKTOP" "cat '$DESKTOP_STATUS' 2>/dev/null" 2>/dev/null)
if [ -z "$status_txt" ]; then
  ok "上次结果：周更单元尚未启用（读不到状态记录 $DESKTOP_STATUS）"
else
  st_state=$(printf '%s\n' "$status_txt" | sed -nE 's/^state=//p' | head -1)
  st_at=$(printf '%s\n' "$status_txt" | sed -nE 's/^at=//p' | head -1)
  st_commit=$(printf '%s\n' "$status_txt" | sed -nE 's/^commit=//p' | head -1)
  st_gen=$(printf '%s\n' "$status_txt" | sed -nE 's/^generation=//p' | head -1)
  st_missing=$(printf '%s\n' "$status_txt" | sed -nE 's/^missing_count=//p' | head -1)
  st_detail=$(printf '%s\n' "$status_txt" | sed -nE 's/^detail=//p' | head -1)
  case "$st_state" in
    updated) ok "上次结果：已更新到提交 ${st_commit:-unknown}（代次 ${st_gen:-?}，时间 ${st_at:-?}）" ;;
    skipped_in_use) ok "上次结果：因有人在用跳过（时间 ${st_at:-?}${st_detail:+；$st_detail}）" ;;
    skipped_missing) ok "上次结果：因缺产物未更新 ${st_missing:-?} 个（时间 ${st_at:-?}${st_detail:+；$st_detail}）" ;;
    skipped_window) ok "上次结果：因不在更新窗口跳过（时间 ${st_at:-?}${st_detail:+；$st_detail}）" ;;
    failed) ok "上次结果：失败（时间 ${st_at:-?}${st_detail:+；原因：$st_detail}）" ;;
    running) ok "上次结果：正在运行（开始时间 ${st_at:-?}）" ;;
    *) ok "上次结果：状态记录格式不认识（state=${st_state:-空}），请检查 $DESKTOP_STATUS" ;;
  esac
fi

# G4 固定提醒
ok "提醒：台式机上不做本地构建/编译——要编译到笔记本上做"

hr "H. 构建机与台式机的源码树（只读）"
# 构建机上有两棵源码树，职责不同，今天多次被混淆：
#   部署树（放行脚本 gate.env 的 DEPLOY_FLAKE，默认 /root/nixos）：每次切换/对齐时更新；
#   发布树（发布作业的源码树，默认 /srv/loongarch64nix-src）：只在每次发布作业运行时对齐。
# 台式机只有一棵部署树（默认 /root/nixos-git）。这里把三棵都列出来（路径可配置）。
DEPLOY_TREE_GIT="${DEPLOY_TREE_GIT:-/root/nixos}"
PUBLISH_TREE_GIT="${PUBLISH_TREE_GIT:-/srv/loongarch64nix-src}"
DESKTOP_TREE_GIT="${DESKTOP_TREE_GIT:-/root/nixos-git}"
ID_PAT='(modules/users\.nix|nixos/configuration\.nix|modules/home\.nix|modules/desktop/gnome\.nix)'
tree_head()    { local host="$1" p="$2" o; o=$(rsh_to "$host" "git -C '$p' rev-parse HEAD 2>/dev/null" 2>/dev/null); printf '%s' "$o" | head -c 12; }
tree_origin()  { local host="$1" p="$2" o; o=$(rsh_to "$host" "timeout 20 git -C '$p' fetch --quiet origin main >/dev/null 2>&1 && git -C '$p' rev-parse origin/main 2>/dev/null" 2>/dev/null); printf '%s' "$o" | head -c 12; }
tree_status_n() { local host="$1" p="$2" n; n=$(rsh_to "$host" "git -C '$p' status --porcelain 2>/dev/null | wc -l" 2>/dev/null); printf '%s' "${n:-0}"; }
tree_id_n()     { local host="$1" p="$2" n; n=$(rsh_to "$host" "git -C '$p' status --porcelain 2>/dev/null | grep -cE '$ID_PAT'" 2>/dev/null); printf '%s' "${n:-0}"; }
auto_switch_tonight() {
  local line next e
  line=$(printf '%s\n' "${TIMERS:-}" | grep 'loongarch64nix-update\.timer' | head -1)
  [ -n "$line" ] || return 1
  next=$(printf '%s' "$line" | awk '{print $1" "$2" "$3}')
  e=$(date -d "$next" +%s 2>/dev/null) || return 1
  [ "$e" -ge "$WIN_START_E" ] && [ "$e" -le "$WIN_END_E" ]
}
show_tree() {  # $1=标签 $2=主机 $3=路径；输出并设置 TREE_HEAD/TREE_ORIGIN
  local label="$1" host="$2" path="$3" h o sn in
  h=$(tree_head "$host" "$path"); TREE_HEAD="$h"
  if [ -z "$h" ]; then note "$label 取不到提交（路径不存在或不是 git 仓库）：$path"; TREE_ORIGIN=""; return 1; fi
  o=$(tree_origin "$host" "$path"); TREE_ORIGIN="$o"
  sn=$(tree_status_n "$host" "$path"); in=$(tree_id_n "$host" "$path")
  printf '  %s：%s  提交 %s  ' "$label" "$path" "$h"
  if [ -z "$o" ]; then printf '与 origin/main：无法核对（fetch 失败或无 origin）'; elif [ "$h" = "$o" ]; then printf '与 origin/main：一致'; else printf '与 origin/main：不同（远端 %s）' "$o"; fi
  printf '  工作区改动 %s 个文件（其中身份回填 %s 个）\n' "${sn:-0}" "${in:-0}"
  return 0
}
show_tree "构建机·部署树（放行脚本用，切换/对齐时更新）" "$LAPTOP" "$DEPLOY_TREE_GIT"; ds=$?; DEPLOY_H="$TREE_HEAD"; DEPLOY_O="$TREE_ORIGIN"
show_tree "构建机·发布树（发布作业用，发布时对齐）" "$LAPTOP" "$PUBLISH_TREE_GIT"; ps=$?; PUB_H="$TREE_HEAD"; PUB_O="$TREE_ORIGIN"
if [ "$ds" = 0 ] && [ "$ps" = 0 ]; then
  if [ "$DEPLOY_H" = "$PUB_H" ]; then
    ok "两棵构建机源码树提交一致（$DEPLOY_H）"
  else
    ok "两棵构建机源码树提交不同（部署 $DEPLOY_H / 发布 $PUB_H）：发布树停在上一次发布的提交，下次发布对齐时前进——属预期"
  fi
fi
if [ "$ds" = 0 ] && [ -n "$DEPLOY_O" ] && [ "$DEPLOY_H" != "$DEPLOY_O" ]; then
  if auto_switch_tonight; then
    note "部署树落后 origin/main（本地 $DEPLOY_H / 远端 $DEPLOY_O），而当晚有自动切换——切换前会先对齐"
  else
    ok "部署树与 origin/main 不同（本地 $DEPLOY_H / 远端 $DEPLOY_O），今晚无自动切换"
  fi
fi
show_tree "台式机·部署树（只有一棵）" "$DESKTOP" "$DESKTOP_TREE_GIT"; des=$?; DESK_H="$TREE_HEAD"; DESK_O="$TREE_ORIGIN"
if [ "$des" = 0 ] && [ -n "$DESK_O" ] && [ "$DESK_H" != "$DESK_O" ]; then
  ok "台式机部署树与 origin/main 不同（本地 $DESK_H / 远端 $DESK_O）；首次启用前需要对齐，dry-build 前先核这一棵"
fi

hr "I. 定时器清单与预期（只读）"
# 仓库里 timers.expected 是「构建机应有哪些 loongarch64nix* 定时器」的唯一权威清单；
# 这里列出实况（下一次触发、启用状态、触发规则）并逐支比对：多出/缺失/规则不符都报出。
TIMERS_EXPECTED="${PREFLIGHT_TIMERS_EXPECTED:-$(dirname "$0")/timers.expected}"
timers_bad=0
if [ ! -f "$TIMERS_EXPECTED" ]; then
  note "定时器清单文件缺失：$TIMERS_EXPECTED（无法核对实况与预期）"
  timers_bad=1
else
  # 实况：从 A 段已取的 list-timers 输出里筛 loongarch64nix*.timer
  ACTUAL_UNITS=$(printf '%s\n' "${TIMERS:-}" | awk '/loongarch64nix.*\.timer/ {
      u=""; for (i=1;i<=NF;i++) if ($i ~ /\.timer$/) { u=$i; break }
      if (u != "") print u }' | sort -u)
  ACTUAL_RULES=""
  for u in $ACTUAL_UNITS; do
    desc=$(rsh "systemctl cat '$u' 2>/dev/null | grep -E '^(OnCalendar|RandomizedDelaySec|Persistent)='" 2>/dev/null | tr '\n' ';' | sed 's/;$//')
    enabled=$(rsh "systemctl is-enabled '$u' 2>/dev/null" 2>/dev/null || true)
    next=$(printf '%s\n' "${TIMERS:-}" | grep -F "$u" | head -1 | awk '{print $1" "$2" "$3}')
    printf '  %s：下一次 %s ｜ %s ｜ %s\n' "$u" "${next:-?}" "${enabled:-?}" "${desc:-（无触发规则）}"
    ACTUAL_RULES="${ACTUAL_RULES}${u}|${desc}"$'\n'
  done
  # 预期清单：只取 unit|rule|purpose 行
  expected_units=""
  exp_bad=0
  while IFS='|' read -r eunit erule epurpose; do
    case "$eunit" in ''|'#'*) continue ;; esac
    expected_units="${expected_units}${eunit}"$'\n'
    if ! printf '%s\n' "$ACTUAL_UNITS" | grep -Fxq "$eunit"; then
      note "缺一支定时器：$eunit（清单有、实况没有；用途：${epurpose:-?}）；若是新改动尚未切换属预期"; exp_bad=1; continue
    fi
    actual_rule=$(printf '%s' "$ACTUAL_RULES" | awk -F'|' -v u="$eunit" '$1==u {print $2; exit}')
    # 预期与实况都按 ; 分 key=value，逐项比较（以清单列出的键为准）
    oldifs=$IFS; IFS=';'
    for kv in $erule; do
      IFS=$oldifs
      [ -n "$kv" ] || continue
      key=${kv%%=*}; want=${kv#*=}
      got=$(printf '%s' "$actual_rule" | tr ';' '\n' | grep -E "^${key}=" | head -1 | cut -d= -f2-)
      if [ "$got" != "$want" ]; then
        note "触发规则不符：$eunit 的 $key 清单=${want:-空}、实况=${got:-空}"; exp_bad=1
      fi
      IFS=';'
    done
    IFS=$oldifs
  done < <(sed -E 's/｜/|/g; s/ \/ /;/g' "$TIMERS_EXPECTED")
  # 多出：实况有、清单没有
  for u in $ACTUAL_UNITS; do
    if ! printf '%s\n' "$expected_units" | grep -Fxq "$u"; then
      note "多出一支定时器：$u（实况有、清单没有）；请确认是否应加入 timers.expected"; exp_bad=1
    fi
  done
  if [ "$exp_bad" = 0 ]; then
    n=$(printf '%s\n' "$expected_units" | grep -c . || true)
    ok "$n 支定时器与清单一致"
  fi
fi

hr "J. 核心设备节点（只读；关沙箱构建曾损坏 /dev/null）"
# 实况核对（2026-12-13 构建机）：全部为字符设备、666。devnull 事故（sandbox=false
# 构建把它写成普通文件）后本段常态化检查；修复命令见 docs/18 §18.11。
EXPECTED_DEVICES="null 1:3 zero 1:5 full 1:7 random 1:8 urandom 1:9 tty 5:0"
dev_bad=0
dev_out=$(rsh "for d in null zero full random urandom tty; do
    stat -c '%n %t:%T %a' /dev/\$d 2>/dev/null || echo \"/dev/\$d MISSING\"
  done" 2>/dev/null)
set -- ${EXPECTED_DEVICES}
while [ $# -ge 2 ]; do
  name="$1"; want="$2"; shift 2
  line=$(printf '%s\n' "$dev_out" | grep "^/dev/${name} " | head -1)
  if [ -z "$line" ]; then
    note "设备节点缺失：/dev/${name}（应为字符设备 $want 666）；修法见 docs/18 §18.11"; dev_bad=1
  elif [ "$line" = "/dev/${name} MISSING" ]; then
    note "设备节点缺失：/dev/${name}（应为字符设备 $want 666）；修法见 docs/18 §18.11"; dev_bad=1
  else
    got_ids=$(printf '%s\n' "$line" | awk '{print $2}')
    got_perm=$(printf '%s\n' "$line" | awk '{print $3}')
    if [ "$got_ids" != "$want" ]; then
      note "设备节点 /dev/${name} 主/次设备号变了（实况 $got_ids，应为 $want）——疑似被普通文件替换或内核变更；修法（root）：rm /dev/${name} && mknod /dev/${name} c ${want%%:*} ${want##*:} && chmod 666 /dev/${name}"; dev_bad=1
    elif [ "$got_perm" != "666" ]; then
      note "设备节点 /dev/${name} 权限异常（实况 $got_perm，应为 666）——部分程序会写不进；修法（root）：chmod 666 /dev/${name}"; dev_bad=1
    fi
  fi
done
[ "$dev_bad" = 0 ] && ok "6 个核心设备节点（null/zero/full/random/urandom/tty）均为字符设备 666，与实况基线一致"

hr "F. 结论"
if [ "$ANOM" -gt 0 ]; then
  printf '结论：有 %d 项需注意 / %d 项异常（存在异常，非零退出）\n' "$NOTE" "$ANOM"
  exit 1
fi
printf '结论：有 %d 项需注意 / 0 项异常（OK）\n' "$NOTE"
exit 0
