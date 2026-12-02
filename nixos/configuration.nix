# NixOS 系统主配置（入口模块）
#
# 这个文件把「硬件相关」和「功能模块」拼成一台完整的机器：
#   ./hardware-configuration.nix        磁盘、引导、显卡、内核模块（和具体机器绑定）
#   ./modules/nix.nix                   Nix 设置 + Nix4Loong 龙架构二进制缓存
#   ./modules/networking.nix            网络（DHCP）、防火墙、SSH 服务
#   ./modules/users.nix                 用户、SSH 公钥、密码哈希
#   ./modules/kernel.nix                最新内核 + 最新编译器/工具链
#   ./modules/desktop/*.nix             Hyprland 桌面、音频、字体、输入法、应用
#   ./modules/services/v2raya.nix       v2rayA 上游真实构建 + 服务模块
#   ./modules/home.nix                  home-manager 用户层（Caelestia shell、dots）
#
# 只用 NixOS 官方模块（nixos/modules）声明的选项，每个选项都能在
# https://search.nixos.org/options 查到说明。
{
  lib,
  pkgs,
  home-manager-input, # flake 输入 home-manager（由 flake.nix 经 specialArgs 传入）
  ...
}:

{
  imports = [
    ./hardware-configuration.nix
    ./modules/nix.nix
    ./modules/networking.nix
    ./modules/users.nix
    ./modules/kernel.nix
    ./modules/gpu-amd.nix # AMD GPU 稳定化：DPM 固定 high（#61）
    ./modules/desktop/hyprland.nix
    ./modules/desktop/audio.nix
    ./modules/desktop/fonts.nix
    ./modules/desktop/input.nix
    ./modules/desktop/apps.nix
    ./modules/services/v2raya.nix
    home-manager-input.nixosModules.home-manager
    (
      # 用户层配置：modules/home.nix 需要的额外参数通过 extraSpecialArgs 传进去
      {
        caelestia-shell,
        caelestia-cli,
        caelestia-dots,
        caelestia-hm-module,
        ...
      }:
      {
        home-manager.useGlobalPkgs = true;
        home-manager.useUserPackages = true;
        # #61 代码审核：手工往 HM 托管路径里放过真实目录/文件（如 cp 一份 fcitx5 主题）会让 HM 激活因
        # "would be clobbered" 整体失败——改为把冲突文件改名备份而不是拒绝激活。
        home-manager.backupFileExtension = ".hm-backup";
        home-manager.extraSpecialArgs = {
          inherit caelestia-shell caelestia-cli caelestia-dots caelestia-hm-module;
        };
        home-manager.users.user = import ./modules/home.nix;
      }
    )
  ];

  # ---------- 基础身份 ----------
  networking.hostName = "loongarch64";
  system.stateVersion = "26.05";

  # ---------- 时区与语言 ----------
  time.timeZone = "Asia/Shanghai";
  # 系统中文化（#25）：界面语言由 LC_MESSAGES 决定，必须和 defaultLocale 一样是 zh_CN。
  # 之前为了"程序提示用英文"单独设了 LC_MESSAGES=en_US，结果 GTK / KDE / Thunar 等所有应用界面都跟着变英文。
  i18n.defaultLocale = "zh_CN.UTF-8";
  i18n.extraLocaleSettings = {
    LC_MESSAGES = "zh_CN.UTF-8";
    LC_CTYPE = "zh_CN.UTF-8";
    LC_TIME = "zh_CN.UTF-8";
  };
  # 只生成用到的 locale（默认 all 会构建全部 glibc locale，没必要）；zh_CN 在列
  i18n.supportedLocales = [
    "C.UTF-8/UTF-8"
    "en_US.UTF-8/UTF-8"
    "zh_CN.UTF-8/UTF-8"
  ];
  # GNU gettext 系（GTK/Thunar 等）额外看 LANGUAGE，设成 zh_CN:zh 保证选到简体
  environment.sessionVariables.LANGUAGE = "zh_CN:zh";

  # ---------- 基础命令行工具 ----------
  environment.systemPackages = with pkgs; [
    vim
    git
    curl
    wget
    htop
    tmux
  ];

  # ---------- 系统行为 ----------
  boot.tmp.cleanOnBoot = true;

  # #67：外置缓存盘（Ugreen/Realtek RTL9210 USB-NVMe 盒，0bda:9210）在 UAS 模式下 Read Capacity 失败
  # （dmesg: Aborted Command → 设备 0 字节后掉线）。禁用该盒子的 UAS、退回 usb-storage(BOT) 后正常识别为 sda。
  # 只影响这个 VID:PID，不影响其它 USB 存储。
  boot.kernelParams = [ "usb-storage.quirks=0bda:9210:u" ];

  zramSwap.enable = true;

  # ---------- 可选：重型应用（thunderbird / krita / telegram-desktop）----------
  # 不放进默认配置：NixOS 会把 specialisation 的 toplevel 一起构建进主系统的 toplevel，
  # 放 specialisation 等于每次都要本地重编译几小时。改成单独的 flake 输出（见 flake.nix）：
  #   nix build .#heavy-apps                 → 只构建这三个应用的环境（给 nix profile install 用）
  #   nixosConfigurations.loongarch64-heavy  → 含这三个应用的完整系统（给 nixos-rebuild --flake 用）
}
