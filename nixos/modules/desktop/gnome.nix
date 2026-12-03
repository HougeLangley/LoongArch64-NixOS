# GNOME 桌面变体（#80）：在台式机上启用完整 GNOME（GDM + gnome-session + 全套组件），
# 与 Hyprland/Caelestia 变体并存（各自独立的 nixosConfiguration），greetd 关闭、GDM 接管登录。
#
# 用法：nix build .#nixosConfigurations.loongarch64-gnome.config.system.build.toplevel
#       sudo nixos-rebuild switch --flake .#loongarch64-gnome
{ lib, pkgs, ... }:
{
  # 显示管理器：GDM（GNOME 默认；与 hyprland 变体的 greetd 互斥）
  services.displayManager.gdm.enable = lib.mkForce true;
  services.greetd.enable = lib.mkForce false;

  # 网络（R13 修复）：GNOME 依赖 NetworkManager。原配置用 dhcpcd 管有线口，切 GNOME 后
  # 两个守护进程抢设备、NM 没接管 → 台式机切完即断网失联（2026-12-03 实测事故）。
  # 这里让 NM 唯一接管，显式关掉 dhcpcd，并在 NM 里为有线口开 autoconnect（默认行为）。
  networking.networkmanager.enable = true;
  networking.useDHCP = lib.mkForce false; # 交给 NM 做 DHCP，避免 dhcpcd 并发管理
  # 声明式有线连接（白砚 #80 验收退回：NM 运行时自建的 profile 只存在 /var/run，重启即丢）。
  # ensureProfiles 会写到 /etc/NetworkManager/system-connections/，重启后自动激活。
  networking.networkmanager.ensureProfiles.profiles."wired-enp2s0" = {
    connection = {
      id = "wired-enp2s0";
      type = "ethernet";
      "interface-name" = "enp2s0";
      autoconnect = true;
    };
    ipv4.method = "auto";
    ipv6.method = "auto";
  };

  # 恢复「开机即桌面」（原 Caelestia 变体有 autologin；GDM 同样支持）。
  # user 用占位 "user"，部署时由 scripts/apply-local-identity.sh 替换为真实用户名。
  services.displayManager.autoLogin = {
    enable = true;
    user = "user";
  };

  # 桌面会话：完整 GNOME（gnome-shell + mutter + 核心应用）
  services.desktopManager.gnome.enable = true;

  # 常用组件（GNOME 默认之外、日常需要的少量补充；国产软件由 heavy-apps 变体叠加保留）
  environment.systemPackages = with pkgs; [
    gnome-tweaks
    gnomeExtensions.appindicator
    file-roller
    evince
    eog
    gnome-calculator
    gnome-system-monitor
  ];
}
