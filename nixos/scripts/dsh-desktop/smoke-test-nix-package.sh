#!/usr/bin/env bash
# #82：Nix 包级冒烟 —— 直接运行 nix 构建出来的 deepseek-harness-desktop（不走 FHS 环境、不用手工产物），
# 在无头 Xvfb 里确认：壳能起 → 找到随包内核与捆绑 pnpm → 不联网 → 进主界面。
# 用法：OUT=<包的商店路径> bash dsh82-pkg-smoke.sh
# 青岚 agent-17，2026-12-10。产物：/root/dsh82-pkg-smoke/{app.log,procs.txt,screen-*.xwd}
set -u
OUT="${OUT:?需要 OUT=<deepseek-harness-desktop 的商店路径>}"
S=/root/dsh82-pkg-smoke
XVFB="$(ls -d /nix/store/*-xorg-server-*/bin/Xvfb 2>/dev/null | head -1)"
[ -x "$XVFB" ] || XVFB="$(command -v Xvfb || true)"
[ -n "$XVFB" ] || { echo "找不到 Xvfb"; exit 97; }
rm -rf "$S"; mkdir -p "$S/home" "$S/run" "$S/fb"; chmod 700 "$S/run"
: > "$S/app.log"
"$XVFB" :98 -screen 0 1600x1000x24 -fbdir "$S/fb" > "$S/xvfb.log" 2>&1 &
XVFB_PID=$!
sleep 2
export DISPLAY=:98 HOME="$S/home" XDG_RUNTIME_DIR="$S/run"
# root 跑 Electron 必须关沙箱；普通用户不需要。顺带开远程调试端口用来读页面、点按钮。
export TAURI_RUNTIME_ELECTRON_ARGS="--no-sandbox --remote-debugging-port=9223"
export CDP_PORT=9223
# 显卡栈由系统会话提供；无头环境里把系统的 OpenGL 驱动目录也放进搜索路径（真机 GNOME 会话里本来就有）
export LD_LIBRARY_PATH="/run/opengl-driver/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
{
  echo "=== 包内容"
  ls "$OUT/bin" "$OUT/lib/DSH Tauri" "$OUT/lib/DSH Tauri/resources" | head -20
  ls "$OUT/lib/DSH Tauri/resources/dsh/node_modules/@deepseek-ai/" | head -3
  ls -la "$OUT/lib/DSH Tauri/resources/node_modules/@tailwindcss/oxide/"*.node
  echo "=== 依赖的商店外路径（应为空）"
  ldd "$OUT/bin/deepseek-harness-desktop" | grep -i "not found" || echo "(宿主：无缺失)"
  ldd "$OUT/lib/DSH Tauri/runtime/linux-loong64/DSH Tauri" | grep -i "not found" || echo "(Electron：无缺失)"
  echo "=== launch $(date '+%T')"
} > "$S/procs.txt" 2>&1
dbus-run-session -- "$OUT/bin/deepseek-harness-desktop" > "$S/app.log" 2>&1 &
APP_PID=$!
sleep "${SMOKE_SECONDS:-150}"
cp -f "$S/fb/Xvfb_screen0" "$S/screen-end.xwd" 2>/dev/null
{
  echo "=== $(date '+%T') 进程"
  ps -eo pid,ppid,etimes,rss,args | grep -E "deepseek-harness|DSH Tauri" | grep -v grep | cut -c1-200
  echo "=== 日志关键行"
  grep -E "launching|created window|dependency mapping|installed|Harness process|dsh web|fatal|startup failed|CORE_|panic" "$S/app.log" | cut -c1-220 | head -20
} >> "$S/procs.txt" 2>&1
kill "$APP_PID" 2>/dev/null; sleep 3
pkill -f "[d]sh82-pkg-smoke" 2>/dev/null
kill "$XVFB_PID" 2>/dev/null
echo "done $(date '+%T') left=$(pgrep -fc "Xvfb [:]98")" | tee -a "$S/procs.txt"
