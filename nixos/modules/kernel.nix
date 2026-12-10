# 内核与工具链：取 loong-master 实际可用的最新版本（总卡 #14 第 3 点）
#
# 实测（2026-11-28，目标机 nix eval）：
#   pkgs.linuxPackages_latest.kernel = 7.3.6（全部命中 cache.nix4loong.cn，不用本地编译）
#   pkgs.linuxPackages.kernel        = 6.18.65（NixOS 27.05 的默认内核）
#   gcc 16.2.0 / clang+llvm 21.1.8 / go 1.27.4 / rustc 1.99.1 / Qt 6.12.0
# 说明：docs/06 写「linuxPackages_latest 属性不存在」是用 `nix eval ...version` 的误判，实际存在。
# 本机硬件（Realtek r8169 网卡、AMD RX 460 amdgpu、龙芯 AHCI/xHCI/HDAC）全是主线驱动，
# Arch liveUSB 已在同一台机器上跑过 7.2.9，所以 7.3.6 的硬件兼容性有实证。
# 回滚：systemd-boot 启动菜单保留最近 10 个代次（含 7.3.6），若 7.3.7 有问题可在开机时选回上一代。
{
  pkgs,
  # #34：龙芯"旧世界"ABI 的系统调用兼容内核模块（flake.nix 用 linuxPackages_latest.callPackage 构建）
  la-ow-syscall,
  # #64：kernel.org stable 内核（flake 输出 linux-kernel-org，packages/linux-kernel-org）
  linux-kernel-org,
  ...
}:

{
  # #64（Human 拍板）：台式机内核用 linux-kernel-org —— 跟随 kernel.org stable 的 7.3.x（2026-12-02 为 7.3.7，
  # #62 自动更新管线的产物，已签名入二进制缓存）。nixpkgs 的 linuxPackages_latest 当时仍钉 7.3.6（kernels-org.json 滞后）。
  # la_ow_syscall 由 flake 用同一个内核构建（vermagic 必须一致）。
  # 回滚：systemd-boot 菜单（timeout 5）保留最近 10 个代次，选上一个 7.3.6 的代次即可。
  boot.kernelPackages = pkgs.linuxPackagesFor linux-kernel-org;

  # ---------- 旧世界 ABI 兼容内核模块（#34，Human 2026-11-30 批准加载）----------
  # 微信 / QQ / WPS 的官方龙芯包是"旧世界"ABI（Loongnix / UOS 那套 glibc 与系统调用语义），新世界内核
  # 缺几组旧世界系统调用，程序会在启动后直接退出。AOSC-OS 的 liblol 方案 = 本模块（la_ow_syscall，用 kprobes
  # 给新世界内核补旧世界系统调用）+ 用户空间预加载库（packages/liblol）。README：github.com/AOSC-Dev/la_ow_syscall
  # 要求 CONFIG_KPROBES=y、CONFIG_KALLSYMS=y（本机 7.3.6 都开）；模块未签名，内核未开 CONFIG_MODULE_SIG_FORCE，
  # 加载时只会有 "module verification failed" 的 taint 提示，不影响使用。卸载：modprobe -r la_ow_syscall。
  # 回滚：systemd-boot 菜单选回旧代次即可（旧代次没有这个模块）。
  boot.extraModulePackages = [ la-ow-syscall ];

  # #83（2026-12-10 真机实测）：内核改成 full-LTO 之后，不能再用 boot.kernelModules 直接加载这个模块。
  # 它初始化时靠「注册 kprobe 的过程中内核内部会调用 kallsyms_lookup_name」来摸出这个函数的地址；
  # LTO 会把 kallsyms_lookup_name 内联进调用它的地方，探测永远摸不到，插入就返回 EINVAL，而且模块只在
  # 调试级日志里报错——表现是模块静默加载失败、微信 / QQ 起不来。改用模块自带的回退口（上游说明：
  # kprobe 找不到地址时提供地址）：启动时从 /proc/kallsyms 读出运行期地址，通过模块参数传进去。
  systemd.services.la-ow-syscall = {
    description = "Load la_ow_syscall with the runtime address of kallsyms_lookup_name";
    wantedBy = [ "multi-user.target" ];
    after = [ "systemd-modules-load.service" ];
    # 要赶在显示管理器和用户会话起来之前（国产应用在用户会话里启动）
    before = [
      "display-manager.service"
      "systemd-user-sessions.service"
    ];
    # 服务环境里没有默认 PATH，脚本用到的工具都要显式带上。注意 path 是 NixOS 单元的顶层选项（按包取 bin 目录），
    # 要写在 serviceConfig 外面；写进 serviceConfig（无论大小写）都会变成 systemd 自己的 Path= 设置、要填目录，
    # 结果 awk 找不到、服务以 127 退出（2026-12-10 实测踩了两次）。
    path = [
      pkgs.kmod
      pkgs.gawk
    ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      addr="$(awk '$3 == "kallsyms_lookup_name" { print "0x" $1; exit }' /proc/kallsyms)"
      [ -n "$addr" ] || { echo "la-ow-syscall: /proc/kallsyms 里找不到 kallsyms_lookup_name" >&2; exit 1; }
      modprobe la_ow_syscall kallsyms_lookup_name_addr="$addr"
    '';
  };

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
