# 用户：user（管理员）+ root
#
# 密码：按 Human 指定值设置，只以 sha512-crypt 哈希进仓库（openssl passwd -6 生成），
# 明文不出现在任何文件、文档或提交历史。用 hashedPassword（不是 initialHashedPassword）
# 是为了在已建好的账号上也生效：每次系统激活都会把哈希写回，日常 passwd 改的密码会在
# 下次 nixos-rebuild 时被覆盖——想改密码就改这里的哈希。
#
# SSH 策略（本卡决定）：root 与普通用户都只允许公钥登录，禁止密码登录（networking.nix）。
# 公钥来自 host 机的 ~/.ssh/id_ed25519.pub 与 id_rsa.pub（公钥可公开）。
{
  pkgs,
  ...
}:

let
  userName = "user";

  adminKeys = [
    "ssh-ed25519 AAAA_PLACEHOLDER_FILL_IN_YOUR_OWN_PUBLIC_KEY user@host"
    "ssh-rsa AAAA_PLACEHOLDER_FILL_IN_YOUR_OWN_PUBLIC_KEY user@host"
  ];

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
