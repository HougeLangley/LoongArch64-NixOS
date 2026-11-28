# NixOS 配方入口（flake）——LoongArch64（龙芯）基础系统
#
# 常用命令（在本目录下执行）：
#   nix build .                                   # 构建整个系统闭包，result -> /nix/store/...-nixos-system-loongarch64-<版本>
#   nix run .#nixos-install -- --root /mnt --flake .#loongarch64   # 把系统装到已挂载在 /mnt 的目标盘（安装阶段用）
#   nixos-rebuild switch --flake .#loongarch64    # 装好以后，改了配置重建并切换
#
# 目录结构：
#   flake.nix                   本文件：声明输入（nixpkgs 来源）和输出（整机配置、安装工具）
#   flake.lock                  锁定 nixpkgs 的精确提交，保证任何人任何时候构建结果一致
#   configuration.nix           系统主配置：把硬件配置和各功能模块拼成一台完整的机器
#   hardware-configuration.nix  硬件相关：磁盘分区、引导加载器、initrd 内核模块（和具体机器绑定）
#   modules/nix.nix             Nix 包管理器设置 + Nix4Loong 龙架构二进制缓存
#   modules/networking.nix      网络（DHCP）、防火墙、SSH 服务
#   modules/users.nix           可登录的普通用户、SSH 公钥、首次密码
{
  description = "NixOS 配方：LoongArch64（龙芯）基础系统";

  inputs = {
    # 龙芯社区维护的 nixpkgs 分支（Nix4Loong 项目）。
    # 官方 NixOS/nixpkgs 对 loongarch64-linux 只是 Tier 3 平台，很多关键改动
    # （flakes 的 loongarch64-linux 支持、引导、内核等）尚未上游化，所以固定用
    # loongson-community/nixpkgs 的 loong-master 分支——这也是 Nix4Loong 官方文档的推荐。
    # 具体提交由 flake.lock 锁定。
    nixpkgs.url = "github:loongson-community/nixpkgs/loong-master";
  };

  outputs =
    { self, nixpkgs }:
    let
      system = "loongarch64-linux";
      # 本配方的唯一一台机器。改名的话，--flake .#<名字> 也要跟着改。
      hostName = "loongarch64";

      nixosSystem = nixpkgs.lib.nixosSystem {
        inherit system;
        specialArgs = {
          # 把 flake 输入传进模块：modules/nix.nix 用它把 nix 命令的 nixpkgs 注册表指向锁定版本
          inherit nixpkgs;
        };
        modules = [ ./configuration.nix ];
      };
    in
    {
      # 整机配置
      nixosConfigurations.${hostName} = nixosSystem;

      packages.${system} = {
        # 默认输出 = 整个系统闭包（nix build .# 即可）
        default = nixosSystem.config.system.build.toplevel;

        # 安装阶段要用的官方工具，与系统闭包来自同一份 nixpkgs：
        #   nix run .#nixos-install -- --root /mnt --flake .#loongarch64
        #   nix run .#nixos-generate-config -- --root /mnt --show-hardware-config > hardware-configuration.nix
        #   nix run .#nixos-enter -- --root /mnt
        inherit (nixosSystem.config.system.build)
          nixos-install
          nixos-generate-config
          ;
        nixos-enter = nixpkgs.legacyPackages.${system}.nixos-enter;
      };

      # nix flake check：评估并构建一次系统闭包
      checks.${system}.system = nixosSystem.config.system.build.toplevel;
    };
}
