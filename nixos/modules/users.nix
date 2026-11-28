# 用户：一个可登录的普通用户（有 sudo 权限）+ root 的 SSH 公钥
#
# 登录方式：SSH 用公钥（下面 adminKeys）；SSH 禁止密码登录（见 networking.nix），
# 本机控制台则用首次密码登录。换人使用时，把 adminKeys 换成你自己的公钥
# （cat ~/.ssh/id_ed25519.pub），首次密码哈希也换成自己的。
{
  lib,
  ...
}:

let
  # 普通用户名（登录名）。想换名字改这里即可。
  userName = "user";

  # 管理员的 SSH 公钥列表（公钥可以公开，写进仓库没有安全问题）。
  # 来自 host 机的 ~/.ssh/*.pub：ed25519 为主，rsa 兼容旧客户端。
  adminKeys = [
    "ssh-ed25519 AAAA_PLACEHOLDER_FILL_IN_YOUR_OWN_PUBLIC_KEY user@host"
    "ssh-rsa AAAA_PLACEHOLDER_FILL_IN_YOUR_OWN_PUBLIC_KEY user@host"
  ];
in
{
  users.users.${userName} = {
    isNormalUser = true;
    description = "管理员";
    # wheel 组成员可以用 sudo（sudo 时要输密码）
    extraGroups = [ "wheel" ];
    openssh.authorizedKeys.keys = adminKeys;

    # 首次创建用户时写入的密码（sha512-crypt 哈希，不是明文；NixOS 只在用户第一次创建时应用，
    # 之后用 passwd 改即可，改这里不会覆盖已有密码）。
    # 生成自己的哈希：openssl passwd -6
    initialHashedPassword = "$6$VIgUFd3oHx94GDds$JXqnzFLZnzNhrkrUDxtTmpRKrQqPPgHzVoTAIC9Bel70Epiq3.VuuLGZj1.uRwp71WdQfPJQxziSxZXx9QBEU.";
  };

  # root 也放同一组公钥，方便 ssh root@... 直接登录（仅密钥，禁止密码）。
  # 不需要 root 直登的话，删掉这一行即可。
  users.users.root.openssh.authorizedKeys.keys = adminKeys;

  # 允许 passwd 等命令直接改密码（NixOS 默认 true）
  users.mutableUsers = lib.mkDefault true;

  # wheel 组 sudo 需要密码（NixOS 默认 true，写明以免误关）
  security.sudo.wheelNeedsPassword = lib.mkDefault true;
}
