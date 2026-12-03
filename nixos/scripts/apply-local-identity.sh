#!/usr/bin/env bash
# 把"你自己的身份"套到一份本仓库的配置副本上（公开仓库里 userName 是通用名 user、adminKeys 为空——#42 隐私整改）。
#
# 为什么需要：直接拿公开仓库 nixos-rebuild 会创建名为 user 的新用户、且 SSH 没有任何公钥——远程部署当场失联
# （我们自己在 2026-11-30 踩过一次：test 切换后所有账号 Permission denied，只能物理重启回滚）。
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
command -v python3 >/dev/null || { echo "需要 python3（NixOS 最小系统可先 nix shell nixpkgs#python3 -c bash scripts/apply-local-identity.sh ...）" >&2; exit 1; }
# 除 users.nix 外还有三处硬编码身份：configuration.nix 的 home-manager 用户、home.nix 的 username/homeDirectory
# （#44 青岚实测发现：只改 users.nix 会让 check 通过但 home-manager 挂在 user 上，桌面配置丢失）
python3 - "$DEST/modules/users.nix" "$DEST/configuration.nix" "$DEST/modules/home.nix" "$IDENT" "$DEST/modules/desktop/gnome.nix" <<'PY'
import json, pathlib, re, sys
users = pathlib.Path(sys.argv[1]); ident = json.loads(pathlib.Path(sys.argv[4]).read_text(encoding="utf-8"))
s = users.read_text(encoding="utf-8")
name = ident["userName"]; keys = ident.get("authorizedKeys", []); h = ident.get("passwordHash")
assert re.fullmatch(r"[a-z_][a-z0-9_-]{0,31}", name), f"非法用户名: {name}"
s, n = re.subn(r'^(\s*userName\s*=\s*)"[^"]*";', lambda m: f'{m.group(1)}"{name}";', s, count=1, flags=re.M)
assert n == 1, "users.nix 里没找到 userName"
# adminKeys = [ ... ];  → 用身份文件里的公钥整段替换（保留缩进风格）
block = "adminKeys = [\n" + "".join(f'    "{k}"\n' for k in keys) + "  ];"
s, n = re.subn(r'^\s*adminKeys\s*=\s*\[[^\]]*\];', lambda m: block, s, count=1, flags=re.M | re.S)
assert n == 1, "users.nix 里没找到 adminKeys"
if h:
    s, n = re.subn(r'^(\s*passwordHash\s*=\s*)"[^"]*";', lambda m: f'{m.group(1)}"{h}";', s, count=1, flags=re.M)
    assert n == 1, "users.nix 里没找到 passwordHash"
users.write_text(s, encoding="utf-8")

def fix(path, pairs, required=True):
    f = pathlib.Path(path); t = f.read_text(encoding="utf-8"); changed = 0
    for pat, rep in pairs:
        t, n = re.subn(pat, rep, t, flags=re.M); changed += n
    if required and changed == 0:
        raise SystemExit(f"{path}: 没有找到要替换的身份字段")
    f.write_text(t, encoding="utf-8"); return changed

# home-manager 挂在哪个用户上（configuration.nix: home-manager.users.<name> = ...）
fix(sys.argv[2], [(r'^(\s*home-manager\.users\.)[A-Za-z_][A-Za-z0-9_-]*(\s*=)', lambda m: f"{m.group(1)}{name}{m.group(2)}")])
# home-manager 的用户名与家目录（modules/home.nix: home.username / home.homeDirectory）
fix(sys.argv[3], [
    (r'^(\s*home\.username\s*=\s*)"[^"]*";', lambda m: f'{m.group(1)}"{name}";'),
    (r'^(\s*home\.homeDirectory\s*=\s*)"[^"]*";', lambda m: f'{m.group(1)}"/home/{name}";'),
])

# GNOME 变体的自动登录用户名（可选：模块不存在时跳过；存在但没写 autoLogin 也跳过）
gnome = pathlib.Path(sys.argv[5])
if gnome.exists():
    t = gnome.read_text(encoding="utf-8")
    t2, n = re.subn(r'^(\s*user\s*=\s*)"[^"]*";', lambda m: f'{m.group(1)}"{name}";', t, count=1, flags=re.M)
    if n:
        gnome.write_text(t2, encoding="utf-8")
        print(f"已套用本地身份到 gnome.nix autoLogin.user={name}")
    else:
        print("gnome.nix 未包含 autoLogin.user（跳过）")
print(f"已套用本地身份: userName={name}, authorizedKeys={len(keys)} 条, passwordHash={'已替换' if h else '沿用'}; 同步修正 configuration.nix(home-manager.users) 与 home.nix(username/homeDirectory)")
PY
