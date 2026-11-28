# 桌面：Hyprland 合成器 + 登录链（greetd → cage → foot → tuigreet）+ 门户 + 桌面基础服务
#
# 结构照搬 Human 的 x86_64 NixOS 配置（见 zip《安装：一步到位部署》§2.2），并沿用避坑记录：
#   #47 greetd 的 command 必须写成单行双引号（多行字符串进 config.toml 会解析崩 → 黑屏），
#       cage 不分配 PTY，所以要用 foot 包一层给 tuigreet 终端；
#   #11 xdg-desktop-portal 需要 graphical-session.target active —— 这里用 NixOS 的 programs.hyprland
#       默认 uwsm 方式启动（start-hyprland），由 uwsm 激活会话 target；用户层再补一个
#       hyprland-session.target（见 modules/home.nix），双保险。
{
  lib,
  pkgs,
  ...
}:

let
  # tuigreet 0.11.2 的依赖 utmp-raw 0.4.0 没有 loongarch64 的 cfg 分支，直接 compile_error!。
  # 龙芯是 LP64、glibc 用通用 utmp 布局（64 位 ut_session/tv），和 aarch64 同一组（crate 里的 x64.rs），
  # 所以只需把 loongarch64 加进 aarch64 那一组。补丁见 patches/utmp-raw-loongarch64.patch。
  # 打补丁的位置是 vendored 依赖目录（cargoPatches 只适用于补 crate 自身源码，见 nixpkgs 手册）。
  utmpRawPatch = ../../patches/utmp-raw-loongarch64.patch;
  tuigreet-loongarch64 = pkgs.tuigreet.overrideAttrs (
    old: {
      cargoDeps = old.cargoDeps.overrideAttrs (
        oldVendor: {
          # 追加而不是覆盖：vendor 目录的构建本来就要 fetch-cargo-vendor-util / cargo 在 nativeBuildInputs 里
          nativeBuildInputs = (oldVendor.nativeBuildInputs or [ ]) ++ [ pkgs.patch ];
          # 注意：这个 vendor 目录是 runCommand 派生项，runCommand 不会执行 postBuild（目标机实测，
          # 加了 postBuild 悄悄不生效），所以要接在 buildCommand 后面
          buildCommand = ''
            ${oldVendor.buildCommand}
            patch -p1 -d "$out/source-registry-0/utmp-raw-0.4.0" < ${utmpRawPatch}
          '';
        }
      );
    }
  );

  # greetd 默认会话（★ 单行）：
  #   cage -s  : Kiosk 合成器里跑一个 foot 终端，承载 tuigreet
  #   tuigreet : 文本登录界面；--cmd start-hyprland 是 programs.hyprland（uwsm）提供的启动脚本
  greetdCommand = "${pkgs.cage}/bin/cage -s -- ${pkgs.foot}/bin/foot -F -f 'monospace:size=14' -- ${tuigreet-loongarch64}/bin/tuigreet --time --asterisks --cmd start-hyprland";
in
{
  # ---------- 合成器 ----------
  programs.hyprland = {
    enable = true;
    # 用 uwsm 管理会话：提供 `start-hyprland` 启动脚本（greetd 的 --cmd 用的就是它），
    # 并由它激活 graphical-session.target（xdg-desktop-portal 依赖）。这版 nixpkgs 的
    # withUWSM 默认是 false，必须显式打开，否则登录时找不到 start-hyprland。
    withUWSM = true;
  };

  # ---------- 门户（文件选择器 / 屏幕共享）----------
  xdg.portal = {
    enable = true;
    extraPortals = [ pkgs.xdg-desktop-portal-gtk ];
  };

  # ---------- 登录 ----------
  services.greetd = {
    enable = true;
    settings.default_session = {
      command = greetdCommand;
      user = "greeter";
    };
  };

  # ---------- 权限 / 密钥环 ----------
  security.polkit.enable = true;
  security.pam.services.greetd.enableGnomeKeyring = true;
  services.gnome.gnome-keyring.enable = true;
  environment.systemPackages = [ pkgs.polkit_gnome ];

  # ---------- 输入 / 存储 / 文件管理 ----------
  services.libinput.enable = true;
  services.udisks2.enable = true;
  services.gvfs.enable = true;
  services.tumbler.enable = true;
  programs.thunar = {
    enable = true;
    plugins = with pkgs; [
      thunar-archive-plugin
      thunar-volman
    ];
  };
  programs.dconf.enable = true;
  # qt.enable 把 profile 里的 Qt 插件目录注入 QT_PLUGIN_PATH（qtengine 平台主题插件靠它被找到，避坑 #44）。
  # 注意：这台 nixpkgs 上选项叫 qt.enable（Human 配置里的 programs.qt.enable 是旧名，已不存在）。
  qt.enable = true;
  # Caelestia 的 Qt 平台主题插件（dots 也会在 Hyprland 会话里注入这个变量；这里全局再设一次，
  # 让非 Hyprland 启动的 Qt 程序也用同一主题）
  environment.sessionVariables.QT_QPA_PLATFORMTHEME = "qtengine";
  environment.sessionVariables.NIXOS_OZONE_WL = "1"; # Electron 应用走 Wayland（避坑 #40）

  # ---------- 其他桌面服务（Human x86 配置同款）----------
  services.upower.enable = true;
  services.avahi = {
    enable = true;
    nssmdns4 = true;
    openFirewall = true;
  };
  services.samba-wsdd.enable = true;

  # 录屏：官方 NixOS 模块会建带特权的 wrapper（避坑 #30：不要靠 setcap）
  programs.gpu-screen-recorder.enable = true;
  # nix-ld（让非 Nix 构建的二进制找到动态库）在龙芯上不可构建：nix-ld 2.0.7 自带的 nolibc 头文件
  # 用到只在部分架构声明的 _auxv，loongarch64 缺失，C 部分编译失败。对龙芯机器意义也不大
  # （x86 预编译二进制本来就不能跑），先不启用；已记入上游反馈素材。

  # Docker（Human 自托管 Firecrawl 等服务用）
  virtualisation.docker.enable = true;
}
