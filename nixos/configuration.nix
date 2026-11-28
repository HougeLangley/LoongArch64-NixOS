# NixOS 系统主配置（入口模块）
#
# 这个文件把「硬件相关」和「功能模块」拼成一台完整的机器：
#   ./hardware-configuration.nix   磁盘、引导、内核模块（和具体机器绑定）
#   ./modules/*.nix                Nix 设置、网络、SSH、用户（可以按需增删）
#
# 只用 NixOS 官方模块（nixos/modules）声明的选项，每个选项都能在
# https://search.nixos.org/options 查到说明。
{
  lib,
  pkgs,
  ...
}:

{
  imports = [
    ./hardware-configuration.nix
    ./modules/nix.nix
    ./modules/networking.nix
    ./modules/users.nix
  ];

  # ---------- 基础身份 ----------
  # 主机名：终端提示符、SSH 登录横幅、局域网里的名字
  networking.hostName = "loongarch64";

  # 不要随升级改动。它不是「当前 NixOS 版本号」，而是「这台机器第一次安装时的 NixOS 版本」，
  # 决定了一些系统状态（数据库格式、用户目录等）的兼容基线。
  system.stateVersion = "26.05";

  # ---------- 时区与语言 ----------
  time.timeZone = "Asia/Shanghai";
  i18n.defaultLocale = "zh_CN.UTF-8";
  # 程序提示信息用英文：终端里中英混排难读，日志也更好搜索
  i18n.extraLocaleSettings.LC_MESSAGES = "en_US.UTF-8";

  # ---------- 基础命令行工具 ----------
  # 够用即可。装好系统后，更多软件用 environment.systemPackages 按需追加，
  # 或者临时用 nix shell nixpkgs#<包名> 试试看。
  environment.systemPackages = with pkgs; [
    vim # 编辑配置文件
    git # nixos-rebuild 拉取 flake 时要用
    curl
    wget
    htop
    tmux # SSH 断开后进程不丢
  ];

  # ---------- 系统行为 ----------
  # 重启时清空 /tmp
  boot.tmp.cleanOnBoot = true;

  # 没有磁盘交换分区，用 zram（内存压缩）兜底，避免内存吃紧时直接 OOM
  zramSwap.enable = true;

  # 本机无桌面环境（纯命令行服务器用法）。要桌面的话再加：
  #   services.displayManager.gdm.enable / services.desktopManager.gnome.enable 等
  # 并按需打开 hardware.enableRedistributableFirmware（AMD 显卡需要固件）。
}
