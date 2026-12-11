#!/usr/bin/env bash
# #83 重启后验证：旧世界 ABI 的国产应用（微信 / QQ / WPS）在 7.3.8 RT 内核上能否启动。
# 做法：无头 Xvfb + 临时 HOME（不碰 Human 的数据），每个应用启动后等 25 秒，看进程是否还活着并抓一帧。
# 依据：docs/10 §Q5 —— 没有旧世界系统调用时这些程序「启动后直接退出」。
# 青岚 agent-17，2026-12-10。用法：bash k83-apps-smoke.sh（root）
set -u
E=/tmp/k83-apps; rm -rf "$E"; mkdir -p "$E"; chmod 755 /tmp/k83-apps
XVFB="$(ls -d /nix/store/*-xorg-server-*/bin/Xvfb 2>/dev/null | head -1)"
# 使用者不写死在仓库里：环境变量 DESKTOP_USER，没有就按 uid 1000 查（#104 去标识化）
U="${DESKTOP_USER:-$(getent passwd 1000 | cut -d: -f1)}"; UH="$(getent passwd "$U" | cut -d: -f6)"
for app in wechat qq; do
  d="$E/$app"; mkdir -p "$d/home" "$d/run" "$d/fb"
  chown -R $U "$d"
  "$XVFB" :97 -screen 0 1600x1000x24 -fbdir "$d/fb" > "$d/xvfb.log" 2>&1 &
  XP=$!
  sleep 2
  if [ -x "/run/current-system/sw/bin/$app" ] || command -v "$app" >/dev/null 2>&1; then
    runuser -u $U -- env DISPLAY=:97 HOME="$d/home" XDG_RUNTIME_DIR="$d/run" XDG_CONFIG_HOME="$d/home/.config" XDG_DATA_HOME="$d/home/.local/share" XDG_CACHE_HOME="$d/home/.cache" XDG_DOCUMENTS_DIR="$d/home" \
      dbus-run-session -- timeout 40 "$app" > "$d/app.log" 2>&1 < /dev/null &
    AP=$!
    sleep 25
    n=$(ps -u $U -o args --no-headers | grep -vE "grep|dbus-run-session|dbus-daemon|timeout" | grep -ciE "$(echo $app | sed -E 's/wps-office-(et|wpp|wps)/\1/')" )
    cp -f "$d/fb/Xvfb_screen0" "$d/screen-25s.xwd" 2>/dev/null
    echo "$app: alive_procs=$n (t=25s)" | tee -a "$E/summary.txt"
    wait $AP 2>/dev/null; echo "$app: exit=$? (124 = 40 秒内没有退出)" | tee -a "$E/summary.txt"
  else
    echo "$app: 找不到启动命令" | tee -a "$E/summary.txt"
  fi
  kill $XP 2>/dev/null
  for p in $(ps -u $U -o pid,args --no-headers | grep -iE "$app" | grep -v grep | awk '{print $1}'); do kill $p 2>/dev/null; done
  sleep 1
done
echo "done $(date '+%T')" | tee -a "$E/summary.txt"
