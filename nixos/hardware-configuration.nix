# 硬件相关配置：磁盘、引导加载器、initrd 内核模块。
#
# 这个文件和具体机器绑定（本机：龙芯 3A6000 + Kingston 256G NVMe，UEFI 启动）。
# 换机器 / 改分区后，有两种更新方式：
#   1) 自动生成（推荐）：目标盘挂到 /mnt 后执行
#        nix run .#nixos-generate-config -- --root /mnt --show-hardware-config > hardware-configuration.nix
#      它会按真实分区写入 UUID，再把本文件的引导加载器选项（systemd-boot）搬过去即可。
#   2) 手改：把下面 fileSystems 的设备路径 / 文件系统类型改成实际值。
{
  lib,
  ...
}:

{
  # ---------- 目标平台 ----------
  # 本机 CPU 架构。和 flake.nix 里 nixosSystem 的 system 参数一致；
  # nixos-generate-config 也会生成这一行，是 NixOS 官方推荐的写法。
  nixpkgs.hostPlatform = lib.mkDefault "loongarch64-linux";

  # ---------- 显卡 ----------
  # 本机独显 AMD Radeon RX 460（POLARIS11，内核 amdgpu 驱动）。桌面需要 OpenGL/Vulkan 加速，
  # 且 amdgpu 没有固件就不会初始化（之前无头基础系统没开，桌面必须开）。
  # linux-firmware 20261124 全部命中 cache.nix4loong.cn，不用本地编译。
  hardware.graphics.enable = true;
  hardware.enableRedistributableFirmware = true;

  # ---------- 引导 ----------
  # 本机是 UEFI 固件，用 systemd-boot（NixOS 默认的 UEFI 引导器，Nix4Loong 官方镜像同款）。
  # 内核和 initrd 放在 /boot（即 EFI 系统分区，vfat）。
  boot.loader.systemd-boot.enable = true;
  # 首装时把启动项写进固件 NVRAM（用 efibootmgr）。
  # 若安装时提示无法写入 NVRAM，改为 false：会装到固件必然识别的「可移动介质」路径
  # EFI/BOOT/BOOTLOONGARCH64.EFI，不依赖 NVRAM 也能启动。
  boot.loader.efi.canTouchEfiVariables = true;
  # /boot 只保留最近 N 代系统，避免撑爆 EFI 分区（每代约 100 MB）
  boot.loader.systemd-boot.configurationLimit = 10;

  # ---------- 内核 ----------
  # 开机早期（initrd）要用到的内核模块：系统盘是 NVMe，initrd 阶段必须能识别。
  # 列表里若某个模块内核里没有，会被静默跳过，所以多写几个常见存储/USB 控制器无妨。
  boot.initrd.availableKernelModules = [
    "nvme"
    "xhci_pci"
    "usb_storage"
    "ahci"
    "sd_mod"
  ];
  boot.initrd.kernelModules = [ ];
  boot.extraModulePackages = [ ];

  # 内核用 nixpkgs 自带的（loong-master 分支，6.16+ 才支持 LoongArch）。
  # 本机硬件（Realtek r8169 网卡、AMD amdgpu 显卡、龙芯 AHCI/xHCI/HDAC）全部是主线驱动，够用。
  # 若换了需要社区补丁的硬件（如 Motorcomm YT6801 网卡、龙芯温控 hwmon），
  # 可改用 https://github.com/Nix4Loong/nix-loongarch-kernel 提供的补丁内核 flake。

  # ---------- 磁盘布局 ----------
  # 默认方案：ESP（nvme0n1p1，vfat，≥ 1 GiB，建议 2 GiB）挂在 /boot；根分区（nvme0n1p2，ext4）。
  # 用设备路径而不是 UUID，是为了分区前就能构建；装好后可改成 /dev/disk/by-uuid/<UUID> 更稳妥。
  fileSystems."/" = {
    device = "/dev/nvme0n1p2";
    fsType = "ext4";
  };

  fileSystems."/boot" = {
    device = "/dev/nvme0n1p1";
    fsType = "vfat";
    # 只有 root 能读写 EFI 分区（nixos-generate-config 的默认加固）
    options = [
      "fmask=0077"
      "dmask=0077"
    ];
  };

  # 不用磁盘交换分区，用 zramSwap（见 configuration.nix）
  swapDevices = [ ];
}
