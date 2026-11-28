# 网络、防火墙、SSH 远程登录
#
# 本机只有一块有线网卡（Realtek RTL8111/8168，驱动 r8169），插网线自动 DHCP 上网。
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
