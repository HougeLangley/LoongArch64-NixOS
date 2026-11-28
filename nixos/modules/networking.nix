# 网络、防火墙、SSH 远程登录
#
# 本机只有一块有线网卡（Realtek RTL8111/8168，驱动 r8169），插网线自动 DHCP 上网。
# 桌面阶段仍然保留 dhcpcd 而没有换 NetworkManager（Human x86 配置用的是 NM）：这台机器
# 只有远程 SSH 一条进入路径，dhcpcd 已经在跑并且验证过；换 NM 要经过一次「切换后网络是否
# 还能起来」的赌局，收益只是 Caelestia shell 的网络小组件能显示状态。等本地接上屏幕、
# 确认可以物理登录之后再切换，切换时用 nixos-rebuild test + 定时回滚兜底。
# 需要固定 IP 的话，见文末注释。
{
  lib,
  ...
}:

{
  # 有线网卡 DHCP 自动获取地址（NixOS 默认用 dhcpcd）
  networking.useDHCP = lib.mkDefault true;

  # 开启防火墙，默认拒绝入站；SSH 端口由下面 services.openssh.openFirewall 自动放行
  networking.firewall.enable = true;

  # 固定 IP 示例（不用 DHCP 时把 useDHCP 关掉，再打开这段，地址按实际网络改）：
  # networking.useDHCP = false;
  # networking.interfaces.enp2s0.ipv4.addresses = [
  #   { address = "192.168.50.14"; prefixLength = 24; }
  # ];
  # networking.defaultGateway = "192.168.50.1";
  # networking.nameservers = [ "192.168.50.1" "223.5.5.5" ];

  # ---------- SSH ----------
  services.openssh = {
    enable = true;
    openFirewall = true; # 自动在防火墙放行 22 端口
    settings = {
      # 只允许公钥登录，禁止密码登录（防暴力破解）
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      # root 只能用密钥登录（NixOS 默认值，写明以免误改成 "yes"）
      PermitRootLogin = "prohibit-password";
      X11Forwarding = false;
    };
  };
}
