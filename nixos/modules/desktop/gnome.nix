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
