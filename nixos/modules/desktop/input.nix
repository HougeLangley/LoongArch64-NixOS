# 中文输入法：fcitx5 + 拼音（Wayland text-input 前端）
#
# 与 Human x86_64 配置一致。GTK3 应用若候选窗主题不渲染，用 home.nix 里的 noGtkIm 包装
# 清掉 GTK_IM_MODULE 退回 text-input 通道（避坑记录 #?）。
{
  pkgs,
  ...
}:

{
  i18n.inputMethod = {
    enable = true;
    type = "fcitx5";
    fcitx5 = {
      waylandFrontend = true;
      addons = with pkgs; [
        qt6Packages.fcitx5-chinese-addons # 拼音 / 双拼 / 五笔 / 云拼音
        qt6Packages.fcitx5-configtool
        catppuccin-fcitx5
        # WowType：Human 指定的输入法（官方仓库 v0.7.14 源码构建，packages/wowtype）；
        # 引擎 .so + addon/inputmethod 配置在包内 lib/fcitx5 与 share/fcitx5，由本列表挂进 fcitx5 的搜索路径
        (callPackage ../../packages/wowtype { })
      ];
    };
  };

  # 环境变量：PAM 层全局注入，所有会话生效
  environment.variables = {
    GTK_IM_MODULE = "fcitx";
    QT_IM_MODULES = "wayland;fcitx";
    XMODIFIERS = "@im=fcitx";
    SDL_IM_MODULE = "fcitx";
    GLFW_IM_MODULE = "ibus";
  };
}
