#!/usr/bin/env bash
# nixos-rebuild 前的自检：拒绝把"公开仓库默认身份"（userName=user、adminKeys 为空）切换到一台远程机器上。
# 用法: bash scripts/check-identity-before-switch.sh /root/nixos   （退出码 0 = 可以切换；1 = 先跑 apply-local-identity.sh）
set -euo pipefail
DEST="${1:?用法: check-identity-before-switch.sh <配置副本目录(nixos/)>}"
f="$DEST/modules/users.nix"
[ -f "$f" ] || { echo "找不到 $f" >&2; exit 2; }
name="$(sed -nE 's/^\s*userName\s*=\s*"([^"]*)";.*/\1/p' "$f" | head -1)"
keys="$(sed -nE '/^\s*adminKeys\s*=\s*\[/,/^\s*\];/p' "$f" | grep -cE '^\s*"(ssh-|ecdsa-|sk-)')"
ok=1
[ "$name" = "user" ] && { echo "✗ userName 还是通用名 user（切换会创建新用户、原用户失去登录配置）"; ok=0; }
[ "$keys" -eq 0 ] && { echo "✗ adminKeys 为空（切换后 SSH 无法登录，远程部署会当场失联）"; ok=0; }
# home-manager 也必须挂在同一个用户上（否则切换后桌面配置丢失）
hm="$(sed -nE 's/^\s*home-manager\.users\.([A-Za-z_][A-Za-z0-9_-]*)\s*=.*/\1/p' "$DEST/configuration.nix" | head -1)"
hu="$(sed -nE 's/^\s*home\.username\s*=\s*"([^"]*)";.*/\1/p' "$DEST/modules/home.nix" | head -1)"
hd="$(sed -nE 's/^\s*home\.homeDirectory\s*=\s*"([^"]*)";.*/\1/p' "$DEST/modules/home.nix" | head -1)"
[ "$hm" = "user" ] && { echo "✗ configuration.nix 的 home-manager.users 还是 user（切换后桌面配置会挂到错误用户）"; ok=0; }
[ "$hu" = "user" ] && { echo "✗ home.nix 的 home.username 还是 user"; ok=0; }
[ "$hd" = "/home/user" ] && { echo "✗ home.nix 的 home.homeDirectory 还是 /home/user"; ok=0; }
if [ "$ok" = 1 ] && { [ "$hm" != "$name" ] || [ "$hu" != "$name" ]; }; then echo "✗ users.nix / home-manager / home.username 的用户名不一致（$name / $hm / $hu）"; ok=0; fi
if [ "$ok" = 1 ]; then echo "✓ 身份已回填：userName=$name，authorizedKeys=$keys 条，home-manager 挂在 $hm"; exit 0; fi
echo "→ 先运行: bash scripts/apply-local-identity.sh $DEST <identity.json>"; exit 1
