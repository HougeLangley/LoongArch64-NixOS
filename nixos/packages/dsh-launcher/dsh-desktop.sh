#!/usr/bin/env bash
# DSH 桌面启动器（#39）：独立 Firefox 应用窗口打开 DeepSeek Harness Web GUI。
# 由 default.nix 用 makeWrapper 注入：DSH_LAUNCHER_FIREFOX / DSH_LAUNCHER_PROFILE_SRC / DSH_LAUNCHER_URL / DSH_LAUNCHER_PORT
set -euo pipefail

URL="${DSH_WEB_URL:-${DSH_LAUNCHER_URL}}"
PORT="${DSH_WEB_PORT:-${DSH_LAUNCHER_PORT}}"
PROFILE_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/dsh-launcher/firefox-profile"

# 1) 独立 profile：首次创建，之后每次同步 user.js / userChrome.css（用户自己的 prefs 留在 prefs.js 里不动）
umask 077
mkdir -p "$PROFILE_DIR/chrome"
cp -f "$DSH_LAUNCHER_PROFILE_SRC/user.js" "$PROFILE_DIR/user.js"
cp -f "$DSH_LAUNCHER_PROFILE_SRC/chrome/userChrome.css" "$PROFILE_DIR/chrome/userChrome.css"
# Firefox 拒绝 world-writable 的 profile 目录
chmod 700 "$PROFILE_DIR"

# 2) 服务端：探测端口，没起就拉起 `dsh web --no-open`，等它应答（最多 30 秒）
port_open() {
  curl -fsS --max-time 2 "$URL/" >/dev/null 2>&1 && return 0
  (exec 3<>"/dev/tcp/127.0.0.1/$PORT") 2>/dev/null && { exec 3>&- 3<&-; return 0; }
  return 1
}

# dsh 命令：PATH 里找，再找常见的 npm 全局安装位置（npm install -g --prefix ~/.local / ~/.npm-global）
DSH_BIN="$(command -v dsh 2>/dev/null || true)"
if [ -z "$DSH_BIN" ]; then
  for c in "$HOME/.local/bin/dsh" "$HOME/.npm-global/bin/dsh" "/usr/local/bin/dsh"; do
    [ -x "$c" ] && { DSH_BIN="$c"; break; }
  done
fi

log="${XDG_RUNTIME_DIR:-/tmp}/dsh-web.log"
started_here=0
if ! port_open; then
  if [ -n "$DSH_BIN" ]; then
    started_here=1
    : > "$log"
    if command -v systemd-run >/dev/null 2>&1 && [ -n "${XDG_RUNTIME_DIR:-}" ] \
       && systemctl --user show-environment >/dev/null 2>&1; then
      # 交给用户级 systemd 监管（退出登录自动收尾；--collect 避免留下失败的 unit）；
      # 用 bash -c 包一层，把 dsh 的输出（含带 token 的登录链接）落到日志文件里
      systemd-run --user --quiet --collect \
        --unit="dsh-web-$(date +%s)" --description="DeepSeek Harness Web GUI" \
        --setenv=HOME="$HOME" --setenv=PATH="$PATH" \
        bash -c 'exec "$0" web --no-open --port "$1" >>"$2" 2>&1' "$DSH_BIN" "$PORT" "$log" || true
    else
      nohup "$DSH_BIN" web --no-open --port "$PORT" >>"$log" 2>&1 &
    fi
    for _ in $(seq 1 60); do
      port_open && break
      sleep 0.5
    done
  else
    # 没有 dsh 命令：提醒一下，仍开窗口（Firefox 会显示无法连接，便于排查）
    if command -v notify-send >/dev/null 2>&1; then
      notify-send -a "DSH" "未找到 dsh 命令，且 $URL 没有在运行" || true
    else
      echo "dsh-desktop: dsh not found and $URL not reachable" >&2
    fi
  fi
fi

# 登录链接：dsh web 启动时会打印 http://127.0.0.1:<port>/?token=…（页面首次访问要带 token，否则只显示"连接到此 Host"）。
# 服务端若是本启动器拉起的，链接在日志里；若已在跑，尝试从同一份日志里取最近一次的链接。
token_url="$(grep -aoE 'http://127\.0\.0\.1:'"$PORT"'/\?token=[A-Za-z0-9_-]+' "$log" 2>/dev/null | tail -1 || true)"
[ -n "$token_url" ] && URL="$token_url"

# 3) 独立实例 + 独立 profile + 新窗口（不与用户日常 Firefox 共用进程）
exec "$DSH_LAUNCHER_FIREFOX" --no-remote --new-instance --profile "$PROFILE_DIR" --new-window "$URL"
