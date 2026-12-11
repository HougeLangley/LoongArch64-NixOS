#!/usr/bin/env bash
# #83：新旧内核同口径基准（在当前启动的内核上跑；青岚 agent-17，2026-12-10 23:45）
# 口径：等系统安静（1 分钟负载 < 1.0）→ 每次重负载测试前冷却 60 秒 → 各测 2 次单线程、1 次多线程
#       → 实时线程调度延迟（空载 / 加压）→ Electron（原生 DSH 桌面）GPU 进程与 WebGL。
# 输出：/root/k83-evidence/bench-<内核版本>.txt
set -u
# 使用者不写死在仓库里：环境变量 DESKTOP_USER，没有就按 uid 1000 查（#104 去标识化）
U="${DESKTOP_USER:-$(getent passwd 1000 | cut -d: -f1)}"; UH="$(getent passwd "$U" | cut -d: -f6)"
K=$(uname -r); O=/root/k83-evidence/bench-$K.txt
Z=$(command -v 7zz || command -v 7z); RT=/nix/store/c2q89kwam1l0q2097fmq2rnkk2y5hvgy-rt-tests-2.11/bin
temp(){ t=$(cat /sys/class/hwmon/*/temp1_input 2>/dev/null | sort -n | tail -1); echo "${t:+$((t/1000))°C}"; }
{
echo "=== $(date '+%F %T') 内核 $K  $(uname -v)  开机时长 $(cut -d. -f1 /proc/uptime) 秒"
echo "--- 等系统安静（负载 < 1.0，最多 8 分钟）"
for i in $(seq 1 96); do l=$(cut -d' ' -f1 /proc/loadavg); awk -v l="$l" 'BEGIN{exit !(l<1.0)}' && break; sleep 5; done
echo "开始时负载: $(cut -d' ' -f1-3 /proc/loadavg)  温度: $(temp)"
echo "--- 启动耗时"; systemd-analyze 2>&1 | tail -2
for n in 1 2; do
  echo "--- 冷却 60 秒 → 7z 单线程 第 $n 次（温度 $(temp)）"; sleep 60; temp
  $Z b -mmt1 -md26 < /dev/null 2>/dev/null | tail -1
  echo "结束温度: $(temp)"
done
echo "--- 冷却 60 秒 → 7z 多线程（温度 $(temp)）"; sleep 60
$Z b -mmt8 -md26 < /dev/null 2>/dev/null | tail -1
echo "结束温度: $(temp)"
sleep 20
echo "--- cyclictest 空载 15 秒"; $RT/cyclictest -m -S -p 90 -i 1000 -h 400 -q -D 15s < /dev/null 2>&1 | grep -E "^# (Avg|Max)"
for i in 1 2 3 4 5 6 7 8; do (timeout 34 sh -c "while :; do :; done") & done; (timeout 34 find /nix/store -xdev -type f -printf "%s\n" 2>/dev/null | awk '{s+=$1} END {print s}' >/dev/null) & (timeout 34 sh -c "find /nix/store -xdev -type f 2>/dev/null | sort >/dev/null") & sleep 2
echo "--- cyclictest 加压 15 秒（负载 $(cut -d' ' -f1 /proc/loadavg)）"; $RT/cyclictest -m -S -p 90 -i 1000 -h 400 -q -D 15s < /dev/null 2>&1 | grep -E "^# (Avg|Max)"; wait
sleep 5
echo "--- Electron（DSH 桌面）GPU 进程"
L=/root/k83-evidence/bench-gpu-$K.log; : > $L; chmod 644 $L
# 2026-12-11 起桌面默认后端切为 X11（包装层默认值说明见 nixos/scripts/dsh-desktop/README.md）；基准报告以此为分界、前后数据分段。这里显式设了 TAURI_RUNTIME_ELECTRON_ARGS，会覆盖包装层默认值，所以也要带 --ozone-platform=x11。
# X11 需要 X 权限 cookie：经 SSH→runuser 启动时环境里没有会话的 XAUTHORITY，运行时解析 GNOME（mutter）XWayland 的权限文件（文件名每次会话不同）；解析不到就明确报错并以非零退出码结束，不带错参数启动。
XAUTH_FILE=$(ls /run/user/1000/.mutter-Xwaylandauth.* 2>/dev/null | head -1)
if [ -z "$XAUTH_FILE" ]; then
  echo "未找到 X 权限文件（/run/user/1000/.mutter-Xwaylandauth.*）：X11 后端必需；图形会话可能未运行，基准终止" >&2
  exit 3
fi
runuser -u "$U" -- env HOME="$UH" USER="$U" XDG_RUNTIME_DIR=/run/user/1000 WAYLAND_DISPLAY=wayland-0 DISPLAY=:0 XDG_SESSION_TYPE=wayland XAUTHORITY="$XAUTH_FILE" DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus PATH="/run/wrappers/bin:$UH/.local/bin:/run/current-system/sw/bin" TAURI_RUNTIME_ELECTRON_ARGS="--remote-debugging-port=9226 --enable-logging=stderr --ozone-platform=x11" setsid nohup /run/current-system/sw/bin/deepseek-harness-desktop > $L 2>&1 < /dev/null &
sleep 30
echo "GPU 进程崩溃次数: $(grep -c 'GPU process exited unexpectedly' $L)   内核进程拉起: $(grep -c 'Harness process spawned' $L)   dsh web: $(grep -c 'dsh web:' $L)"
CDP_PORT=9226 timeout 20 node /root/cdp-eval.mjs "$(cat /root/webgl-probe.js)" 2>&1 | cut -c1-300
CDP_PORT=9226 timeout 25 node /root/cdp-shot.mjs /root/k83-evidence/bench-page-$K.png 2>&1 | tail -1 | cut -c1-200
for p in $(ps -u "$U" -o pid,args --no-headers | grep -E "[d]eepseek-harness-desktop-0.34.0|/run/current-system/sw/bin/[d]eepseek-harness-desktop" | awk '{print $1}'); do kill $p 2>/dev/null; done
sleep 3
echo "=== 完成 $(date '+%T')"
} > "$O" 2>&1
