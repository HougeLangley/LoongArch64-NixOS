#!/usr/bin/env bash
# preflight.sh 的测试：替身 ssh 注入固定输出，不连接真实机器。
# 用法：./test-preflight.sh   （全绿退出 0）
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
GATE="$HERE/preflight.sh"
pass=0; fail=0
check() { local name="$1" want="$2" got="$3"
  if [ "$want" = "$got" ]; then pass=$((pass+1)); echo "  ✓ $name"; else fail=$((fail+1)); echo "  ✗ $name（期望 $want，实际 $got）"; fi
}
okk() { pass=$((pass+1)); echo "  ✓ $1"; }
badd() { fail=$((fail+1)); echo "  ✗ $1"; }
has() { local out="$1" pat="$2" name="$3"
  if printf '%s' "$out" | grep -qF "$pat"; then okk "$name"; else badd "$name（输出中未找到：$pat）"; fi
}
lacks() { local out="$1" pat="$2" name="$3"
  if printf '%s' "$out" | grep -qF "$pat"; then badd "$name（输出中不应出现：$pat）"; else okk "$name"; fi
}

T="$(mktemp -d)"; mkdir -p "$T/bin"
# 夹具：固定的定时器清单（NEXT 列三段 + 单元名，模拟 list-timers 输出）
TREE_DEPLOY_HEAD="${TREE_DEPLOY_HEAD:-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa}"
TREE_DEPLOY_ORIGIN="${TREE_DEPLOY_ORIGIN:-$TREE_DEPLOY_HEAD}"
TREE_PUB_HEAD="${TREE_PUB_HEAD:-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa}"
TREE_PUB_ORIGIN="${TREE_PUB_ORIGIN:-$TREE_PUB_HEAD}"
TREE_DESK_HEAD="${TREE_DESK_HEAD:-$TREE_DEPLOY_HEAD}"
TREE_DESK_ORIGIN="${TREE_DESK_ORIGIN:-$TREE_DESK_HEAD}"
FIX_NOW="2026-12-13 17:00"          # 注入的「现在」：周日 17:00（当夜 = 13 日 18:00 → 14 日 20:00）
mk_timers() { printf '%s\n' "$1" > "$T/timers.txt"; }
TIMERS_BASE='Sun 2026-12-13 00:00:00 UTC  -  - loongarch64nix-unstable-rev-check.timer
Mon 2026-12-14 01:00:00 UTC  -  - loongarch64nix-unstable-build.timer
Mon 2026-12-14 07:30:00 UTC  -  - loongarch64nix-unstable-build-cont1.timer
Mon 2026-12-14 13:00:00 UTC  -  - loongarch64nix-unstable-build-cont2.timer'
cat > "$T/bin/ssh" <<'SSHSHIM'
#!/usr/bin/env bash
shift 2   # 丢弃 -o … 与目标地址
case "$*" in
  *list-timers*) cat "__T__/timers.txt"; exit 0 ;;
  *"-p Persistent"*) echo "Persistent=1"; exit 0 ;;
  *is-active*) echo "inactive"; exit 0 ;;
  *"pgrep"*) echo "0"; exit 0 ;;
  *"flock"*) echo "0"; exit 0 ;;
  *"df -BG --output=avail /nix"*) echo "20G"; exit 0 ;;
  *"df -BG --output=avail /"*) echo "20G"; exit 0 ;;
  *"free -m"*)
    case "$*" in
      *"NR==2"*) echo "700" ;;
      *"NR==3"*) echo "0" ;;
    esac
    exit 0 ;;
  *"journalctl"*) echo "0"; exit 0 ;;
  *"--failed"*) echo ""; exit 0 ;;
  *webhook*stat*) echo "600"; exit 0 ;;
  *"-p ExecStart"*) echo "/nix/store/aaa-loongarch64nix-unstable-build-start /nix/store/bbb-loongarch64nix-unstable-build.service"; exit 0 ;;
  *"UNSTABLE_NOTIFY'"*) echo "3"; exit 0 ;;
  *"grep -oE '/nix/store/\[\^ ]\*queue"*) echo "/nix/store/qqq-loongarch64nix-unstable-queue.jsonl"; exit 0 ;;
  *UNSTABLE_NOTIFY*) echo "3"; exit 0 ;;
  *"lslocks"*) cat "__T__/lock-state"; exit 0 ;;
  *"nix config show substituters"*) printf 'https://cache.nixos.org https://%s@mirror.example.com\n' 'user:tok'; exit 0 ;;
  *"grep -rhoE"*) printf 'https://github.com/x/QQ.exe\nhttps://dldir1v6.qq.com/wechat.zip\n'; exit 0 ;;
  *api.github.com*) echo "0.2"; exit 0 ;;
  *"info/refs"*) echo "0.3"; exit 0 ;;
  *cache.nixos.org*) echo "0.1"; exit 0 ;;
  *mirror.example.com*) echo "0.4"; exit 0 ;;
  *dldir1v6.qq.com*) echo "200 0.3"; exit 0 ;;
  *dldir1.qq.com*) echo "200 0.3"; exit 0 ;;
  */dev/tcp/*) echo "SSH-2.0-OpenSSH_9.6"; exit 0 ;;
  *queue-heavy*head*) echo ""; exit 0 ;;
  *heavy/queue.jsonl*) echo "telegram-here"; exit 0 ;;
  *"test -d /srv/unstable-build-heavy"*) echo "yes"; exit 0 ;;
  *"/root/nixos/nixos"*)
    case "$*" in
      *"rev-parse"*HEAD*) echo "${D2_DEPLOY_HEAD:-d2dep1234}"; exit 0 ;;
      *fetch*) exit "${D2_FETCH_RC:-0}" ;;
      *"status --porcelain"*) echo " nixos/modules/users.nix"; exit 0 ;;
      *"test -d"*) [ "${D2_DEPLOY_MISSING:-0}" = "1" ] && exit 1 || exit 0 ;;
    esac
    exit 0 ;;
  *"/srv/loongarch64nix-src"*)
    case "$*" in
      *"rev-parse"*HEAD*) echo "${D2_PUBLISH_HEAD:-d2pub1234}"; exit 0 ;;
      *fetch*) exit "${D2_FETCH_RC:-0}" ;;
      *"status --porcelain"*) echo ""; exit 0 ;;
      *"test -d"*) [ "${D2_PUBLISH_MISSING:-0}" = "1" ] && exit 1 || exit 0 ;;
    esac
    exit 0 ;;
  *origin/main*) echo "${D2_ORIGIN:-d2dep1234}"; exit 0 ;;
  *"rev-parse --git-dir"*) echo ".git"; exit 0 ;;
  *"diff -q"*) echo "diff"; exit 0 ;;
  *store_q*|"*queue.jsonl' 2>/dev/null"*) : ;;
  *check-desktop-closure.sh*) cat "__T__/desktop-check.out" 2>/dev/null; exit "$(cat "__T__/desktop-check.rc" 2>/dev/null || echo 0)" ;;
  *weekly-update/status*) if [ -f "__T__/desktop-status.txt" ]; then cat "__T__/desktop-status.txt"; else exit 1; fi ;;
esac
# 队列商店路径与内容（按参数细分）
case "$*" in
  *"-oE"*)
    echo "/nix/store/qqq-loongarch64nix-unstable-queue.jsonl"; exit 0 ;;
  *"grep -q 'packages"*)
    exit 0 ;;
  *"grep -q 'telegram'"*) exit 1 ;;
  *"diff -q"*) echo diff; exit 0 ;;
  *"test -d /srv/unstable-build-heavy"*) echo yes; exit 0 ;;
esac
# 兜底：未识别的命令输出空并成功
exit 0
SSHSHIM
sed -i "s|__T__|$T|g" "$T/bin/ssh"
printf 'free\n' > "$T/lock-state"
chmod +x "$T/bin/ssh"
bash -n "$T/bin/ssh" || { echo "替身语法损坏，测试环境错误"; exit 9; }

run_pf() {  # $1 = timers 内容；$2 = 可选的「现在」（缺省 FIX_NOW）
  mk_timers "$1"
  rm -rf "$T/tree"; mkdir -p "$T/tree"
  printf '%s\n%s\n' "${TREE_DEPLOY_HEAD-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa}" "${TREE_DEPLOY_ORIGIN-${TREE_DEPLOY_HEAD-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa}}" > "$T/tree-deploy"
  printf '%s\n%s\n' "${TREE_PUB_HEAD-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa}" "${TREE_PUB_ORIGIN-${TREE_PUB_HEAD-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa}}" > "$T/tree-publish"
  printf '%s\n%s\n' "${TREE_DESK_HEAD-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa}" "${TREE_DESK_ORIGIN-${TREE_DESK_HEAD-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa}}" > "$T/tree-desktop"
  printf '%s\n' "${TREE_DEPLOY_STATUS:-}" > "$T/tree-deploy-status"
  printf '%s\n' "${TREE_PUB_STATUS:-}" > "$T/tree-publish-status"
  printf '%s\n' "${TREE_DESK_STATUS:-}" > "$T/tree-desktop-status"
  ( cd "$T" && LAPTOP="fake@fake" PATH="$T/bin:$PATH" PREFLIGHT_NOW="${2:-$FIX_NOW}" \
      DISK_MIN_GB=5 PREFLIGHT_TIMERS_EXPECTED="${TIMERS_EXPECTED_FIXTURE:-${PREFLIGHT_TIMERS_EXPECTED:-}}" "$GATE" 2>&1 )
}

echo "== P1 窗口内无并行作业：不误报 =="
# publish 定在当天 15:00（窗口 18:00 之前，不应出现）
out="$(run_pf "$TIMERS_BASE
Sun 2026-12-13 15:00:00 UTC  -  - loongarch64nix-publish.timer")"
rc=$?
has "$out" "A. 今夜定时器" "输出含定时器段"
has "$out" "结论" "输出含结论行"
lacks "$out" "与以下段窗口重叠" "无并行作业重叠误报"

echo "== P2 publish 长跑落入段 1 窗口：必须报出 =="
out="$(run_pf "$TIMERS_BASE
Mon 2026-12-14 02:30:00 UTC  -  - loongarch64nix-check-updates.timer")"
has "$out" "并行作业 loongarch64nix-check-updates.timer" "报出 check-updates"
has "$out" "段1" "标出与段 1 窗口重叠"

echo "== P2b publish 触发在段 1 之前：长跑可能进窗口必须报出 =="
out="$(run_pf "$TIMERS_BASE
Mon 2026-12-14 00:01:00 UTC  -  - loongarch64nix-publish.timer")"
has "$out" "可能落入段 1 窗口" "publish 按时长区间报出可能重叠"
has "$out" "00:02 起长跑曾与段 1 重叠约 236 分钟" "给出首夜实例依据"
body_notes=$(printf '%s\n' "$out" | grep -c '\[注意\]')
concl_notes=$(printf '%s\n' "$out" | grep -oE '有 [0-9]+ 项需注意' | grep -oE '[0-9]+')
check "结论注意计数等于正文条数" "$body_notes" "${concl_notes:-}"

echo "== P3 heavy 与 update 同在周日：报出时间关系 =="
out="$(run_pf "$TIMERS_BASE
Sun 2026-12-13 18:00:00 UTC  -  - loongarch64nix-update.timer
Sun 2026-12-13 19:00:00 UTC  -  - loongarch64nix-unstable-build-heavy.timer")"
has "$out" "自动切换" "单列每周自动切换定时器"
has "$out" "Persistent=1" "给出 Persistent 值"
has "$out" "先于 heavy 19:00" "给出与 heavy 的先后关系"
has "$out" "管线] loongarch64nix-unstable-build-heavy.timer" "heavy 标为管线自身"

echo "== P3b 跨日窗口：今天周六、update 在明天周日 → 按触发日判断 =="
out="$(run_pf "$TIMERS_BASE
Sun 2026-12-13 18:00:00 UTC  -  - loongarch64nix-update.timer
Sun 2026-12-13 19:00:00 UTC  -  - loongarch64nix-unstable-build-heavy.timer" "2026-12-12 19:00")"
has "$out" "同在周日，update 18:00 先于 heavy 19:00" "跨日场景仍按触发日（周日）给出先后关系"

echo "== P4 队列内容比对正例：含桌面包、无 telegram =="
out="$(run_pf "$TIMERS_BASE")"
has "$out" "商店队列含桌面包" "正例：含桌面包"
has "$out" "商店队列不含 telegram" "正例：不含 telegram"
has "$out" "重包队列含 telegram" "重包队列恰含 telegram"

echo "== P4b pgrep 自匹配反例：脚本须用 [r]un.py 排除自身 =="
grep -qF "pgrep -fc '[r]un.py'" "$HERE/preflight.sh" && ok "pgrep 模式排除自身（[r]un.py）" || bad "pgrep 模式会自匹配（裸 run.py）"
grep -qF "pgrep -fc 'run.py'" "$HERE/preflight.sh" && bad "仍存在裸 run.py 模式" || ok "无裸 run.py 模式"

echo "== P5 反例：商店队列含 telegram → 异常并非零退出 =="
# 临时给替身加一个「含 telegram」的分支：用环境变量开关模拟
cat > "$T/bin/ssh" <<'SSHSHIM'
#!/usr/bin/env bash
shift 2
case "$*" in
  *list-timers*) cat "__T__/timers.txt"; exit 0 ;;
  *"-p Persistent"*) echo "Persistent=1"; exit 0 ;;
  *is-active*) echo "inactive"; exit 0 ;;
  *"pgrep"*) echo "0"; exit 0 ;;
  *"flock"*) echo "1"; exit 0 ;;
  *"df -BG --output=avail /nix"*) echo "20G"; exit 0 ;;
  *"df -BG --output=avail /"*) echo "3G"; exit 0 ;;
  *"free -m"*)
    case "$*" in
      *"NR==2"*) echo "700" ;;
      *"NR==3"*) echo "0" ;;
    esac
    exit 0 ;;
  *"journalctl"*) echo "2"; exit 0 ;;
  *"--failed"*) echo "1"; exit 0 ;;
  *"lslocks"*) echo "held"; exit 0 ;;
  *api.github.com*) exit 1 ;;
  *"info/refs"*) echo "0.3"; exit 0 ;;
  *cache.nixos.org*) echo "0.1"; exit 0 ;;
  *mirror.example.com*) echo "0.4"; exit 0 ;;
  *dldir1v6.qq.com*) echo "200 0.3"; exit 0 ;;
  *dldir1.qq.com*) echo "200 0.3"; exit 0 ;;
  */dev/tcp/*) echo "SSH-2.0-OpenSSH_9.6"; exit 0 ;;
  *"nix config show substituters"*) printf 'https://cache.nixos.org https://%s@mirror.example.com\n' 'user:tok'; exit 0 ;;
  *"grep -rhoE"*) printf 'https://github.com/x/QQ.exe\nhttps://dldir1v6.qq.com/wechat.zip\n'; exit 0 ;;
  *webhook*stat*) echo "missing"; exit 0 ;;
  *UNSTABLE_NOTIFY*) echo "0"; exit 0 ;;
  *"-oE '/nix/store"*) echo "/nix/store/qqq-loongarch64nix-unstable-queue.jsonl"; exit 0 ;;
  *"grep -q 'packages"*) exit 1 ;;
  *"grep -q 'telegram'"*) exit 0 ;;
  *"diff -q"*) echo diff; exit 0 ;;
  *"/srv/unstable-build-heavy/queue.jsonl"*) echo x; exit 0 ;;
  *"test -d /srv/unstable-build-heavy"*) echo yes; exit 0 ;;
  *check-desktop-closure.sh*) cat "__T__/desktop-check.out" 2>/dev/null; exit "$(cat "__T__/desktop-check.rc" 2>/dev/null || echo 0)" ;;
  *weekly-update/status*) if [ -f "__T__/desktop-status.txt" ]; then cat "__T__/desktop-status.txt"; else exit 1; fi ;;
esac
exit 0
SSHSHIM
sed -i "s|__T__|$T|g" "$T/bin/ssh"
printf 'free\n' > "$T/lock-state"
chmod +x "$T/bin/ssh"
bash -n "$T/bin/ssh" || { echo "替身语法损坏，测试环境错误"; exit 9; }
out="$(run_pf "$TIMERS_BASE")"; rc=$?
check "P5 有异常时非零退出" 1 "$rc"
has "$out" "商店队列仍含 telegram" "反例：telegram 误入常规队列被报"
has "$out" "webhook 文件缺失" "反例：告警接线缺失被报"
has "$out" "失败单元 1 个" "反例：失败单元被报"
has "$out" "根分区可用 3G < 阈值" "反例：磁盘低于阈值被报"
lacks "$out" "（OK）" "有异常时结论不带 OK"

echo "== P6 锁探测：探运行器锁文件 lock；被持有必须报出 =="
grep -qF '/srv/unstable-build/lock' "$HERE/preflight.sh" && okk "探的是运行器锁文件（lock）" || badd "未探运行器锁文件"
grep -qF 'deploy.lock' "$HERE/preflight.sh" && badd "仍探 deploy.lock（无脚本使用）" || okk "不再探 deploy.lock"
printf 'held\n' > "$T/lock-state"
# P6 专用替身：lslocks 按夹具文件回答（P5 段覆盖过 $T/bin/ssh，此处重建）
cat > "$T/bin/ssh" <<'P6SSH'
#!/usr/bin/env bash
shift 2
case "$*" in
  *list-timers*) cat "__T__/timers.txt"; exit 0 ;;
  *"lslocks"*) cat "__T__/lock-state"; exit 0 ;;
  *is-active*) echo inactive; exit 0 ;;
  *"pgrep"*) echo "0"; exit 0 ;;
  *"df -BG --output=avail /nix"*) echo "20G"; exit 0 ;;
  *"df -BG --output=avail /"*) echo "20G"; exit 0 ;;
  *"free -m"*) case "$*" in *"NR==2"*) echo "700";; *"NR==3"*) echo "0";; esac; exit 0 ;;
  *"journalctl"*) echo "0"; exit 0 ;;
  *"--failed"*) echo "0"; exit 0 ;;
  *webhook*) echo "600"; exit 0 ;;
  *UNSTABLE_NOTIFY*) echo "3"; exit 0 ;;
  *"-oE"*) echo "/nix/store/qqq-loongarch64nix-unstable-queue.jsonl"; exit 0 ;;
  *"grep -q 'packages"*) exit 0 ;;
  *"grep -q 'telegram'"*) exit 1 ;;
  *"diff -q"*) echo diff; exit 0 ;;
  *"test -d /srv/unstable-build-heavy"*) echo yes; exit 0 ;;
esac
exit 0
P6SSH
sed -i "s|__T__|$T|g" "$T/bin/ssh"; chmod +x "$T/bin/ssh"
out="$(run_pf "$TIMERS_BASE")"; rc=$?
check "P6a 锁被持有时报异常并退出 1" 1 "$rc"
has "$out" "锁被运行器持有" "醒目报出锁被持有"
printf 'unknown\n' > "$T/lock-state"
out="$(run_pf "$TIMERS_BASE")"; rc=$?
has "$out" "锁状态无法判断" "读不到锁状态时报无法判断"
lacks "$out" "锁未被占用" "读不到时不假报正常"

echo "== P7 外部依赖全部可达：不误报 =="
cat > "$T/bin/ssh" <<'OKSH'
#!/usr/bin/env bash
shift 2
case "$*" in
  *list-timers*) cat "__T__/timers.txt"; exit 0 ;;
  *"lslocks"*) echo "free"; exit 0 ;;
  *is-active*) echo inactive; exit 0 ;;
  *"pgrep"*) echo "0"; exit 0 ;;
  *"df -BG --output=avail /nix"*) echo "20G"; exit 0 ;;
  *"df -BG --output=avail /"*) echo "20G"; exit 0 ;;
  *"free -m"*) case "$*" in *"NR==2"*) echo "700";; *"NR==3"*) echo "0";; esac; exit 0 ;;
  *"journalctl"*) echo "0"; exit 0 ;;
  *"--failed"*) echo "0"; exit 0 ;;
  *webhook*) echo "600"; exit 0 ;;
  *UNSTABLE_NOTIFY*) echo "3"; exit 0 ;;
  *"-oE"*) echo "/nix/store/qqq-loongarch64nix-unstable-queue.jsonl"; exit 0 ;;
  *"grep -q 'packages"*) exit 0 ;;
  *"grep -q 'telegram' /srv/unstable-build-heavy"*) exit 0 ;;
  *"grep -q 'telegram'"*) exit 1 ;;
  *"diff -q"*) echo diff; exit 0 ;;
  *"test -d /srv/unstable-build-heavy"*) echo yes; exit 0 ;;
  *"nix config show substituters"*) printf 'https://cache.nixos.org https://%s@mirror.example.com\n' 'user:tok'; exit 0 ;;
  *"grep -rhoE"*) printf 'https://github.com/x/QQ.exe\nhttps://dldir1v6.qq.com/wechat.zip\n'; exit 0 ;;
  *api.github.com*) echo "0.2"; exit 0 ;;
  *"info/refs"*) echo "0.3"; exit 0 ;;
  *cache.nixos.org*) echo "0.1"; exit 0 ;;
  *mirror.example.com*) echo "0.4"; exit 0 ;;
  *dldir1v6.qq.com*) echo "200 0.3"; exit 0 ;;
  *dldir1.qq.com*) echo "200 0.3"; exit 0 ;;
  */dev/tcp/*) echo "SSH-2.0-OpenSSH_9.6"; exit 0 ;;
esac
exit 0
OKSH
sed -i "s|__T__|$T|g" "$T/bin/ssh"; chmod +x "$T/bin/ssh"
out="$(run_pf "$TIMERS_BASE")"; rc=$?
check "P7 全部可达时退出 0" 0 "$rc"
has "$out" "E2. 外部依赖可达性" "输出含外部依赖段"
has "$out" "GitHub API（api.github.com）→ 可达" "GitHub API 可达"
has "$out" "cache.nixos.org → 可达" "cache 可达"
has "$out" "mirror.example.com" "替换源主机列出"
lacks "$out" "user:tok" "带凭证 URL 不回显"
lacks "$out" "GitHub 不可达" "全部可达时不误报"
body_notes=$(printf '%s\n' "$out" | grep -c '\[注意\]')
concl_notes=$(printf '%s\n' "$out" | grep -oE '有 [0-9]+ 项需注意' | grep -oE '[0-9]+')
check "P7 结论计数与正文一致" "$body_notes" "${concl_notes:-}"

echo "== P8 反例：GitHub API 不可达 → 报出并计入结论 =="
cat > "$T/bin/ssh" <<'BADSH'
#!/usr/bin/env bash
shift 2
case "$*" in
  *list-timers*) cat "__T__/timers.txt"; exit 0 ;;
  *"lslocks"*) echo "free"; exit 0 ;;
  *is-active*) echo inactive; exit 0 ;;
  *"pgrep"*) echo "0"; exit 0 ;;
  *"df -BG --output=avail /nix"*) echo "20G"; exit 0 ;;
  *"df -BG --output=avail /"*) echo "20G"; exit 0 ;;
  *"free -m"*) case "$*" in *"NR==2"*) echo "700";; *"NR==3"*) echo "0";; esac; exit 0 ;;
  *"journalctl"*) echo "0"; exit 0 ;;
  *"--failed"*) echo "0"; exit 0 ;;
  *webhook*) echo "600"; exit 0 ;;
  *UNSTABLE_NOTIFY*) echo "3"; exit 0 ;;
  *"-oE"*) echo "/nix/store/qqq-queue.jsonl"; exit 0 ;;
  *"grep -q 'packages"*) exit 0 ;;
  *"grep -q 'telegram' /srv/unstable-build-heavy"*) exit 0 ;;
  *"grep -q 'telegram'"*) exit 1 ;;
  *"diff -q"*) echo diff; exit 0 ;;
  *"test -d /srv/unstable-build-heavy"*) echo yes; exit 0 ;;
  *"nix config show substituters"*) printf 'https://cache.nixos.org\n'; exit 0 ;;
  *"grep -rhoE"*) printf 'https://github.com/x/QQ.exe\nhttps://dldir1v6.qq.com/wechat.zip\n'; exit 0 ;;
  *api.github.com*) exit 1 ;;
  *"info/refs"*) echo "0.3"; exit 0 ;;
  *cache.nixos.org*) echo "0.1"; exit 0 ;;
esac
exit 0
BADSH
sed -i "s|__T__|$T|g" "$T/bin/ssh"; chmod +x "$T/bin/ssh"
out="$(run_pf "$TIMERS_BASE")"; rc=$?
check "P8 GitHub 不可达仍退出 0（属注意不计异常）" 0 "$rc"
has "$out" "GitHub API（api.github.com）→ 不可达" "报出 API 不可达"
has "$out" "GitHub 不可达：版本检查将保持旧值" "写出当夜后果"
has "$out" "发布作业将取不到主线而中止" "后果含发布中止"
has "$out" "各段会跳过本轮构建" "后果含各段跳过"

# rm -rf "$T"  # TEMP-DEBUG

echo "== P9 第三方下载主机：可达正例与反例 =="
cat > "$T/bin/ssh" <<'DL9OK'
#!/usr/bin/env bash
shift 2
case "$*" in
  *list-timers*) cat "__T__/timers.txt"; exit 0 ;;
  *"lslocks"*) echo "free"; exit 0 ;;
  *is-active*) echo inactive; exit 0 ;;
  *"pgrep"*) echo "0"; exit 0 ;;
  *"df -BG --output=avail /nix"*) echo "20G"; exit 0 ;;
  *"df -BG --output=avail /"*) echo "20G"; exit 0 ;;
  *"free -m"*) case "$*" in *"NR==2"*) echo "700";; *"NR==3"*) echo "0";; esac; exit 0 ;;
  *"journalctl"*) echo "0"; exit 0 ;;
  *"--failed"*) echo "0"; exit 0 ;;
  *webhook*) echo "600"; exit 0 ;;
  *UNSTABLE_NOTIFY*) echo "3"; exit 0 ;;
  *"-oE"*) echo "/nix/store/qqq-loongarch64nix-unstable-queue.jsonl"; exit 0 ;;
  *"grep -q 'packages"*) exit 0 ;;
  *"grep -q 'telegram' /srv/unstable-build-heavy"*) exit 0 ;;
  *"grep -q 'telegram'"*) exit 1 ;;
  *"diff -q"*) echo diff; exit 0 ;;
  *"test -d /srv/unstable-build-heavy"*) echo yes; exit 0 ;;
  *"nix config show substituters"*) printf 'https://cache.nixos.org\n'; exit 0 ;;
  *"grep -rhoE"*)
    if [ -n "${DL_SCAN_DIR:-}" ] && [ -d "$DL_SCAN_DIR" ]; then
      for a in "$@"; do case "$a" in *"grep -rhoE"*) eval "$a"; exit $? ;; esac; done
    fi
    printf 'https://github.com/x/QQ.exe\nhttps://dldir1v6.qq.com/wechat.zip\n'; exit 0 ;;
  *api.github.com*) echo "0.2"; exit 0 ;;
  *"info/refs"*) echo "0.3"; exit 0 ;;
  *cache.nixos.org*) echo "0.1"; exit 0 ;;
  *example.com*) echo "200 0.2"; exit 0 ;;
  *github.com*) echo "200 0.2"; exit 0 ;;
  *dldir1v6.qq.com*) echo "200 0.3"; exit 0 ;;
  *dldir1.qq.com*) echo "200 0.3"; exit 0 ;;
  */dev/tcp/*) echo "SSH-2.0-OpenSSH_9.6"; exit 0 ;;
esac
exit 0
DL9OK
sed -i "s|__T__|$T|g" "$T/bin/ssh"; chmod +x "$T/bin/ssh"
cp "$T/bin/ssh" "$T/ssh-p9-ok"
out="$(run_pf "$TIMERS_BASE")"
has "$out" "E3. 发布作业的第三方安装包下载主机" "输出含下载主机段"
has "$out" "下载主机 github.com → 可达" "github 主机可达"
has "$out" "下载主机 dldir1v6.qq.com → 可达" "dldir1v6 主机可达"
has "$out" "第三方安装包下载主机全部可达" "全部可达结论"
body_notes=$(printf '%s\n' "$out" | grep -c '\[注意\]')
concl_notes=$(printf '%s\n' "$out" | grep -oE '有 [0-9]+ 项需注意' | grep -oE '[0-9]+')
check "P9 结论计数与正文一致" "$body_notes" "${concl_notes:-}"
# 反例：dldir1 不可达
cat > "$T/bin/ssh" <<'DLSSH'
#!/usr/bin/env bash
shift 2
case "$*" in
  *list-timers*) cat "__T__/timers.txt"; exit 0 ;;
  *"lslocks"*) echo "free"; exit 0 ;;
  *is-active*) echo inactive; exit 0 ;;
  *"pgrep"*) echo "0"; exit 0 ;;
  *"df -BG --output=avail /nix"*) echo "20G"; exit 0 ;;
  *"df -BG --output=avail /"*) echo "20G"; exit 0 ;;
  *"free -m"*) case "$*" in *"NR==2"*) echo "700";; *"NR==3"*) echo "0";; esac; exit 0 ;;
  *"journalctl"*) echo "0"; exit 0 ;;
  *"--failed"*) echo "0"; exit 0 ;;
  *webhook*) echo "600"; exit 0 ;;
  *UNSTABLE_NOTIFY*) echo "3"; exit 0 ;;
  *"-oE"*) echo "/nix/store/qqq-loongarch64nix-unstable-queue.jsonl"; exit 0 ;;
  *"grep -q 'packages"*) exit 0 ;;
  *"grep -q 'telegram' /srv/unstable-build-heavy"*) exit 0 ;;
  *"grep -q 'telegram'"*) exit 1 ;;
  *"diff -q"*) echo diff; exit 0 ;;
  *"test -d /srv/unstable-build-heavy"*) echo yes; exit 0 ;;
  *"nix config show substituters"*) printf 'https://cache.nixos.org\n'; exit 0 ;;
  *"grep -rhoE"*) printf 'https://github.com/x/QQ.exe\nhttps://dldir1v6.qq.com/wechat.zip\n'; exit 0 ;;
  *api.github.com*) echo "0.2"; exit 0 ;;
  *"info/refs"*) echo "0.3"; exit 0 ;;
  *cache.nixos.org*) echo "0.1"; exit 0 ;;
  *mirror.example.com*) echo "0.4"; exit 0 ;;
  *github.com*) echo "200 0.2"; exit 0 ;;
  *dldir1v6.qq.com*) exit 1 ;;
esac
exit 0
DLSSH
sed -i "s|__T__|$T|g" "$T/bin/ssh"; chmod +x "$T/bin/ssh"
out="$(run_pf "$TIMERS_BASE")"; rc=$?
has "$out" "发布作业将在 dldir1v6.qq.com 的下载处失败" "反例：下载主机不可达报出后果"
has "$out" "系统闭包不构建、不签名、不发布" "后果三项写明"
has "$out" "夜间各段的包构建不受影响" "界定夜间各段不受影响"
# 空清单：无法列出
cat > "$T/bin/ssh" <<'NOSCAN'
#!/usr/bin/env bash
shift 2
case "$*" in
  *list-timers*) cat "__T__/timers.txt"; exit 0 ;;
  *"lslocks"*) echo "free"; exit 0 ;;
  *is-active*) echo inactive; exit 0 ;;
  *"pgrep"*) echo "0"; exit 0 ;;
  *"df -BG --output=avail /nix"*) echo "20G"; exit 0 ;;
  *"df -BG --output=avail /"*) echo "20G"; exit 0 ;;
  *"free -m"*) case "$*" in *"NR==2"*) echo "700";; *"NR==3"*) echo "0";; esac; exit 0 ;;
  *"journalctl"*) echo "0"; exit 0 ;;
  *"--failed"*) echo "0"; exit 0 ;;
  *webhook*) echo "600"; exit 0 ;;
  *UNSTABLE_NOTIFY*) echo "3"; exit 0 ;;
  *"-oE"*) echo "/nix/store/qqq-loongarch64nix-unstable-queue.jsonl"; exit 0 ;;
  *"grep -q 'packages"*) exit 0 ;;
  *"grep -q 'telegram' /srv/unstable-build-heavy"*) exit 0 ;;
  *"grep -q 'telegram'"*) exit 1 ;;
  *"diff -q"*) echo diff; exit 0 ;;
  *"test -d /srv/unstable-build-heavy"*) echo yes; exit 0 ;;
  *"nix config show substituters"*) printf 'https://cache.nixos.org\n'; exit 0 ;;
  *"grep -rhoE"*) printf ''; exit 0 ;;
  *api.github.com*) echo "0.2"; exit 0 ;;
  *"info/refs"*) echo "0.3"; exit 0 ;;
  *cache.nixos.org*) echo "0.1"; exit 0 ;;
esac
exit 0
NOSCAN
sed -i "s|__T__|$T|g" "$T/bin/ssh"; chmod +x "$T/bin/ssh"
out="$(HEAVY_DOWNLOAD_HOSTS="" LAPTOP="fake@fake" PATH="$T/bin:$PATH" PREFLIGHT_NOW="$FIX_NOW" DISK_MIN_GB=5 bash "$GATE" 2>&1)"
has "$out" "无法列出第三方下载派生" "空清单如实说明"
printf '%s\n' "$out" | grep -qF "第三方安装包下载主机全部可达" && bad "空清单却报全部可达" || ok "空清单不报全部可达"

echo "== P9b E3 只扫 *.nix：文档网页链接不当下载主机 =="
cp "$T/ssh-p9-ok" "$T/bin/ssh"; chmod +x "$T/bin/ssh"
mkdir -p "$T/scan"
cat > "$T/scan/real-package.nix" <<'NIX'
{ fetchurl, ... }:
{
  qq = fetchurl { url = "https://github.com/x/QQ.exe"; };
  wechat = fetchurl { url = "https://dldir1v6.qq.com/wechat.zip"; };
  app = fetchurl { url = "https://example.com/app.AppImage"; };
}
NIX
cat > "$T/scan/doc.md" <<'MD'
见 https://lists.debian.org/debian-loongarch/2025/05/msg00001.html
网页上的安装包：https://example.com/foo.deb 与 https://example.com/bar.rpm
组织主页：https://example.org/page
MD
# DL9OK 的假 ssh 在 DL_SCAN_DIR 存在时会真执行 grep；复用其其余探测分支
export DL_SCAN_DIR="$T/scan"; out="$(run_pf "$TIMERS_BASE")"; unset DL_SCAN_DIR
has "$out" "下载主机 github.com → 可达" "P9b nix 里的 .exe 主机照常提取"
has "$out" "下载主机 dldir1v6.qq.com → 可达" "P9b nix 里的 .zip 主机照常提取"
has "$out" "下载主机 example.com → 可达" "P9b nix 里的 .AppImage 主机照常提取"
has "$out" "第三方安装包下载主机全部可达（3 个）" "P9b 只列 3 个真实主机"
lacks "$out" "lists.deb" "P9b 文档链接不被截成 lists.deb"
lacks "$out" "lists.debian.org" "P9b 文档主机不出现"
lacks "$out" "example.org" "P9b 文档里的 .org 网页不出现"

echo "== P10 分发服务器：横幅可达正例与不可达反例 =="
cat > "$T/bin/ssh" <<'BANSH'
#!/usr/bin/env bash
shift 2
case "$*" in
  *list-timers*) cat "__T__/timers.txt"; exit 0 ;;
  *"lslocks"*) echo "free"; exit 0 ;;
  *is-active*) echo inactive; exit 0 ;;
  *"pgrep"*) echo "0"; exit 0 ;;
  *"df -BG --output=avail /nix"*) echo "20G"; exit 0 ;;
  *"df -BG --output=avail /"*) echo "20G"; exit 0 ;;
  *"free -m"*) case "$*" in *"NR==2"*) echo "700";; *"NR==3"*) echo "0";; esac; exit 0 ;;
  *"journalctl"*) echo "0"; exit 0 ;;
  *"--failed"*) echo "0"; exit 0 ;;
  *webhook*) echo "600"; exit 0 ;;
  *UNSTABLE_NOTIFY*) echo "3"; exit 0 ;;
  *"-oE"*) echo "/nix/store/qqq-loongarch64nix-unstable-queue.jsonl"; exit 0 ;;
  *"grep -q 'packages"*) exit 0 ;;
  *"grep -q 'telegram' /srv/unstable-build-heavy"*) exit 0 ;;
  *"grep -q 'telegram'"*) exit 1 ;;
  *"diff -q"*) echo diff; exit 0 ;;
  *"test -d /srv/unstable-build-heavy"*) echo yes; exit 0 ;;
  *"nix config show substituters"*) printf 'https://cache.nixos.org\n'; exit 0 ;;
  *"grep -rhoE"*) printf 'https://github.com/x/QQ.exe\nhttps://dldir1v6.qq.com/wechat.zip\n'; exit 0 ;;
  *api.github.com*) echo "0.2"; exit 0 ;;
  *"info/refs"*) echo "0.3"; exit 0 ;;
  *cache.nixos.org*) echo "0.1"; exit 0 ;;
  *github.com*) echo "200 0.2"; exit 0 ;;
  *dldir1v6.qq.com*) echo "200 0.3"; exit 0 ;;
  */dev/tcp/*) echo "SSH-2.0-OpenSSH_9.6"; exit 0 ;;
esac
exit 0
BANSH
sed -i "s|__T__|$T|g" "$T/bin/ssh"; chmod +x "$T/bin/ssh"
out="$(run_pf "$TIMERS_BASE")"
has "$out" "E4. 分发服务器" "输出含分发服务器段"
has "$out" "43.132.149.98:22" "只显示主机不含用户名"
has "$out" "拿到 SSH 横幅" "横幅可达"
lacks "$out" "root@" "不回显用户名"
body_notes=$(printf '%s\n' "$out" | grep -c '\[注意\]')
concl_notes=$(printf '%s\n' "$out" | grep -oE '有 [0-9]+ 项需注意' | grep -oE '[0-9]+')
check "P10 结论计数与正文一致" "$body_notes" "${concl_notes:-}"
# 反例：TCP 通但拿不到横幅（替身输出空）
cat > "$T/bin/ssh" <<'TCPSSH'
#!/usr/bin/env bash
shift 2
case "$*" in
  *list-timers*) cat "__T__/timers.txt"; exit 0 ;;
  *"lslocks"*) echo "free"; exit 0 ;;
  *is-active*) echo inactive; exit 0 ;;
  *"pgrep"*) echo "0"; exit 0 ;;
  *"df -BG --output=avail /nix"*) echo "20G"; exit 0 ;;
  *"df -BG --output=avail /"*) echo "20G"; exit 0 ;;
  *"free -m"*) case "$*" in *"NR==2"*) echo "700";; *"NR==3"*) echo "0";; esac; exit 0 ;;
  *"journalctl"*) echo "0"; exit 0 ;;
  *"--failed"*) echo "0"; exit 0 ;;
  *webhook*) echo "600"; exit 0 ;;
  *UNSTABLE_NOTIFY*) echo "3"; exit 0 ;;
  *"-oE"*) echo "/nix/store/qqq-loongarch64nix-unstable-queue.jsonl"; exit 0 ;;
  *"grep -q 'packages"*) exit 0 ;;
  *"grep -q 'telegram' /srv/unstable-build-heavy"*) exit 0 ;;
  *"grep -q 'telegram'"*) exit 1 ;;
  *"diff -q"*) echo diff; exit 0 ;;
  *"test -d /srv/unstable-build-heavy"*) echo yes; exit 0 ;;
  *"nix config show substituters"*) printf 'https://cache.nixos.org\n'; exit 0 ;;
  *"grep -rhoE"*) printf 'https://github.com/x/QQ.exe\nhttps://dldir1v6.qq.com/wechat.zip\n'; exit 0 ;;
  *api.github.com*) echo "0.2"; exit 0 ;;
  *"info/refs"*) echo "0.3"; exit 0 ;;
  *cache.nixos.org*) echo "0.1"; exit 0 ;;
  *github.com*) echo "200 0.2"; exit 0 ;;
  *dldir1v6.qq.com*) echo "200 0.3"; exit 0 ;;
  *dldir1.qq.com*) echo "200 0.3"; exit 0 ;;
  */dev/tcp/*) echo ""; exit 0 ;;
esac
exit 0
TCPSSH
sed -i "s|__T__|$T|g" "$T/bin/ssh"; chmod +x "$T/bin/ssh"
out="$(run_pf "$TIMERS_BASE")"; rc=$?
has "$out" "通路在抖" "反例：横幅超时报通路在抖"
has "$out" "发布作业将在分发步骤失败" "反例：分发失败后果写明"
has "$out" "已构建已签名的系统闭包留在本机" "后果含闭包留在本机"
has "$out" "夜间各段不受影响" "后果界定夜间各段不受影响"

echo "== G 台式机周更准备情况（替身） =="
# G 段专用替身：前面各段会重建 $T/bin/ssh，这里包一层，只接管台式机状态记录与完整性检查两条命令，
# 其余转给上一版替身（保存为 ssh.inner）。
cp "$T/bin/ssh" "$T/bin/ssh.inner"
cat > "$T/bin/ssh" <<'GDESK'
#!/usr/bin/env bash
case "$*" in
  *check-desktop-closure.sh*) cat "__T__/desktop-check.out" 2>/dev/null; exit "$(cat "__T__/desktop-check.rc" 2>/dev/null || echo 0)" ;;
  *weekly-update/status*) if [ -f "__T__/desktop-status.txt" ]; then cat "__T__/desktop-status.txt"; else exit 1; fi ;;
  *) exec "$(dirname "$0")/ssh.inner" "$@" ;;
esac
GDESK
sed -i "s|__T__|$T|g" "$T/bin/ssh"; chmod +x "$T/bin/ssh"
# 默认：完整性通过、状态记录缺失
: > "$T/desktop-check.out"; echo 0 > "$T/desktop-check.rc"; rm -f "$T/desktop-status.txt"
out="$(run_pf "$TIMERS_BASE")"
has "$out" "台式机周更准备情况" "G0 新增周更准备情况段"
has "$out" "2026-12-20 00:00" "G1 下次窗口（周日 17:00 → 下周日 00:00）"
has "$out" "周更单元尚未启用" "G1b 状态记录缺失 → 尚未启用"
has "$out" "台式机上不做本地构建/编译" "G1c 固定提醒行"
has "$out" "完整性：台式机目标闭包全部能从分发服务器取到" "G1d 完整性通过"

out="$(run_pf "$TIMERS_BASE" "2026-12-12 23:00")"
has "$out" "2026-12-13 00:00" "G2 跨日：周六 23:00 → 次日周日 00:00"
has "$out" "约 1 小时" "G2b 跨日时长正确"

out="$(run_pf "$TIMERS_BASE" "2026-12-13 03:00")"
has "$out" "正在进行中" "G3 窗口内 → 显示窗口进行中"

mkdir -p "$T/tree/nixos/modules"; printf 'userName = "placeholder";\n' > "$T/tree/nixos/modules/users.nix"
git -C "$T/tree" init -q 2>/dev/null; git -C "$T/tree" add -A 2>/dev/null; git -C "$T/tree" -c user.email=t@t -c user.name=t commit -qm base 2>/dev/null || true
export DESKTOP_CHECK_IDENTITY="$T/desktop-identity.json" DESKTOP_CHECK_RESTORE_IDENTITY="$T/laptop-identity.json"
printf '{ "userName": "desktopuser", "authorizedKeys": ["ssh-ed25519 AAAA desktop-key-01 desktop@t"] }\n' > "$DESKTOP_CHECK_IDENTITY"
printf '{ "userName": "placeholder", "authorizedKeys": [] }\n' > "$DESKTOP_CHECK_RESTORE_IDENTITY"
printf '本周因缺产物未更新：glibc-2.40、gdm\n缺失明细（按包名聚合）：\n  - glibc-2.40：属于顶层包 x\n      路径：/nix/store/bbb-glibc-2.40\n' > "$T/desktop-check.out"
echo 1 > "$T/desktop-check.rc"
out="$(run_pf "$TIMERS_BASE")"
has "$out" "本周将因缺产物未更新：glibc-2.40、gdm" "G4 缺产物 → 列出清单"
has "$out" "本周台式机不更新" "G4b 写明后果"
body_notes=$(printf '%s\n' "$out" | grep -c '\[注意\]')
concl_notes=$(printf '%s\n' "$out" | grep -oE '有 [0-9]+ 项需注意' | grep -oE '[0-9]+')
check "G4c 结论注意计数与正文一致" "$body_notes" "${concl_notes:-}"
has "$out" "路径：/nix/store/bbb-glibc-2.40" "G4d 缺失路径明细带出"

: > "$T/desktop-check.out"; echo 2 > "$T/desktop-check.rc"
out="$(run_pf "$TIMERS_BASE")"
has "$out" "完整性：无法判断" "G5 无法判断 → 如实显示"
has "$out" "不据此下结论" "G5b 写明不据此下结论"

printf 'state=updated\nat=2026-12-13T01:02:03+08:00\ncommit=abc123\ngeneration=42\n' > "$T/desktop-status.txt"
out="$(run_pf "$TIMERS_BASE")"
has "$out" "已更新到提交 abc123（代次 42" "G6 state=updated 显示提交与代次"

printf 'state=skipped_in_use\nat=2026-12-13T01:00:00+08:00\ndetail=有活动会话\n' > "$T/desktop-status.txt"
out="$(run_pf "$TIMERS_BASE")"
has "$out" "因有人在用跳过" "G7 state=skipped_in_use"

printf 'state=skipped_missing\nat=2026-12-13T01:00:00+08:00\nmissing_count=376\ndetail=GNOME 相关\n' > "$T/desktop-status.txt"
out="$(run_pf "$TIMERS_BASE")"
has "$out" "因缺产物未更新 376 个" "G8 state=skipped_missing 带数量"

printf 'state=failed\nat=2026-12-13T01:00:00+08:00\ndetail=切换失败\n' > "$T/desktop-status.txt"
out="$(run_pf "$TIMERS_BASE")"
has "$out" "上次结果：失败" "G9 state=failed"
has "$out" "原因：切换失败" "G9b 失败原因带出"

printf 'state=running\nat=2026-12-13T01:00:00+08:00\n' > "$T/desktop-status.txt"
out="$(run_pf "$TIMERS_BASE")"
has "$out" "上次结果：正在运行" "G10 state=running"

echo "== G 补：跳过开关、rc=3 分类、耗时提示 =="
: > "$T/desktop-check.out"; echo 0 > "$T/desktop-check.rc"; rm -f "$T/desktop-status.txt"
export SKIP_DESKTOP_CLOSURE=1
out="$(run_pf "$TIMERS_BASE")"
unset SKIP_DESKTOP_CLOSURE
has "$out" "已按 SKIP_DESKTOP_CLOSURE=1 跳过" "G11 跳过开关生效"
grep -q "开始检查" <<<"$out" && badd "G11a 跳过时不应打印开始检查" || okk "G11a 跳过时不打印开始检查"
grep -q "源码树里的检查脚本还是旧版" <<<"$out" && okk "G11b 旧版文案已改为源码树" || true
grep -q "闭包已构建时约 10 分钟" <<<"$out" && badd "G11c 跳过时不应出现耗时提示" || okk "G11c 跳过时不出现耗时提示"

printf '✗ 求值台式机目标闭包失败，或闭包不在本机商店里（源码树 /srv/loongarch64nix-src），请等发布作业跑完\n' > "$T/desktop-check.out"
echo 3 > "$T/desktop-check.rc"
out="$(run_pf "$TIMERS_BASE")"
has "$out" "发布作业尚未按新配置构建台式机闭包" "G12 rc=3 且闭包不在商店 → 明确「尚未构建」而非环境错误"
lacks "$out" "环境/用法问题" "G12b 不再误报成环境/用法问题"

printf '✗ 不认识的参数：--tmp-tree\n' > "$T/desktop-check.out"; echo 3 > "$T/desktop-check.rc"
out="$(run_pf "$TIMERS_BASE")"
has "$out" "检查脚本还是旧版" "G13 旧脚本缺参数 → 说明等源码树对齐"

echo "== J 核心设备节点（替身） =="
cp "$T/bin/ssh" "$T/bin/ssh.innerJ"
cat > "$T/bin/ssh" <<'JSH'
#!/usr/bin/env bash
if printf '%s' "$*" | grep -q "stat -c"; then
  for d in null zero full random urandom tty; do
    case "$d" in
      null) ids="1:3";; zero) ids="1:5";; full) ids="1:7";;
      random) ids="1:8";; urandom) ids="1:9";; tty) ids="5:0";;
    esac
    case "$J_MODE" in
      missing-null) [ "$d" = null ] && { echo "/dev/$d MISSING"; continue; } ;;
      wrong-major)  [ "$d" = null ] && { echo "/dev/$d 2:3 666"; continue; } ;;
      wrong-perm)   [ "$d" = null ] && { echo "/dev/$d 1:3 644"; continue; } ;;
    esac
    echo "/dev/$d $ids 666"
  done
  exit 0
fi
exec "$(dirname "$0")/ssh.innerJ" "$@"
JSH
sed -i "s|__T__|$T|g" "$T/bin/ssh"; chmod +x "$T/bin/ssh"
export J_MODE=""; out="$(run_pf "$TIMERS_BASE")"; unset J_MODE
has "$out" "6 个核心设备节点（null/zero/full/random/urandom/tty）均为字符设备 666" "J1 全部正常 → 一行正常"
export J_MODE=missing-null; out="$(run_pf "$TIMERS_BASE")"; unset J_MODE
has "$out" "设备节点缺失：/dev/null" "J2 缺失 → 注意"
export J_MODE=wrong-major; out="$(run_pf "$TIMERS_BASE")"; unset J_MODE
has "$out" "主/次设备号变了" "J3 设备号错 → 注意（含 mknod 修法）"
export J_MODE=wrong-perm; out="$(run_pf "$TIMERS_BASE")"; unset J_MODE
has "$out" "权限异常" "J4 权限错 → 注意"
rm -f "$T/bin/ssh" && cp "$T/bin/ssh.innerJ" "$T/bin/ssh" && chmod +x "$T/bin/ssh"

echo "== H 构建机两棵源码树 + 台式机一棵（替身） =="
cp "$T/bin/ssh" "$T/bin/ssh.inner2"
cat > "$T/bin/ssh" <<'HSH'
#!/usr/bin/env bash
tree() { case "$*" in *"/srv/loongarch64nix-src"*) echo publish;; *"/root/nixos-git"*) echo desktop;; *) echo deploy;; esac; }
case "$*" in
  *"rev-parse origin/main"*) t=$(tree "$*"); tail -1 "__T__/tree-$t"; exit 0 ;;
  *"rev-parse HEAD"*) t=$(tree "$*"); head -1 "__T__/tree-$t"; exit 0 ;;
  *"fetch"*) exit 0 ;;
  *"status --porcelain"*) t=$(tree "$*"); cat "__T__/tree-$t-status" 2>/dev/null; exit 0 ;;
  *) exec "$(dirname "$0")/ssh.inner2" "$@" ;;
esac
HSH
sed -i "s|__T__|$T|g" "$T/bin/ssh"; chmod +x "$T/bin/ssh"

TREE_DEPLOY_HEAD=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa TREE_DEPLOY_ORIGIN=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa \
TREE_PUB_HEAD=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa TREE_PUB_ORIGIN=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa \
TREE_DESK_HEAD=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa TREE_DESK_ORIGIN=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa \
out="$(run_pf "$TIMERS_BASE")"
has "$out" "两棵构建机源码树提交一致" "H1 两棵树一致 → 正常 + 一致说明"
has "$out" "台式机·部署树（只有一棵）" "H1b 台式机那棵单独列出"

TREE_DEPLOY_HEAD=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb TREE_DEPLOY_ORIGIN=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb \
TREE_PUB_HEAD=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa TREE_PUB_ORIGIN=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa \
TREE_DESK_HEAD=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb TREE_DESK_ORIGIN=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb \
out="$(run_pf "$TIMERS_BASE")"
has "$out" "两棵构建机源码树提交不同（部署 bbbbbbbbbbbb / 发布 aaaaaaaaaaaa）" "H2 两棵树不同 → 说明"
has "$out" "发布树停在上一次发布的提交，下次发布对齐时前进——属预期" "H2b 写明属预期"

export TREE_PUB_HEAD="" TREE_PUB_ORIGIN=""
out="$(run_pf "$TIMERS_BASE")"
unset TREE_PUB_HEAD TREE_PUB_ORIGIN
has "$out" "发布树（发布作业用，发布时对齐） 取不到提交" "H3 发布树取不到 → 注意"
has "$out" "路径不存在或不是 git 仓库" "H3b 说明取不到原因"

export TREE_DEPLOY_HEAD=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa TREE_DEPLOY_ORIGIN=ffffffffffffffffffffffffffffffffffffffff
export TREE_PUB_HEAD=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa TREE_PUB_ORIGIN=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
export TREE_DESK_HEAD=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa TREE_DESK_ORIGIN=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
out="$(run_pf "$TIMERS_BASE
Sun 2026-12-13 19:00:00 UTC  -  - loongarch64nix-update.timer")"
unset TREE_DEPLOY_HEAD TREE_DEPLOY_ORIGIN TREE_PUB_HEAD TREE_PUB_ORIGIN TREE_DESK_HEAD TREE_DESK_ORIGIN
printf 'H4OUT\n%s\n' "$out" > /tmp/h4out.txt
has "$out" "部署树落后 origin/main" "H4 部署树落后 + 当晚自动切换 → 注意"
has "$out" "当晚有自动切换" "H4b 写明切换前会先对齐"


echo "== I 定时器清单与预期（替身） =="
cp "$T/bin/ssh" "$T/bin/ssh.inner3"
cat > "$T/bin/ssh" <<'ISH'
#!/usr/bin/env bash
unit=$(printf '%s' "$*" | grep -oE 'loongarch64nix[a-z0-9-]*\.timer' | head -1)
case "$*" in
  *"systemctl cat"*) cat "__T__/timer-cat-$unit" 2>/dev/null; exit 0 ;;
  *"is-enabled"*) echo enabled; exit 0 ;;
  *) exec "$(dirname "$0")/ssh.inner3" "$@" ;;
esac
ISH
sed -i "s|__T__|$T|g" "$T/bin/ssh"; chmod +x "$T/bin/ssh"
cat > "$T/timers-exp" <<'EEOF'
# 测试清单
loongarch64nix-alpha.timer|OnCalendar=*-*-* 01:00:00;Persistent=true|测试用途 A
loongarch64nix-beta.timer|OnCalendar=Sun *-*-* 05:00:00|测试用途 B
EEOF
printf 'OnCalendar=*-*-* 01:00:00\nPersistent=true\n' > "$T/timer-cat-loongarch64nix-alpha.timer"
printf 'OnCalendar=Sun *-*-* 05:00:00\n' > "$T/timer-cat-loongarch64nix-beta.timer"
T1='Mon 2026-12-14 01:00:00 UTC  -  - loongarch64nix-alpha.timer loongarch64nix-alpha.service
Sun 2026-12-20 05:00:00 UTC  -  - loongarch64nix-beta.timer loongarch64nix-beta.service'
export TIMERS_EXPECTED_FIXTURE="$T/timers-exp"
out="$(run_pf "$T1")"
has "$out" "2 支定时器与清单一致" "I1 一致 → 正常"
lacks "$out" "多出一支定时器" "I1b 一致时不多报"
lacks "$out" "缺一支定时器" "I1c 一致时不少报"
out="$(run_pf "$T1
Mon 2026-12-14 03:00:00 UTC  -  - loongarch64nix-extra.timer loongarch64nix-extra.service")"
has "$out" "多出一支定时器：loongarch64nix-extra.timer" "I2 多出一支 → 报出"
out="$(run_pf "$TIMERS_BASE
Mon 2026-12-14 01:10:33 UTC  -  - loongarch64nix-alpha.timer loongarch64nix-alpha.service")"
has "$out" "缺一支定时器：loongarch64nix-beta.timer" "I3 缺一支 → 报出"
printf 'OnCalendar=*-*-* 02:00:00\nPersistent=true\n' > "$T/timer-cat-loongarch64nix-alpha.timer"
out="$(run_pf "$T1")"
has "$out" "触发规则不符：loongarch64nix-alpha.timer" "I4 OnCalendar 改了 → 报出"
export TIMERS_EXPECTED_FIXTURE="$T/no-such-expected"
out="$(run_pf "$T1")"
has "$out" "定时器清单文件缺失" "I5 清单缺失 → 注意"
unset TIMERS_EXPECTED_FIXTURE

echo
echo "通过 $pass 项，失败 $fail 项"
[ "$fail" -eq 0 ]


echo
echo "通过 $pass 项，失败 $fail 项"
[ "$fail" -eq 0 ]
