# 龙芯笔记本 3A6000（loongarch64-laptop）：打包机 / 二进制缓存节点（#54 / #55 装机，#58 用途，docs/12、docs/13）
#
# 与台式机共用整套基础配置（用户、SSH、nix、桌面），只叠加这几处差异：
{ lib, pkgs, ... }:

{
  networking.hostName = lib.mkForce "loongarch64-laptop";

  # 只有 Wi-Fi 一条进入路径：Realtek RTL8852BE（PCI 10ec:b852），驱动 rtw89_8852be + iwd
  # （与 liveUSB 时期的 /var/lib/iwd/*.psk 文件格式兼容，首次启动自动连上原 SSID；IP 仍由 dhcpcd 取）
  boot.kernelModules = [ "rtw89_8852be" ];
  networking.wireless.iwd.enable = true;
  networking.wireless.iwd.settings.General.EnableNetworkConfiguration = false;
  environment.systemPackages = [ pkgs.iwd pkgs.iw ];

  # 打包机平时不合盖接显示器：greetd 在没有显示器时启动失败，系统会变成 degraded。
  # 需要用笔记本屏幕时改回 true（或在 configuration 里打开）。
  services.greetd.enable = lib.mkForce false;
}
