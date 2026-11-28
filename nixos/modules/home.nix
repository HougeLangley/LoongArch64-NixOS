# home-manager 用户层配置（user）
#
# 对应 Human x86 配置的 home.nix：Caelestia shell 的 home-manager 模块 + 用户级修正。
# 不托管 shell.json（避坑 #26：shell 会自动写回，托管成只读链接会报 Failed to save config）。
{
  config,
  pkgs,
  lib,
  caelestia-shell,
  caelestia-cli,
  caelestia-dots,
  caelestia-hm-module,
  ...
}:

let
  # 给 GTK3 应用清掉 GTK_IM_MODULE，退回 text-input 通道（fcitx5 候选窗主题才渲染）
  noGtkIm =
    pkg: bin:
    pkgs.symlinkJoin {
      name = "${bin}-no-gtkim";
      paths = [ pkg ];
      nativeBuildInputs = [ pkgs.makeWrapper ];
      postBuild = ''
        rm $out/bin/${bin}
        makeWrapper ${pkg}/bin/${bin} $out/bin/${bin} --unset GTK_IM_MODULE
      '';
    };

  keyboardIcon = ../dots/icons/keyboard.svg;
in
{
  imports = [
    (caelestia-hm-module {
      inherit caelestia-shell caelestia-cli;
    })
  ];

  home.username = "user";
  home.homeDirectory = "/home/user";
  home.stateVersion = "26.05";
  # home-manager（26.11）与 nixpkgs（loong-master = 27.05pre）的版本号对不上是预期：
  # 龙芯分支没有对应的 HM 发行版，只能跟 unstable。关掉版本提示，不是掩盖问题。
  home.enableNixpkgsReleaseCheck = false;

  # ---------- Caelestia shell ----------
  # 由 dots 的 execs.lua 在 Hyprland 启动时拉起（`caelestia shell -d`），不用 systemd 服务
  programs.caelestia = {
    enable = true;
    systemd.enable = false;
    cli.enable = true;
  };

  home.packages = with pkgs; [
    xrdb
    (noGtkIm pkgs.firefox "firefox") # 清 GTK_IM_MODULE 走 text-input（fcitx5 主题修复）
  ];

  # ---------- dots 覆写（由 HM 托管，只读链接；dots 本体见下方 activation）----------
  xdg.configFile = {
    "caelestia/hypr-user.lua".source = ../dots/hypr-user.lua;
    "caelestia/hypr-vars.lua".source = ../dots/hypr-vars.lua;
  };

  # fcitx5 托盘图标兜底：fcitx5 发出的图标名在任何图标主题里都不存在 → 残图。
  # 用 Material Symbols 键盘 SVG 补进 hicolor（用户目录优先级最高）。
  # 候选窗主题放用户级副本（store 路径主题发现不稳定，用户目录 100% 生效）。
  xdg.dataFile = {
    "icons/hicolor/scalable/apps/fcitx-pinyin.svg".source = keyboardIcon;
    "icons/hicolor/scalable/apps/fcitx.svg".source = keyboardIcon;
    "icons/hicolor/scalable/apps/fcitx-im.svg".source = keyboardIcon;
    "icons/hicolor/scalable/apps/input-keyboard.svg".source = keyboardIcon;
    "icons/hicolor/scalable/apps/input-keyboard-symbolic.svg".source = keyboardIcon;
    "fcitx5/themes/catppuccin-latte-sky".source =
      "${pkgs.catppuccin-fcitx5}/share/fcitx5/themes/catppuccin-latte-sky";
  };

  # GTK 应用读 dconf 而非环境变量；和会话光标一致
  dconf.settings = {
    "org/gnome/desktop/interface" = {
      cursor-theme = "Bibata-Modern-Ice";
      cursor-size = 24;
    };
  };

  # xdg-desktop-portal 需要 graphical-session.target active；新版 systemd 该 target
  # RefuseManualStart，所以自建一个 BindsTo 它的 target，由 hypr-user.lua 在 hyprland.start 里拉起
  systemd.user.targets.hyprland-session = {
    Unit = {
      Description = "Hyprland compositor session";
      BindsTo = [ "graphical-session.target" ];
      Wants = [ "graphical-session-pre.target" ];
      After = [ "graphical-session-pre.target" ];
    };
  };

  # ---------- 安装 dots 本体（复制而不是链接）----------
  # ~/.config/hypr 必须可写：Caelestia CLI 切配色时会写 hypr/scheme/current.lua，
  # 所以不能用 xdg.configFile 做只读链接。只在目标不存在时复制（用户改过的配置不会被覆盖；
  # 想升级 dots 就删掉对应目录再重新登录，或用 `caelestia update`）。
  home.activation.installCaelestiaDots = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    if [ -n "''${DRY_RUN:-}" ]; then
      echo "would install caelestia dots from ${caelestia-dots}"
    else
      for d in hypr fish foot fastfetch btop micro; do
        if [ ! -e "$HOME/.config/$d" ]; then
          cp -r "${caelestia-dots}/$d" "$HOME/.config/$d"
        fi
      done
      if [ ! -e "$HOME/.config/Thunar" ]; then
        cp -r "${caelestia-dots}/thunar" "$HOME/.config/Thunar"
      fi
      if [ ! -e "$HOME/.config/starship.toml" ]; then
        cp "${caelestia-dots}/starship.toml" "$HOME/.config/starship.toml"
      fi
      mkdir -p "$HOME/.config/caelestia" "$HOME/Pictures/Wallpapers"
    fi
  '';
}
