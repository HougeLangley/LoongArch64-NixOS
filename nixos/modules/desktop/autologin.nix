# 台式机的自动登录：两处开关，默认都关。
#
# 一、GNOME（GDM）的自动登录——维护窗口内的临时设置（#110，2026-12-11）。
#   Human 2026-12-04 出于隐私把 gnome.nix 里的开关关掉了；2026-12-11 说维护窗口那几天不用这台机器，可以临时打开。
#   公开仓库里这个值保持 false。打开的方法：只在台式机的部署树里把下面 maintenanceWindowAutoLogin 改成 true
#   （本地修改，不入库；同步部署树之后要重新改），再经部署门槛（docs/22-deploy-gate.md）切换。
#   登录的用户名沿用 gnome.nix 里 services.displayManager.autoLogin.user 的值（由本地身份回填脚本改成真实用户名）。
#   窗口结束时由青岚负责改回 false 再切换一次（PMO 指定）；步骤与待办见 docs/26-desktop-access.md。
#   这里的值用 mkForce：它优先于 gnome.nix 里的那一份，改这一个地方就够。
#
# 二、Hyprland（greetd）的自动登录（#67，2026-12-03，Human 换 RX580 显卡后启用）。
#   为什么单独成模块而不写进 hyprland.nix：hyprland.nix 同时被笔记本（headless）复用，自动登录只应属于台式机。
#   greetd 这一部分只由 flake 里带自动登录的变体（loongarch64-heavy）导入；上面的 GDM 开关由 configuration.nix 导入，
#   对不用 GDM 的机器没有作用。
#   greetd 的语义（greetd(5)）：initial_session 只在**每次开机后第一次启动 greetd** 时执行；之后崩溃/注销会回到
#   default_session（tuigreet 登录屏）。所以改完必须重启才生效。
{ lib, ... }:

let
  # 维护窗口的临时开关：公开仓库里是 false；要打开时只在台式机的部署树里改成 true（见上面的说明）
  maintenanceWindowAutoLogin = false;
in
{
  # 一、GNOME（GDM）的自动登录
  services.displayManager.autoLogin.enable = lib.mkForce maintenanceWindowAutoLogin;

  # 二、Hyprland（greetd）的自动登录
  services.greetd.settings.initial_session = {
    command = "start-hyprland";
    # 部署时由本地身份回填脚本改成真实用户名（公开仓库不写真实用户名）
    user = "user";
  };
}
