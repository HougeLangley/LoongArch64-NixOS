#!/usr/bin/env bash
# #83：新旧内核同口径对比（在当前启动的内核上跑，青岚 agent-17，2026-12-10 23:15）
# 项目：启动耗时、7z 基准、cyclictest 调度延迟、Electron（DSH 桌面）GPU 进程是否崩溃及其 WebGL 渲染器。
# 结果写 /root/k83-evidence/ab-<内核版本>.txt
set -u
# 使用者不写死在仓库里：环境变量 DESKTOP_USER，没有就按 uid 1000 查（#104 去标识化）
U="${DESKTOP_USER:-$(getent passwd 1000 | cut -d: -f1)}"; UH="$(getent passwd "$U" | cut -d: -f6)"
K=$(uname -r); O=/root/k83-evidence/ab-$K.txt
export NIX_CONFIG="experimental-features = nix-command flakes"
{
echo "=== $(date '+%F %T') 内核 $K  $(uname -v)"
echo "--- 启动耗时"; systemd-analyze 2>&1 | tail -2
echo "--- 等待用户会话就绪（最多 60 秒）"
for i in $(seq 1 30); do [ -S /run/user/1000/wayland-0 ] && pgrep -u "$U" -f gnome-shell >/dev/null && break; sleep 2; done
echo "会话: $(loginctl list-sessions --no-legend | grep -c seat0) 个在座位上"
Z=$(command -v 7zz || command -v 7z); RT=/nix/store/c2q89kwam1l0q2097fmq2rnkk2y5hvgy-rt-tests-2.11/bin
echo "--- 7z 单线程"; $Z b -mmt1 -md26 2>/dev/null | tail -2
echo "--- 7z 多线程"; $Z b -mmt8 -md26 2>/dev/null | tail -2
echo "--- cyclictest 空载 15 秒"; $RT/cyclictest -m -S -p 90 -i 1000 -h 400 -q -D 15s 2>&1 | grep -E "^# (Avg|Max)"
for i in 1 2 3 4 5 6 7 8; do (timeout 32 sh -c "while :; do :; done") & done; (timeout 32 find /nix/store -xdev -type f -printf "%s\n" 2>/dev/null | awk '{s+=$1} END {print s}' >/dev/null) & (timeout 32 sh -c "find /nix/store -xdev -type f 2>/dev/null | sort >/dev/null") & sleep 2
echo "--- cyclictest 加压 15 秒（负载 $(cut -d' ' -f1 /proc/loadavg)）"; $RT/cyclictest -m -S -p 90 -i 1000 -h 400 -q -D 15s 2>&1 | grep -E "^# (Avg|Max)"; wait
echo "--- Electron（DSH 桌面）GPU 进程"
L=/root/k83-evidence/ab-gpu-$K.log; : > $L; chmod 644 $L
runuser -u "$U" -- env HOME="$UH" USER="$U" XDG_RUNTIME_DIR=/run/user/1000 WAYLAND_DISPLAY=wayland-0 DISPLAY=:0 XDG_SESSION_TYPE=wayland DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus PATH="/run/wrappers/bin:$UH/.local/bin:/run/current-system/sw/bin" TAURI_RUNTIME_ELECTRON_ARGS="--remote-debugging-port=9226 --enable-logging=stderr" setsid nohup /run/current-system/sw/bin/deepseek-harness-desktop > $L 2>&1 < /dev/null &
sleep 30
echo "GPU 进程崩溃次数: $(grep -c 'GPU process exited unexpectedly' $L)   内核进程拉起: $(grep -c 'Harness process spawned' $L)   dsh web: $(grep -c 'dsh web:' $L)"
CDP_PORT=9226 timeout 20 node /root/cdp-eval.mjs "$(cat /root/webgl-probe.js)" 2>&1 | cut -c1-400
for p in $(ps -u "$U" -o pid,args --no-headers | grep -E "[d]eepseek-harness-desktop-0.34.0|/run/current-system/sw/bin/[d]eepseek-harness-desktop" | awk '{print $1}'); do kill $p 2>/dev/null; done
sleep 3
echo "=== 完成 $(date '+%T')"
} > "$O" 2>&1
cat "$O" | cut -c1-300
