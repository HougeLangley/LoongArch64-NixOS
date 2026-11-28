# nixos/ — LoongArch64（龙芯）NixOS 基础系统配方

这是整套系统的「配方」：用 NixOS 官方的声明式写法描述一台龙芯机器应该长什么样，
然后在龙芯机器上 `nix build` 一下就得到一个完整的系统闭包（可以装进硬盘启动）。

## 目录

| 文件 | 作用 | 改它的时机 |
|---|---|---|
| `flake.nix` | 入口：声明 nixpkgs 来源、输出整机配置和安装工具 | 换 nixpkgs 分支 / 改机器名 |
| `flake.lock` | 锁定 nixpkgs 精确提交（自动生成，务必一起提交） | `nix flake update` 时会变 |
| `configuration.nix` | 主配置：拼装硬件配置 + 各模块；主机名、时区、基础软件 | 加软件、改主机名 |
| `hardware-configuration.nix` | 磁盘分区、引导加载器、initrd 内核模块 | 换机器 / 改分区 |
| `modules/nix.nix` | Nix 设置 + Nix4Loong 龙架构二进制缓存 | 基本不用动 |
| `modules/networking.nix` | DHCP、防火墙、SSH | 改固定 IP / 开端口 |
| `modules/users.nix` | 普通用户、SSH 公钥、首次密码 | **换成你自己的公钥和密码哈希** |

## 技术路线（为什么这样选）

- **nixpkgs 来源**：`github:loongson-community/nixpkgs` 的 `loong-master` 分支（龙芯社区 / Nix4Loong 项目维护）。
  官方 NixOS/nixpkgs 对 `loongarch64-linux` 只是 Tier 3 平台，flakes 支持等关键改动尚未上游化。
- **二进制缓存**：`cache.nix4loong.cn`（+ 南京大学镜像），公钥 `cache.nix4loong.cn-2`。官方 cache.nixos.org 没有龙架构的包。
- **引导**：systemd-boot（NixOS 默认 UEFI 引导器，Nix4Loong 官方镜像同款）。
- **内核**：nixpkgs 自带（≥ 6.16 才支持 LoongArch）。本机硬件全部是主线驱动。
- **分区方案**：ESP（vfat，建议 ≥ 2 GiB）挂 `/boot`，根分区 ext4，不用磁盘 swap（用 zram）。
  ESP 占用：实测每代内核 22.7 MB + initrd 26.1 MB ≈ 49 MB，按 100 MB/代保守估算，保留 10 代也只需约 0.5–1 GB。

## 构建系统闭包（在龙芯机器上）

前提：机器上已装好 Nix（安装步骤见 `../docs/02-build.md`），能访问 `cache.nix4loong.cn` 和 GitHub（nixpkgs 来源）。

```bash
cd nixos
nix build .          # 结果在 ./result -> /nix/store/<hash>-nixos-system-loongarch64-<版本>
readlink -f result   # 这就是系统闭包的 store path
```

只检查配置能不能评估（不构建、不下载）：

```bash
nix eval .#nixosConfigurations.loongarch64.config.system.build.toplevel.drvPath
```

## 装到硬盘（安装阶段）

目标盘分区、格式化并挂到 `/mnt`（ESP 挂 `/mnt/boot`）后：

```bash
# 按真实分区重新生成硬件配置（会写入 UUID），覆盖 hardware-configuration.nix 后再构建
nix run .#nixos-generate-config -- --root /mnt --show-hardware-config > hardware-configuration.nix

# 安装（会构建/下载闭包到 /mnt/nix/store 并装好引导器）
nix run .#nixos-install -- --root /mnt --flake .#loongarch64 --no-root-passwd
```

完整安装记录见 `../docs/03-install.md`。

## 装好以后怎么改系统

```bash
sudo nixos-rebuild switch --flake /path/to/nixos#loongarch64
```

改配置 → 执行上面命令 → 新一代系统立即生效；旧的代次保留在启动菜单里可以回退。

## 换成你自己的

1. `modules/users.nix`：改 `userName`、`adminKeys`（放你的公钥）、`initialHashedPassword`（`openssl passwd -6` 生成）。
2. `configuration.nix`：改 `networking.hostName`。
3. `hardware-configuration.nix`：按你的磁盘改设备路径/文件系统，或用上面 `nixos-generate-config` 自动生成。
