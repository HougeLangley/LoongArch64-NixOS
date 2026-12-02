# 应用清单（系统级）：Human x86_64 配置 + Caelestia dots manifest 里，龙芯上实测能构建的那部分
#
# 排除项及原因（全部是 nix build --dry-run 实测，不是猜的）：
#   - qq / wechat / qqmusic：nixpkgs 里是 x86_64 预编译二进制，龙芯无包（docs/06 §7「暂不可行」）
#   - google-chrome / obsidian / android-studio / localsend / godot_4：预编译二进制或 meta 不含 loongarch64
#   - libreoffice-*（nixpkgs 默认版）：构建依赖 openjdk-minimal-jre-21，龙芯无 openjdk 包；
#     heavy 变体已接入无 Java 版（nixos/packages/libreoffice-loongarch64，#51/#52）
#   - obs-studio：包自身 meta.platforms 不含 loongarch64
#   - adw-gtk3：构建依赖 dart-sass（预编译二进制，龙芯无包）→ GTK 应用用默认 Adwaita 主题
#   - steam：客户端 x86 预编译（docs/06 §1.3）
#   - chromium（以及一切 Electron 应用）：Chromium 构建系统的 target_cpu 只认 x64/x/arm/arm64，
#     没有 loongarch64，nixpkgs 评估阶段就报 "no chromium Rosetta Stone entry for cpu: loongarch64"
#   - mpv / yt-dlp：yt-dlp 的 postPatch 用 deno（龙芯无包），mpv 默认包装带 yt-dlp；
#     这里用关掉 YouTube 支持的无脚本 mpv
#   - hermes-agent / Firecrawl / ZeroTier：范围待 Human 定（docs/06 §7），先不进配方
# thunderbird / krita / telegram-desktop 可用但要本地重编译数小时，放在 heavy-apps.nix 的
# specialisation 里按需构建（见 configuration.nix）。
{
  pkgs,
  ...
}:

let
  # Firefox + 官方 zh-CN 语言包（nixpkgs 源码构建的 firefox 不带语言包，界面只会是英文）
  firefox-zh-cn = pkgs.callPackage ../../packages/firefox-zh-cn { };
  # 名为 adw-gtk3-dark 的真实深色主题（Caelestia 写的主题名能解析，Thunar 深色模式可读；docs/07 §11.2）
  adw-gtk3-dark-compat = pkgs.callPackage ../../packages/adw-gtk3-dark-compat { };
  # WowType（Human 指定的 fcitx5 输入法）：包里既有引擎（share/fcitx5 + lib/fcitx5）也有设置程序 wowtype-config
  wowtype = pkgs.callPackage ../../packages/wowtype { };
  # DSH 桌面启动器（#39）：独立 Firefox 应用窗口打开 DeepSeek Harness Web GUI；与上面的 firefox-zh-cn 同一份 Firefox。
  # 放主系统而不是 heavy 变体：它只是一个脚本 + profile 模板 + .desktop，几十 KB，却是 Human 点名的"桌面一键打开 DSH"入口；
  # DSH 服务端本体不在闭包里（见 packages/dsh-launcher 的说明：启动器会拉起 PATH 里的 dsh）。
  dsh-launcher = pkgs.callPackage ../../packages/dsh-launcher { firefox = firefox-zh-cn; };
in

{
  programs.fish.enable = true;

  environment.systemPackages = with pkgs; [
    # 浏览 / 办公 / 阅读
    firefox-zh-cn
    dsh-launcher # DSH 桌面入口（Firefox 应用窗口，#39）
    nodejs # DSH 服务端是 Node 程序（engines: ^24.22.3；nixpkgs nodejs 24.22.3），`dsh` 本体按 npm 全局方式装在用户 ~/.local（#39）
    kdePackages.okular
    kdePackages.gwenview
    kdePackages.kate
    kdePackages.kimageformats # gwenview / okular 的图像格式配套（docs/06 验收补充项）
    qtengine # Caelestia 的 Qt 平台主题插件（避坑 #44，必装）

    # 媒体
    vlc
    smplayer
    # 无脚本、无 YouTube 集成的包装：默认包装经 yt-dlp 间接依赖 deno（龙芯无包），
    # 导致 mpv / yt-dlp 在龙芯上都评估不过——这也是一条该反馈 nixpkgs 的发现
    (pkgs.mpv.override {
      scripts = [ ];
      youtubeSupport = false;
    })

    # 压缩 / 文件
    _7zz
    file-roller

    # 桌面工具（Caelestia dots manifest 与 Human 配置）
    foot
    fastfetch
    btop
    htop
    micro
    starship
    eza
    zoxide
    direnv
    jq
    lazygit
    bat
    ripgrep
    ydotool
    hyprpicker
    xdg-user-dirs
    trash-cli
    grim
    slurp
    swappy
    wl-clipboard
    cliphist
    fuzzel
    libnotify
    gammastep
    pwvucontrol
    brightnessctl
    ddcutil
    lm_sensors
    polkit_gnome
    papirus-icon-theme
    bibata-cursors

    # GTK 主题：adw-gtk3-dark（龙芯兼容版 = Adwaita-dark），配合 home-manager 写的 gtk-3.0/settings.ini
    adw-gtk3-dark-compat

    # WowType 输入法设置程序（引擎本体由 i18n.inputMethod.fcitx5.addons 挂进 fcitx5，见 input.nix）
    wowtype
  ];
}
