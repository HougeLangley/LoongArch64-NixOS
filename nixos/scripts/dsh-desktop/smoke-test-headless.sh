#!/usr/bin/env bash
# #82 第二项：原生 DSH 桌面（龙芯）首次启动冒烟 —— 无头（Xvfb :99），不碰 Human 正在用的桌面会话。
# 在 buildFHSEnv 里运行（Electron 是非 Nix 二进制，需要 /lib64 等常规路径）。青岚 agent-17，2026-12-10。
# 产物：/root/dsh-smoke/{app.log,xvfb.log,procs.txt,fb/Xvfb_screen0}
set -u
S=/root/dsh-smoke
rm -rf "$S"; mkdir -p "$S/home" "$S/run" "$S/fb"; chmod 700 "$S/run"
: > "$S/app.log"
# 两种接入内核的方式，二选一：
#  默认（本地核心）：预置目录型核心设置 + PATH 里放 pnpm，并在环境里给 DSH_CLI_PATH；
#  SMOKE_BUNDLED=1（随包内核）：资源目录里已有 manifest（managedRoot=$Resources/dsh）、pnpm、dsh，什么都不用预置。
if [ -z "${SMOKE_BUNDLED:-}" ]; then
  # 预置两样东西，让宿主走「用本地核心」而不去联网下载：
  #  ① 设置里把核心格式设为目录型（默认 asar；托管目录为空时默认值会被判成「格式不符=未安装」）。
  #     installed/port/auto_start/language 这几项没有默认值，缺了整份设置会被丢弃回落默认，所以要一起写；
  #  ② PATH 里放一份 pnpm（宿主对 pnpm 的判定是「PATH 里有就不再装捆绑版」）。
  mkdir -p "$S/home/.local/share/dsh-tauri"
  echo '{"setting":{"installed":false,"port":3080,"auto_start":false,"language":"zh-CN","core_asar":false}}' > "$S/home/.local/share/dsh-tauri/.store.dat"
  export PATH=/nix/store/qf9bxhjif3hn0pbssl49dmfxx1mwnlhs-pnpm-11.27.0/bin:$PATH
else
  # 随包内核模式：现有宿主二进制默认 core_asar=true，启动时会把目录型内核「退役」并改指 AppData；
  # Nix 包里会用宿主补丁把龙芯默认值改成目录型。这里手工验证时先同样预置这一项设置。
  mkdir -p "$S/home/.local/share/dsh-tauri"
  echo '{"setting":{"installed":false,"port":3080,"auto_start":false,"language":"zh-CN","core_asar":false}}' > "$S/home/.local/share/dsh-tauri/.store.dat"
  echo "(bundled core mode)" >> "$S/procs.txt"; fi
Xvfb :99 -screen 0 1600x1000x24 -fbdir "$S/fb" > "$S/xvfb.log" 2>&1 &
XVFB=$!
sleep 2
export DISPLAY=:99
export HOME="$S/home"
export XDG_RUNTIME_DIR="$S/run"
# 首次启动会去 npm 仓库取 pnpm / dsh 内核；走 host 的 v2rayA 代理
export https_proxy=http://192.168.50.29:20171 http_proxy=http://192.168.50.29:20171
export no_proxy=localhost,127.0.0.1
# 宿主在运行时 dlopen 托盘图标库（libappindicator-sys），ANGLE 会 dlopen libGL.so.1：FHS 环境里都没有，从 nix store 补上
export LD_LIBRARY_PATH=/nix/store/4ibmxby5lmqb951x67ha19cm6w78g1yy-libglvnd-1.7.0/lib:/nix/store/spfjk0bqksqnniy35d9r31gj2pfgrqik-libayatana-appindicator-0.5.92/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}
# 会话总线在 FHS 环境外面起（FHS 里的 dbus-daemon 读到的配置不对），地址通过环境变量传进来
APP_RUN=("/root/dsh-target/release/deepseek-harness-desktop")
# SMOKE_STRACE=1：用 strace 记录宿主的文件类系统调用，用来查它到底读了哪个清单、探了哪些路径
if [ -n "${SMOKE_STRACE:-}" ]; then APP_RUN=(/run/current-system/sw/bin/strace -f -qq -e trace=openat,newfstatat,readlinkat,statx,faccessat -o "$S/strace.log" "${APP_RUN[@]}"); fi
"${APP_RUN[@]}" > "$S/app.log" 2>&1 &
APP=$!
echo "APP_PID=$APP XVFB_PID=$XVFB start=$(date '+%T') DBUS=${DBUS_SESSION_BUS_ADDRESS:-none}" | tee "$S/procs.txt"
# 运行中途抓两帧（Xvfb 的帧缓冲文件是 XWD 格式），结束前再抓一帧
( sleep 45; cp -f "$S/fb/Xvfb_screen0" "$S/screen-45s.xwd"; sleep 60; cp -f "$S/fb/Xvfb_screen0" "$S/screen-105s.xwd" ) &
sleep "${SMOKE_SECONDS:-75}"
cp -f "$S/fb/Xvfb_screen0" "$S/screen-end.xwd"
{
  echo "=== $(date '+%T') 进程"
  ps -eo pid,ppid,etimes,rss,args | grep -E "deepseek-harness|DSH Tauri|Xvfb" | grep -v grep | cut -c1-260
  echo "=== 网络（监听端口）"
  (ss -ltnp 2>/dev/null || netstat -ltnp 2>/dev/null) | grep -vE "^State|^Active|^Proto" | head -10
  echo "=== 帧缓冲"
  ls -la "$S/fb"
  echo "=== HOME 内容"
  find "$S/home" -maxdepth 4 | head -40
  du -sh "$S/home" 2>/dev/null
} >> "$S/procs.txt" 2>&1
# 收尾：只结束本次冒烟启动的进程
kill "$APP" 2>/dev/null; sleep 3
pkill -f "/root/dsh-target/release/deepseek-harness-desktop" 2>/dev/null
pkill -x strace 2>/dev/null
pkill -f "/root/dsh-target/lib/DSH Tauri/runtime" 2>/dev/null
pkill -f "/root/dsh-target/electron/linux-loong64" 2>/dev/null
kill "$XVFB" 2>/dev/null
sleep 1
echo "done $(date '+%T') left=$(pgrep -fc 'dsh-target|Xvfb :99')" | tee -a "$S/procs.txt"
