# 字体：中英文 + 等宽 + 图标字体，以及 fontconfig 默认字体
#
# 清单来自 Human x86_64 配置与 Caelestia dots manifest（fonts 组件：noto-cjk / noto-emoji）。
# Caelestia Shell 自带 material-symbols / rubik / Nerd Font 的私有 fontconfig，
# 这里装的系统字体给普通应用用。
{
  pkgs,
  ...
}:

{
  fonts.packages = with pkgs; [
    noto-fonts
    noto-fonts-cjk-sans
    noto-fonts-cjk-serif
    noto-fonts-color-emoji
    nerd-fonts.jetbrains-mono
    nerd-fonts.fira-code
    nerd-fonts.caskaydia-cove
    material-symbols
    rubik
    wqy_microhei
    wqy_zenhei
  ];

  fonts.fontconfig.defaultFonts = {
    sansSerif = [ "WenQuanYi Micro Hei" "Noto Sans CJK SC" ];
    serif = [ "WenQuanYi Zen Hei" "Noto Serif CJK SC" ];
    monospace = [ "FiraCode Nerd Font Mono" "WenQuanYi Micro Hei Mono" ];
    emoji = [ "Noto Color Emoji" ];
  };
}
