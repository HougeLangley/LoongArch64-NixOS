# Nix 包管理器设置 + Nix4Loong 龙架构二进制缓存
#
# 背景：Nix 官方的 cache.nixos.org 只有 x86_64 / aarch64 的预构建包。
# 龙架构（loongarch64-linux）的预构建包来自 Nix4Loong 社区缓存（中山大学 Matrix 提供，
# 南京大学有镜像），配上以后绝大多数包直接下载、不用在本机从源码编译。
#
# 参考：https://nix4loong.cn/en/usage    https://wiki.nixos.org/wiki/NixOS_on_LoongArch
{
  nixpkgs, # 来自 flake.nix 的 specialArgs：锁定版本的 nixpkgs 输入
  ...
}:

{
  nix.settings = {
    # 新版命令行工具和 flake（nix build / nixos-rebuild --flake 需要）
    experimental-features = [
      "nix-command"
      "flakes"
    ];

    # 自动去重（硬链接）相同文件，省磁盘
    auto-optimise-store = true;

    # 额外的二进制缓存（保留官方 cache.nixos.org 之外再追加，不替换）
    extra-substituters = [
      "https://cache.nix4loong.cn" # Nix4Loong 主站
      "https://mirrors.nju.edu.cn/nix4loong/store" # 南京大学镜像，国内直连快
    ];
    # 缓存签名公钥。只认 -2：Nix4Loong 于 2026-11-10 轮换了密钥，旧的 -1 已作废。
    extra-trusted-public-keys = [
      "cache.nix4loong.cn-2:ezZrinY0iBgG5wY+KJOATVPjtNQnQI3skCWrur4rnPk="
    ];
  };

  # `nix shell nixpkgs#<包名>` 这类命令里的 "nixpkgs" 指向本 flake 锁定的龙芯 nixpkgs，
  # 而不是 Nix 默认注册表里的上游 NixOS/nixpkgs（后者对龙芯支持不全）。
  nix.registry.nixpkgs.flake = nixpkgs;

  # 本配方完全用 flake，不用 channel（nix-channel）：避免两套 nixpkgs 来源打架。
  nix.channel.enable = false;

  # 每周自动清理 30 天前的旧代次，防止 /nix/store 无限增长
  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 30d";
  };
}
