# GNOME 桌面变体（#80）：在台式机上启用完整 GNOME（GDM + gnome-session + 全套组件），
# 与 Hyprland/Caelestia 变体并存（各自独立的 nixosConfiguration），greetd 关闭、GDM 接管登录。
#
# 用法：nix build .#nixosConfigurations.loongarch64-gnome.config.system.build.toplevel
#       sudo nixos-rebuild switch --flake .#loongarch64-gnome
{ lib, pkgs, ... }:
{
  # 显示管理器：GDM（GNOME 默认；与 hyprland 变体的 greetd 互斥）
  services.displayManager.gdm.enable = lib.mkForce true;
  services.greetd.enable = lib.mkForce false;

  # 网络（R13 修复）：GNOME 依赖 NetworkManager。切换后系统没有 dhcpcd，NM 也没有持久有线
  # profile（运行时 profile 在 /run/NetworkManager/system-connections/，重启即丢）→ 台式机切完/重启即断网失联（2026-12-03 实测事故）。
  # 这里让 NM 唯一接管，显式关掉 dhcpcd，并在 NM 里为有线口开 autoconnect（默认行为）。
  networking.networkmanager.enable = true;
  networking.useDHCP = lib.mkForce false; # 交给 NM 做 DHCP，避免 dhcpcd 并发管理

  # systemd-coredump 保留上限：MaxUse=2G、KeepFree=20G。含义与取值依据见 docs/19 内核文档的
  # 台式机磁盘一节；2026-12-11 配置，随下一次切换生效。（注：loong-master 已移除 extraConfig
  # 选项，现用 settings.Coredump 属性集写法。）
  systemd.coredump.settings.Coredump = {
    MaxUse = "2G";
    KeepFree = "20G";
  };

  # 用户会话的 GSettings 覆盖要生效，覆盖包必须携带被覆盖键的 schema：gsettings-desktop-schemas
  # （org.gnome.desktop.* 基础键）与 gnome-settings-daemon（电源键）。默认列表为空，不显式列出时
  # 这些覆盖不会编进覆盖包（2026-12-11 实测：第 54 代覆盖包只有 desktop.* 一类）。
  # 覆盖包携带的 schema 来源（基础键 gsettings-desktop-schemas、电源键 gnome-settings-daemon）。
  # 注意：本 nixpkgs+glib 组合上「额外覆盖」机制实测空转（覆盖不进编译库，含主题类默认值），
  # 用户会话默认值改走 dconf 系统数据库（见下方 user 配置档）；此列表保留，为机制将来修复后备用。
  services.desktopManager.gnome.extraGSettingsOverridePackages = [
    pkgs.gsettings-desktop-schemas
    pkgs.gnome-settings-daemon
  ];
  # 声明式有线连接（白砚 #80 验收退回：NM 运行时自建的 profile 只存在 /run/NetworkManager/system-connections/，重启即丢）。
  # NixOS 的 NetworkManager-ensure-profiles.service 每次启动把 profile 生成到
  # /run/NetworkManager/system-connections/ 并 nmcli reload（上游规范位置；nmcli 的 FILENAME 显示为
  # /var/run/…，/var/run 是指向 /run 的符号链接，同一位置，2026-12-11 实机 nmcli 输出核过）。
  networking.networkmanager.ensureProfiles.profiles."wired-enp2s0" = {
    connection = {
      id = "wired-enp2s0";
      type = "ethernet";
      "interface-name" = "enp2s0";
      autoconnect = true;
    };
    ipv4.method = "auto";
    ipv6.method = "auto";
  };

  # 登录方式（Human 2026-12-04 决定：密码登录保护隐私）。
  # 将来需要「系统更新/调试时免登录」把 enable 改成 true 再 switch 即可（user 由部署身份脚本回填）。
  services.displayManager.autoLogin = {
    enable = false;
    user = "user";
  };

  # 桌面会话：完整 GNOME（gnome-shell + mutter + 核心应用）
  services.desktopManager.gnome.enable = true;

  # 常用组件 + GNOME 扩展（Human 2026-12-04 需求：托盘/主题/停靠栏/防休眠/剪贴板）
  environment.systemPackages = with pkgs; [
    gnome-tweaks
    file-roller
    evince
    eog
    gnome-calculator
    gnome-system-monitor
    # 五个扩展（声明式随系统安装；启用由下方 gsettings overrides 完成）
    gnomeExtensions.appindicator        # 托盘图标（QQ/微信需要）
    gnomeExtensions.user-themes         # 允许使用第三方 shell 主题
    gnomeExtensions.dash-to-dock        # 可配置停靠栏
    gnomeExtensions.caffeine            # 防休眠
    gnomeExtensions.clipboard-indicator # 剪贴板历史
    gnomeExtensions.global-menu-for-gnome # 全局菜单（Human 2026-12-10：EGO #10288，uuid globalmenu@ShiroOSL.github.io）
    # Flat Remix 主题（Human 指定：全套 GNOME 主题 + 图标）
    flat-remix-gnome
    flat-remix-icon-theme
    flat-remix-gtk
  ];

  # 系统级 GSettings 默认值（dconf override）：启用扩展 + Flat Remix 主题。
  # 用户在 GNOME 设置里改过的项会覆盖这里的默认值。
  services.desktopManager.gnome.extraGSettingsOverrides = ''
    [org/gnome/shell]
    disable-user-extensions=false
    enabled-extensions=['appindicatorsupport@rgcjonas.gmail.com','user-theme@gnome-shell-extensions.gcampax.github.com','dash-to-dock@micxgx.gmail.com','caffeine@patapon.info','clipboard-indicator@tudmotu.com','globalmenu@ShiroOSL.github.io']
    [org/gnome/shell/extensions/user-theme]
    name='Flat-Remix-Dark'
    [org/gnome/desktop/interface]
    gtk-theme='Flat-Remix-GTK-Blue-Dark'
    icon-theme='Flat-Remix-Blue-Dark'
    color-scheme='prefer-dark'
    [org/gnome/desktop/wm/preferences]
    theme='Flat-Remix-Dark'
  '';

  # GDM 登录界面（greeter）的 GTK/图标主题：用 dconf 的 gdm 配置档设置（nixpkgs 没有 GDM shell 主题选项，
  # 登录界面的 gnome-shell 背景/主题替换不具备声明式入口，见 docs/17 §17.10 已知限制）。
  # 电源策略：关掉空闲自动挂起（登录界面也要保持可远程维护，2026-12-11；接电/电池两种情况都关，见 docs/17）。
  programs.dconf.profiles.gdm.databases = [{
    settings."org/gnome/desktop/interface" = {
      gtk-theme = "Flat-Remix-GTK-Blue-Dark";
      icon-theme = "Flat-Remix-Blue-Dark";
    };
    settings."org/gnome/settings-daemon/plugins/power" = {
      sleep-inactive-ac-type = "nothing";
      sleep-inactive-battery-type = "nothing";
      # 超时是 uint32：裸数字在 dconf 模块转 GVariant 时类型不明，必须显式标类型（lib.gvariant 的构造器名是 mkUint32）
      sleep-inactive-ac-timeout = lib.gvariant.mkUint32 0;
      sleep-inactive-battery-timeout = lib.gvariant.mkUint32 0;
    };
  }];

  # 用户会话默认值走 dconf 系统数据库（user 配置档，与登录界面同一机制，编译读回实测有效）：
  # 关掉用户会话的空闲自动挂起（维护期保持可远程访问；接电/电池都关，不留尾巴）。
  programs.dconf.profiles.user.databases = [{
    settings."org/gnome/settings-daemon/plugins/power" = {
      sleep-inactive-ac-type = "nothing";
      sleep-inactive-battery-type = "nothing";
      sleep-inactive-ac-timeout = lib.gvariant.mkUint32 0;
      sleep-inactive-battery-timeout = lib.gvariant.mkUint32 0;
    };
  }];
}
