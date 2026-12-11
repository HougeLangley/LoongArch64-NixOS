# 用户：user（管理员）+ root
#
# 密码：按 Human 指定值设置，只以 sha512-crypt 哈希进仓库（openssl passwd -6 生成），
# 明文不出现在任何文件、文档或提交历史。用 hashedPassword（不是 initialHashedPassword）
# 是为了在已建好的账号上也生效：每次系统激活都会把哈希写回，日常 passwd 改的密码会在
# 下次 nixos-rebuild 时被覆盖——想改密码就改这里的哈希。
#
# SSH 策略（本卡决定）：root 与普通用户都只允许公钥登录，禁止密码登录（networking.nix）。
# 公钥不再入库（#42 隐私整改）：仓库里不含任何真实公钥，部署者把自己的公钥填进下面的 adminKeys。
# **远程部署前必做**：用 scripts/apply-local-identity.sh 套上你自己的用户名/公钥/密码哈希（身份文件只放目标机本地），
# 再用 scripts/check-identity-before-switch.sh 自检——否则 nixos-rebuild 会创建新用户 user 且 SSH 无公钥，远程当场失联。
{
  pkgs,
  ...
}:

let
  userName = "user";

  # 在此填入你自己的公钥（~/.ssh/id_*.pub 的整行内容），每行一个字符串，形如：
  #   "ssh-ed25519 AAAA…（公钥正文） 你@你的主机"
  #   "ssh-rsa AAAA…（公钥正文） 你@你的主机"
  # 钥匙类型：2026-12-11 在台式机上复测，ED25519 公钥可以正常登录（当时的客户端与服务端都是 OpenSSH 10.6）；
  # 早先「ed25519 被拒」是装机时 liveUSB 上旧客户端的问题（docs/00 §SSH）。每把钥匙的注释写清是谁，便于按日志归因（docs/26）。
  # 留空 = 只能从控制台登录（SSH 只允许公钥登录，见 networking.nix）。
  adminKeys = [ ];

  # Human 指定的密码（明文由 Human 在总卡给出，不入库、不进文档）
  passwordHash = "$6$vEUGdHj.cShl2iDP$Jgtx1UeY40uUm6J8xUlQQ9pDvH4AsAqSmbNCXLHta23zJ8LlrySrT2ei8BBlkodMPZazTw/.lfiJDNy67Rk0d1";
in
{
  users.users.${userName} = {
    isNormalUser = true;
    description = "管理员";
    # wheel: sudo；video/input: 桌面会话需要的设备权限；docker: 免 sudo 用 Docker
    extraGroups = [
      "wheel"
      "video"
      "input"
      "docker"
    ];
    shell = pkgs.fish;
    openssh.authorizedKeys.keys = adminKeys;
    hashedPassword = passwordHash;
  };

  # root 同一组公钥（仅密钥直登），密码同样按 Human 指定值（控制台用）
  users.users.root = {
    openssh.authorizedKeys.keys = adminKeys;
    hashedPassword = passwordHash;
  };
}
