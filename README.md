# LoongArch64-NixOS

在龙芯（LoongArch64）机器上从零构建并安装 NixOS 的一套可复用配方 + 一份实测记录。

NixOS 官方目前**不支持** LoongArch 架构；nixpkgs 只把 `loongarch64-linux` 列为 Tier 3 平台，
NixOS 层的支持来自 [Nix4Loong](https://nix4loong.cn) 社区项目。本仓库把这条「官方不管、社区能用」
的路走通了：系统闭包构建成功、已抹盘装进 NVMe 并重启验证（见下），配方与每一步的实测记录都在 `docs/`。

## 现在能用到什么程度

| 环节 | 状态 | 证据 |
|---|---|---|
| 目标机器探测 | ✅ 已完成 | `docs/01-environment.md` |
| NixOS 配方 | ✅ 已完成 | `nixos/` |
| 构建系统闭包 | ✅ 已通过 | `docs/02-build.md` |
| 抹盘安装到 NVMe | ✅ 已完成并首启验证 | `docs/03-install.md` |
| 推送 GitHub | ✅ 已完成 | https://github.com/HougeLangley/LoongArch64-NixOS |

### 先看结论：构建真的通过了

实测机器：Loongson-3A6000-HV（4 核 8 线程，loongarch64），63 GiB 内存，UEFI 启动，
金士顿 256 GB NVMe。在 Arch Linux liveUSB 上执行 `nix build .` 的结果：

```
Nix 版本        nix (Nix) 2.34.9
nixpkgs 来源    github:loongson-community/nixpkgs/loong-master
nixpkgs 锁定提交 6aa9dfb5ba1a3e8fb95f0efe20a7db5674c07792
内核            linux-6.18.65（initrd-linux-6.18.65）
系统闭包        /nix/store/jmw72spfl3s91vxd7wls1c4z6smym0lm-nixos-system-loongarch64-27.05.20261127.6aa9dfb
闭包引用数      647
```

复现核对：把仓库里的 `nixos/` 原样复制到另一个目录再 `nix build .`，得到的 store path 完全相同，
说明配方 + `flake.lock` 能复现同一份系统闭包。

装到硬盘后重启验证（[`docs/03-install.md`](docs/03-install.md)）：`nixos-version` 输出
`27.05.20261127.6aa9dfb (Axolotl)`、`uname -r` 输出 `6.18.65`、`findmnt /` 指向 `/dev/nvme0n1p2`，
即系统真的从 NVMe 启动。

## 适合谁

- 手上有龙芯 3A5000 / 3A6000 / 3B6000 / 3C6000 / 2K3000 之一、UEFI 新世界固件的机器，想装 NixOS 的人；
- 想照一套**已验证能构建**的配方复现，而不是从零啃 Nix4Loong 文档的人；
- 需要给同类龙芯机器做声明式、可重建系统镜像的人。

**不适合**：
- 官方 x86_64 / aarch64 NixOS 用户——直接用官方镜像，本仓库没有额外价值；
- 旧世界（legacy）固件的龙芯机器——需要额外的固件与引导补丁，本仓库未覆盖；
- 龙芯 3A4000 等 MIPS 架构老机器——架构不同，不适用。

## 仓库结构

```
LoongArch64-NixOS/
├── README.md                      # 本文：一页看懂
├── docs/
│   ├── 00-overview.md             # 完整使用说明（环境→网络→构建→安装→首次使用→排错）
│   ├── 01-environment.md          # 目标机器探测结果、网络与代理配置、抹盘目标判定
│   ├── 02-build.md                # 配方内容、Nix 安装、构建过程与实测输出
│   ├── 03-install.md              # 抹盘分区、nixos-install、首启验证与踩坑记录
│   ├── 04-github.md               # GitHub 仓库地址与推送记录
│   └── 05-acceptance.md           # 对照总卡要求的验收核对表
└── nixos/                         # NixOS 配方（flake）
    ├── README.md                  # 配方逐文件说明与可改项
    ├── flake.nix                  # 入口：nixpkgs 来源、整机配置、安装工具
    ├── flake.lock                 # 锁定 nixpkgs 精确提交，保证构建结果可复现
    ├── configuration.nix          # 主配置：拼装硬件配置与各功能模块
    ├── hardware-configuration.nix # 磁盘、引导（systemd-boot）、initrd 内核模块
    └── modules/
        ├── nix.nix                # Nix 设置 + Nix4Loong 二进制缓存
        ├── networking.nix         # DHCP、防火墙、SSH（仅公钥登录）
        └── users.nix              # 普通用户、SSH 公钥、首次密码
```

## 从零到装好的最短路径

下面是压缩版；每一步的命令原文、实测输出和坑都在 [`docs/00-overview.md`](docs/00-overview.md)（完整使用说明）。

**0. 准备**：一台龙芯 UEFI 机器 + 一个能联网、能 SSH 登录的 Arch Linux LoongArch64 liveUSB
（本仓库实测用 Arch 2026.10 liveUSB）。目标盘会被整盘抹掉，动手前先确认要抹的是哪块盘。

**1. 摸清机器 + 让 liveUSB 能上外网**——按 [`docs/01-environment.md`](docs/01-environment.md) 走：
Nix4Loong 全套端点和 api.github.com 都能直连；`github.com` 直连不稳定（实测连续 5 次超时），
`raw.githubusercontent.com` 也超时，这两类要走代理。

**2. 装 Nix（用 Nix4Loong 安装器）**：

```bash
curl --proto '=https' --tlsv1.2 -sSf -L https://install.nix4loong.cn | sh -s -- install
```

**3. 构建系统闭包**（在 `nixos/` 目录下）：

```bash
cd nixos
nix build .
readlink -f result      # 得到 /nix/store/...-nixos-system-loongarch64-<版本>
```

**4. 分区、抹盘、安装、装引导**——完整命令、抹盘前安全复核、ESP 大小建议见
[`docs/03-install.md`](docs/03-install.md)（实测记录：ESP 2 GiB、`nixos-install` 24 秒完成、
systemd-boot 自动写入 EFI 条目）；配方里每一项设置的含义见 [`nixos/README.md`](nixos/README.md)。

**5. 重启并在新系统上验证**：

```bash
reboot                     # 从 NVMe 启动，约 1 分钟
ssh -i ~/.ssh/id_rsa user@<机器IP>    # 登录（注意见下方 ed25519 的坑）
nixos-version && uname -r                      # 应输出 27.05.20261127.6aa9dfb / 6.18.65
```

`modules/users.nix` 里的公钥和密码**必须换成你自己的**，见下文「换成你自己的机器」。

## 常见问题

**Q：为什么不直接用官方 NixOS 镜像？**
官方镜像没有 LoongArch 构建。nixpkgs 把 `loongarch64-linux` 列为 Tier 3，NixOS 层（引导、安装器、
部分模块）靠 Nix4Loong 社区分支补，所以要按本文用 Nix4Loong 的安装器、nixpkgs 分支和二进制缓存。
Nix4Loong 也提供官方安装 ISO，愿意的话可以走 ISO 路线，本仓库走的是「从 Arch liveUSB 构建安装」路线。

**Q：构建会不会慢到不能接受？**
有 Nix4Loong 二进制缓存时，绝大多数包直接下载。实测这台 3A6000 机器上，依赖都已就位后的那次
成功构建用时约 97 秒，本地只构建了 127 个派生（多为系统配置、initrd 这类轻量项）。首次构建还要
加上下载依赖的时间，命中缓存越多越快；缓存没覆盖的包会在本机编译（4 核 8 线程），大包明显更慢。

**Q：报「缓存签名错误 / 公钥过期」怎么办？**
Nix4Loong 在 2026-11-10 轮换过缓存公钥。旧 `-1` 公钥 2026-12-10 之后不再签名，必须用 `-2`：

```
cache.nix4loong.cn-2:ezZrinY0iBgG5wY+KJOATVPjtNQnQI3skCWrur4rnPk=
```

**Q：一定要挂代理吗？**
不用全程挂。Nix4Loong 的缓存/下载端点、api.github.com 直连稳定；但 `github.com` 直连不稳定
（实测连续 5 次超时）、`raw.githubusercontent.com` 基本不通，所以 git 操作和拉 github 源码时要走代理，
配法见 `docs/01-environment.md` §4.4。

**Q：这台机器的盘原来是空的吗？**
不是。实测目标盘 `/dev/nvme0n1` 上已有旧系统残留（1 GiB vfat EFI + 237.5 GiB btrfs）。安装会整盘重分区，
旧数据全部丢失。如果你是自己的机器，先确认盘上没有要留的数据。

**Q：构建结果和本文记录的不一样怎么办？**
仓库带 `nixos/flake.lock`，锁定的是 `6aa9dfb5ba1a3e8fb95f0efe20a7db5674c07792` 这个提交，`nix build`
会严格按它解析 nixpkgs，正常情况下能复现同一份闭包。想升级 nixpkgs 时执行 `nix flake update`，
重新构建并复核后再提交新的 `flake.lock`。

**Q：装好之后 SSH 连不上 / 提示 Permission denied (publickey)？**
实测这台机器上 **ed25519 公钥会被拒**（服务端日志只有 `Connection closed by authenticating user ... [preauth]`，
客户端日志显示以 `publickey-hostbound` 方式签名后失败），而 **RSA 公钥正常**。所以先用
`ssh -i ~/.ssh/id_rsa user@<机器IP>` 登录；要长期用 ed25519 的话，给账号再补一把 RSA 公钥即可。
另外重装后主机密钥会变，从旧机器连过来要先 `ssh-keygen -R <机器IP>`。

**Q：装坏之后怎么重装？**
重新用 liveUSB 启动，按「最短路径」第 4 步重跑一遍即可。本配方不依赖盘外状态，重装后系统与首次安装完全一致。

## 换成你自己的机器要改什么

| 要改的地方 | 文件 | 说明 |
|---|---|---|
| 用户名、SSH 公钥、首次密码 | `nixos/modules/users.nix` | `userName`、`adminKeys`、`initialHashedPassword`（`openssl passwd -6` 生成） |
| 主机名 | `nixos/configuration.nix` | `networking.hostName` |
| 磁盘设备路径、文件系统 | `nixos/hardware-configuration.nix` | 或用 `nixos-generate-config` 自动生成 |
| ESP 大小 | 分区时决定 | 配方默认 `/boot` 在 ESP 上，只保留 10 代系统；实测每代约 49 MB（内核 22.7 + initrd 26.1），按 100 MB/代保守估算保留 10 代约 0.5–1 GB，建议 ESP ≥ 2 GiB |

## 参考

- [NixOS Wiki：NixOS on LoongArch](https://wiki.nixos.org/wiki/NixOS_on_LoongArch)
- [Nix4Loong 安装指南](https://nix4loong.cn/zh/installation)、[使用指南（缓存/公钥/channel）](https://nix4loong.cn/zh/usage)
- [龙芯社区 nixpkgs 分支](https://github.com/loongson-community/nixpkgs)
- [Nix4Loong 补丁内核 flake](https://github.com/Nix4Loong/nix-loongarch-kernel)
