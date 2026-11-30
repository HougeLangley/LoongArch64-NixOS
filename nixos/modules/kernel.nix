# 内核与工具链：取 loong-master 实际可用的最新版本（总卡 #14 第 3 点）
#
# 实测（2026-11-28，目标机 nix eval）：
#   pkgs.linuxPackages_latest.kernel = 7.3.6（全部命中 cache.nix4loong.cn，不用本地编译）
#   pkgs.linuxPackages.kernel        = 6.18.65（NixOS 27.05 的默认内核）
#   gcc 16.2.0 / clang+llvm 21.1.8 / go 1.27.4 / rustc 1.99.1 / Qt 6.12.0
# 说明：docs/06 写「linuxPackages_latest 属性不存在」是用 `nix eval ...version` 的误判，实际存在。
# 本机硬件（Realtek r8169 网卡、AMD RX 460 amdgpu、龙芯 AHCI/xHCI/HDAC）全是主线驱动，
# Arch liveUSB 已在同一台机器上跑过 7.2.9，所以 7.3.6 的硬件兼容性有实证。
# 回滚：systemd-boot 启动菜单保留旧代次（6.18.65），若 7.3.6 有问题可在开机时选回上一代。
{
  pkgs,
  # #34：龙芯"旧世界"ABI 的系统调用兼容内核模块（flake.nix 用 linuxPackages_latest.callPackage 构建）
  la-ow-syscall,
  ...
}:

{
  boot.kernelPackages = pkgs.linuxPackages_latest;

  # ---------- 旧世界 ABI 兼容内核模块（#34，Human 2026-11-30 批准加载）----------
  # 微信 / QQ / WPS 的官方龙芯包是"旧世界"ABI（Loongnix / UOS 那套 glibc 与系统调用语义），新世界内核
  # 缺几组旧世界系统调用，程序会在启动后直接退出。AOSC-OS 的 liblol 方案 = 本模块（la_ow_syscall，用 kprobes
  # 给新世界内核补旧世界系统调用）+ 用户空间预加载库（packages/liblol）。README：github.com/AOSC-Dev/la_ow_syscall
  # 要求 CONFIG_KPROBES=y、CONFIG_KALLSYMS=y（本机 7.3.6 都开）；模块未签名，内核未开 CONFIG_MODULE_SIG_FORCE，
  # 加载时只会有 "module verification failed" 的 taint 提示，不影响使用。卸载：modprobe -r la_ow_syscall。
  # 回滚：systemd-boot 菜单选回旧代次即可（旧代次没有这个模块）。
  boot.extraModulePackages = [ la-ow-syscall ];
  boot.kernelModules = [ "la_ow_syscall" ];

  # 龙芯 7.3.6 内核 vm.mmap_rnd_bits 上限实测为 18（19/20 → EINVAL）；nixpkgs 的
  # ASLR 加固默认 55-nixos-aslr-entropy.conf 写 20（x86 取值）会使 systemd-sysctl
  # 失败、switch-to-configuration 退出码 4（青岚部署解卡 2026-11-28，docs/08 §问题）。
  boot.kernel.sysctl."vm.mmap_rnd_bits" = 18;

  # 最新编译器 / 工具链放进系统环境（都是 loong-master 现值，且命中缓存）
  environment.systemPackages = with pkgs; [
    gcc
    gdb
    cmake
    ninja
    pkg-config
    clang
    llvm
    go
    rustc
    cargo
  ];
}
