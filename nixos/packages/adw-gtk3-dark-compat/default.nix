# adw-gtk3-dark 的龙芯可用替代：把 GNOME 的 Adwaita-dark 以同名提供
#
# 背景：Caelestia dots 的 GTK 组件要求 adw-gtk3 主题，Caelestia CLI 切配色时会
# `dconf write … gtk-theme 'adw-gtk3-dark'` 并写入 gtk.css / thunar.css 覆盖（把背景刷成深色）。
# nixpkgs 的 adw-gtk3 要用 dart-sass 编译，而 dart-sass 在龙芯没有包 → 系统里没有任何主题，
# GTK 回退到内置浅色「Default」主题（黑字），叠加 Caelestia 刷的深色背景后 Thunar 文字不可读
# （docs/07 §11.2 的根因）。
# 做法：gnome-themes-extra（纯数据包，龙芯直接命中缓存）自带 Adwaita-dark（深色、浅色文字），
# 这里把它以 "adw-gtk3-dark" 的名字链接出来，让 Caelestia 写的主题名能解析到一个真实的深色主题，
# 不改 Caelestia CLI 的行为。
{
  lib,
  stdenvNoCC,
  gnome-themes-extra,
}:

stdenvNoCC.mkDerivation {
  pname = "adw-gtk3-dark-compat";
  version = "1.0";
  dontUnpack = true;
  dontBuild = true;
  preferLocalBuild = true;
  allowSubstitutes = false;
  installPhase = ''
    runHook preInstall
    mkdir -p $out/share/themes
    ln -s ${gnome-themes-extra}/share/themes/Adwaita-dark $out/share/themes/adw-gtk3-dark
    runHook postInstall
  '';
  meta = {
    description = "Provides the theme name adw-gtk3-dark as a symlink to Adwaita-dark (LoongArch64 compat)";
    license = lib.licenses.lgpl21Plus;
    platforms = lib.platforms.linux;
  };
}
