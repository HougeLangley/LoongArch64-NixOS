#!/usr/bin/env bash
# 把"你自己的身份"套到一份本仓库的配置副本上（公开仓库里 userName 是通用名 user、adminKeys 为空（隐私整改）。
#
# 为什么需要：直接拿公开仓库 nixos-rebuild 会创建名为 user 的新用户、且 SSH 没有任何公钥——远程部署当场失联
# （我们自己在 2026-11-30 踩过一次：test 切换后所有账号 Permission denied，只能物理重启回滚）。
# 实现理由：不依赖 python3，改用 sed/awk/grep 解析固定格式的身份 JSON 并改写配置——台式机上没有 python3，
# 而同步后自动恢复身份、每周发布与自动切换都会调用本脚本；不依赖解释器的实现两台机器都能直接跑，故选它。
# 用法：
#   1) 在**目标机本地**（不要放进仓库）准备身份文件，例如 /root/identity/identity.json：
#        { "userName": "你的用户名",
#          "authorizedKeys": ["ssh-ed25519 AAAA... 你@主机", "ssh-rsa AAAA... 你@主机"],
#          "passwordHash": "$6$...（openssl passwd -6，可选；不填则沿用仓库里的）" }
#   2) 每次把仓库同步到目标机的部署副本（例如 /root/nixos）之后、任何 nixos-rebuild 之前：
#        bash scripts/apply-local-identity.sh /root/nixos /root/identity/identity.json
#   3) 再跑 scripts/check-identity-before-switch.sh /root/nixos 确认。
set -euo pipefail
DEST="${1:?用法: apply-local-identity.sh <配置副本目录(nixos/)> <identity.json>}"
IDENT="${2:?缺少 identity.json}"
[ -f "$IDENT" ] || { echo "找不到身份文件：$IDENT" >&2; exit 1; }
[ -f "$DEST/modules/users.nix" ] || { echo "找不到配置副本：$DEST/modules/users.nix" >&2; exit 1; }
command -v awk >/dev/null 2>&1 || { echo "需要 awk（用于改写 adminKeys 段）" >&2; exit 1; }

tmpdir="$(mktemp -d "${TMPDIR:-/tmp}/apply-identity.XXXXXX")"
trap 'rm -rf "$tmpdir"' EXIT
keys_file="$tmpdir/keys"
users_tmp="$tmpdir/users.nix"

json_string() {  # $1=字段名；从身份文件里取该字段的字符串值（本格式固定，值内没有未转义引号）
  local key="$1" out
  out="$(grep -oE "\"$key\"[[:space:]]*:[[:space:]]*\"[^\"]*\"" "$IDENT" 2>/dev/null | head -1 || true)"
  [ -n "$out" ] || return 0
  printf '%s' "$out" | sed -E "s/^.*\"$key\"[[:space:]]*:[[:space:]]*\"([^\"]*)\"$/\1/"
}

user="$(json_string userName)"
[ -n "$user" ] || { echo "身份文件里没有 userName：$IDENT" >&2; exit 1; }
printf '%s' "$user" | grep -qE '^[a-z_][a-z0-9_-]{0,31}$' || { echo "身份文件里的 userName 不合法：$user" >&2; exit 1; }
hash="$(json_string passwordHash)"

# authorizedKeys：取数组里的每个字符串（支持单行与跨行写法），每行一个写进 keys_file
awk '
  {
    line=$0
    if (!inarr && line ~ /"authorizedKeys"[[:space:]]*:[[:space:]]*\[/) {
      inarr=1
      sub(/^.*"authorizedKeys"[[:space:]]*:[[:space:]]*\[/, "", line)
    }
    if (inarr) {
      if (line ~ /\]/) { sub(/\].*$/, "", line); inarr=0 }
      while (match(line, /"[^"]*"/)) {
        s=substr(line, RSTART+1, RLENGTH-2)
        if (s != "") print s
        line=substr(line, RSTART+RLENGTH)
      }
    }
  }' "$IDENT" > "$keys_file"
key_count="$(wc -l < "$keys_file")"

# 先确认要改的位置都在（避免改了一半才失败）
users="$DEST/modules/users.nix"
grep -qE '^[[:space:]]*userName[[:space:]]*=[[:space:]]*"[^"]*";' "$users" || { echo "$users 里没找到 userName" >&2; exit 1; }
grep -qE '^[[:space:]]*adminKeys[[:space:]]*=[[:space:]]*\[' "$users" || { echo "$users 里没找到 adminKeys" >&2; exit 1; }
grep -qE '^[[:space:]]*home-manager\.users\.' "$DEST/configuration.nix" || { echo "$DEST/configuration.nix 里没找到 home-manager.users" >&2; exit 1; }
grep -qE '^[[:space:]]*home\.username[[:space:]]*=' "$DEST/modules/home.nix" || { echo "$DEST/modules/home.nix 里没找到 home.username" >&2; exit 1; }
grep -qE '^[[:space:]]*home\.homeDirectory[[:space:]]*=' "$DEST/modules/home.nix" || { echo "$DEST/modules/home.nix 里没找到 home.homeDirectory" >&2; exit 1; }
if [ -n "$hash" ]; then
  grep -qE '^[[:space:]]*passwordHash[[:space:]]*=' "$users" || { echo "$users 里没找到 passwordHash（身份文件却给了 passwordHash）" >&2; exit 1; }
fi

# users.nix：userName、adminKeys、可选 passwordHash
sed -i -E "s/^([[:space:]]*userName[[:space:]]*=[[:space:]]*)\"[^\"]*\";/\1\"$user\";/" "$users"
awk -v kf="$keys_file" '
  /^[[:space:]]*adminKeys[[:space:]]*=[[:space:]]*\[/ {
    print "  adminKeys = ["
    while ((getline k < kf) > 0) print "    \"" k "\""
    print "  ];"
    if ($0 ~ /\][[:space:]]*;[[:space:]]*$/) next
    skip=1; next
  }
  skip && /^[[:space:]]*\][[:space:]]*;[[:space:]]*$/ { skip=0; next }
  skip { next }
  { print }
' "$users" > "$users_tmp"
mv "$users_tmp" "$users"
if [ -n "$hash" ]; then
  sed -i -E "s|^([[:space:]]*passwordHash[[:space:]]*=[[:space:]]*)\"[^\"]*\";|\1\"$hash\";|" "$users"
fi

# configuration.nix：home-manager 挂在哪个用户上
sed -i -E "s/^([[:space:]]*home-manager\.users\.)[A-Za-z_][A-Za-z0-9_-]*/\1$user/" "$DEST/configuration.nix"

# home.nix：home-manager 的用户名与家目录
sed -i -E "s/^([[:space:]]*home\.username[[:space:]]*=[[:space:]]*)\"[^\"]*\";/\1\"$user\";/" "$DEST/modules/home.nix"
sed -i -E "s|^([[:space:]]*home\.homeDirectory[[:space:]]*=[[:space:]]*)\"/home/[^\"]*\";|\1\"/home/$user\";|" "$DEST/modules/home.nix"

# GNOME 变体的自动登录用户名（可选：模块不存在时跳过；存在但没写 autoLogin.user 也跳过）
gnome="$DEST/modules/desktop/gnome.nix"
if [ -f "$gnome" ]; then
  if grep -qE '^[[:space:]]*user[[:space:]]*=[[:space:]]*"[^"]*";' "$gnome"; then
    sed -i -E "s/^([[:space:]]*user[[:space:]]*=[[:space:]]*)\"[^\"]*\";/\1\"$user\";/" "$gnome"
    echo "已套用本地身份到 gnome.nix autoLogin.user=$user"
  else
    echo "gnome.nix 未包含 autoLogin.user（跳过）"
  fi
fi

if [ -n "$hash" ]; then ph="已替换"; else ph="沿用"; fi
echo "已套用本地身份: userName=$user, authorizedKeys=$key_count 条, passwordHash=$ph; 同步修正 configuration.nix(home-manager.users) 与 home.nix(username/homeDirectory)"
