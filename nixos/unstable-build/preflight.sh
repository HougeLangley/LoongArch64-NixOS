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
  if fuser -s /srv/unstable-build/lock 2>/dev/null; then echo held; else echo free; fi
fi" 2>/dev/null)
case "$lock_state" in
  held) anom "锁被运行器持有（/srv/unstable-build/lock 有内核锁记录）" ;;
  free) ok "锁空闲（/srv/unstable-build/lock 无持有者；lslocks/fuser 纯只读判断，不取锁）" ;;
  *) note "锁状态无法判断（lslocks/fuser 均不可用）" ;;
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
dl_hosts=$(rsh "grep -rhoE 'https?://[^\" ]+[.](exe|zip|dmg|deb|rpm|AppImage)' /srv/loongarch64nix-src/nixos/ 2>/dev/null" 2>/dev/null \
  | sed -E 's#^[a-z]+://([^/ ]*@)?##' | cut -d/ -f1 | sort -u)
if [ -n "$dl_hosts" ]; then
  list_src="从对齐源码树静态扫出的安装包下载地址主机（/srv/loongarch64nix-src/nixos）"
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

hr "F. 结论"
if [ "$ANOM" -gt 0 ]; then
  printf '结论：有 %d 项需注意 / %d 项异常（存在异常，非零退出）\n' "$NOTE" "$ANOM"
  exit 1
fi
printf '结论：有 %d 项需注意 / 0 项异常（OK）\n' "$NOTE"
exit 0
