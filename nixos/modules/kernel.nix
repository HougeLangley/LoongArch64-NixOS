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
  ...
}:

{
  boot.kernelPackages = pkgs.linuxPackages_latest;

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
