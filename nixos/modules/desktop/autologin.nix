# #67（2026-12-03，Human 换 RX580 显卡后启用）：台式机 greetd 自动登录。
#
# 为什么单独成模块而不写进 hyprland.nix：hyprland.nix 同时被笔记本（headless）复用，
# 自动登录只应属于台式机。这里由 flake 的 nixosConfigurations."loongarch64" 单独 import。
#
# greetd 的语义（greetd(5)）：initial_session 只在**每次开机后第一次启动 greetd** 时执行；
# 之后崩溃/注销会回到 default_session（tuigreet 登录屏）。所以改完必须重启才生效。
{ ... }:
{
  services.greetd.settings.initial_session = {
    command = "start-hyprland";
    # 部署时由本地身份回填脚本改成真实用户名（公开仓库不写真实用户名）
    user = "user";
  };
}
