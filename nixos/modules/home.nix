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

  # Firefox + 官方 zh-CN 界面语言包（apps.nix 里的同一个包）
  firefox-zh-cn = pkgs.callPackage ../packages/firefox-zh-cn { };
  # 名为 adw-gtk3-dark 的真实深色主题（Caelestia 写的主题名 → Adwaita-dark）
  adw-gtk3-dark-compat = pkgs.callPackage ../packages/adw-gtk3-dark-compat { };

  # fcitx5 默认输入法列表：键盘 + 拼音 + WowType，默认拼音。
  # 开机即可用、不用手工加输入法。文件是可写的普通文件（不托管成只读链接——fcitx5 会写回它，避坑 #26 同类问题）。
  fcitx5Profile = pkgs.writeText "fcitx5-profile" ''
    [Groups/0]
    # Group Name
    Name=Default
    # Layout
    Default Layout=us
    # Default Input Method
    DefaultIM=pinyin

    [Groups/0/Items/0]
    # Name
    Name=keyboard-us
    # Layout
    # Layout=

    [Groups/0/Items/1]
    # Name
    Name=pinyin
    # Layout
    # Layout=

    [Groups/0/Items/2]
    # Name
    Name=wowtype
    # Layout
    # Layout=

    [GroupOrder]
    0=Default
  '';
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
    (noGtkIm firefox-zh-cn "firefox") # 清 GTK_IM_MODULE 走 text-input（fcitx5 主题修复）
  ];

  # ---------- GTK 主题（#25：Thunar 深色模式可读）----------
  # 根因：会话里没有 xsettings 守护进程、也没有 gtk-3.0/settings.ini，GTK3 根本读不到 Caelestia 写进 dconf 的
  # gtk-theme，回退到内置浅色 Default 主题（黑字），而 Caelestia 写的 thunar.css 把背景刷成深色 → 黑字黑底。
  # 这里用 home-manager 的 gtk 模块写 settings.ini，让 GTK3/GTK4 明确使用名为 adw-gtk3-dark 的真实深色主题
  # （packages/adw-gtk3-dark-compat = Adwaita-dark），并声明 prefers-dark。
  gtk = {
    enable = true;
    theme = {
      name = "adw-gtk3-dark";
      package = adw-gtk3-dark-compat;
    };
    iconTheme = {
      name = "Papirus";
      package = pkgs.papirus-icon-theme;
    };
    gtk3.extraConfig.gtk-application-prefer-dark-theme = true;
    gtk4.extraConfig.gtk-application-prefer-dark-theme = true;
  };

  # ---------- Telegram：OpenGL 加速的声明式保险（#64，Human 根因）----------
  # Human 实测：关闭 Telegram「高级 → 实验性 → OpenGL 加速」后 GPU 挂起（amdgpu ring gfx timeout）归零。设置项存在
  # tdata（随用户数据保留，升级不重置）。这里再用用户级 desktop 条目覆盖系统条目（同 id org.telegram.desktop），
  # 给 Telegram 进程加 LIBGL_ALWAYS_SOFTWARE=1：Mesa 强制软件 GL，即便有人重新打开 OpenGL 也不会再碰 amdgpu。
  # 用 xdg.dataFile 直接写 desktop 文件（同 id org.telegram.desktop.desktop 覆盖系统条目；
  # HM 的 xdg.desktopEntries 在这版 HM 里没有产出文件，实测 2026-12-02）。
  xdg.dataFile."applications/org.telegram.desktop.desktop".text = ''
    [Desktop Entry]
    Name=Telegram
    Exec=env LIBGL_ALWAYS_SOFTWARE=1 Telegram -- %U
    Icon=org.telegram.desktop
    Type=Application
    Terminal=false
    Categories=Network;InstantMessaging;
    StartupWMClass=telegramdesktop
    Actions=quit

    [Desktop Action quit]
    Name=Quit Telegram
    Exec=Telegram -quit
  '';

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
    # #60：classicui.conf 配置的是 mocha-blue（深色），漏装会回退默认主题——微信等所有应用的候选窗都受影响
    "fcitx5/themes/catppuccin-mocha-blue".source =
      "${pkgs.catppuccin-fcitx5}/share/fcitx5/themes/catppuccin-mocha-blue";
  };

  # GTK 应用读 dconf 而非环境变量；和会话光标一致
  # GNOME 桌面（#80 Human 需求）：五个扩展 + Flat Remix 主题。
  # 系统级 gsettings overrides 只是默认值，用户已有 dconf 会覆盖，所以在用户层显式写；
  # 对 Hyprland/Caelestia 变体无副作用（只是无人读取的 GNOME 偏好）。
  dconf.enable = true;
  dconf.settings."org/gnome/shell" = {
    disable-user-extensions = false;
    enabled-extensions = [
      "appindicatorsupport@rgcjonas.gmail.com"
      "user-theme@gnome-shell-extensions.gcampax.github.com"
      "dash-to-dock@micxgx.gmail.com"
      "caffeine@patapon.info"
      "clipboard-indicator@tudmotu.com"
      "globalmenu@ShiroOSL.github.io"
    ];
  };
  dconf.settings."org/gnome/shell/extensions/user-theme" = { name = "Flat-Remix-Dark"; };
  dconf.settings."org/gnome/desktop/interface" = {
    gtk-theme = lib.mkForce "Flat-Remix-GTK-Blue-Dark";
    icon-theme = lib.mkForce "Flat-Remix-Blue-Dark";
  };
  dconf.settings."org/gnome/desktop/wm/preferences" = { theme = "Flat-Remix-Dark"; };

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
      # fastfetch 不在列表里：Human 2026-12-04 要求用 fastfetch 默认样式（不要 Caelestia 头部）
      for d in hypr fish foot btop micro; do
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
      # fastfetch：若配置仍是 Caelestia dots 复制的原版（含 caelestia 字样），删掉它让 fastfetch
      # 回到自带默认样式；用户自己改过的（不含该字样的）不动。
      if [ -f "$HOME/.config/fastfetch/config.jsonc" ] && grep -q -i caelestia "$HOME/.config/fastfetch/config.jsonc"; then
        rm -rf "$HOME/.config/fastfetch"
        echo "fastfetch: removed Caelestia dots config, fallback to default style"
      fi
    fi
  '';

  # ---------- fcitx5 默认输入法列表（#25：开机即可用拼音 / WowType）----------
  # 规则：profile 不存在 → 写入默认；存在但只是 fcitx5 自动生成的「仅 keyboard-us」原样 → 备份后替换；
  # 用户已自己加过别的输入法 → 不动（日志提示）。只在文件可写的普通路径上操作，不用只读链接。
  home.activation.setupFcitx5Profile = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    if [ -n "''${DRY_RUN:-}" ]; then
      echo "would set up fcitx5 profile from ${fcitx5Profile}"
    else
      f="$HOME/.config/fcitx5/profile"
      mkdir -p "$HOME/.config/fcitx5"
      if [ ! -e "$f" ]; then
        cp "${fcitx5Profile}" "$f"; chmod 600 "$f"
        echo "fcitx5: created default profile (keyboard-us, pinyin, wowtype)"
      elif ! grep -q "^Name=pinyin" "$f" && ! grep -q "^Name=wowtype" "$f" \
           && [ "$(grep -c '^\[Groups/0/Items/' "$f")" = "1" ] && grep -q "^Name=keyboard-us" "$f"; then
        cp -p "$f" "$f.bak.$(date +%Y%m%d%H%M%S)"
        cp "${fcitx5Profile}" "$f"; chmod 600 "$f"
        echo "fcitx5: replaced pristine default profile (keyboard-us only) with keyboard-us, pinyin, wowtype (backup kept)"
      else
        echo "fcitx5: profile already customized, left untouched ($f)"
      fi
    fi
  '';
}
