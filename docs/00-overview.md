# 00 — 完整使用说明

本文是「拿到本仓库后从零复现一台龙芯 NixOS」的完整路线：环境要求 → 网络与代理 → 装 Nix → 构建 →
安装 → 首次使用 → 复装 → 排错。

本文内容都是**在真实机器上跑过**的：环境探测见 [`01-environment.md`](01-environment.md)、
构建见 [`02-build.md`](02-build.md)、抹盘安装与首启见 [`03-install.md`](03-install.md)。
只保留少量「给你的机器用时要改」的提示，不再有「待执行」的空章节。

## 1. 环境要求

### 1.1 硬件

本仓库的验证机器（实测值，来源：[`01-environment.md`](01-environment.md) §1–§3）：

| 项目 | 实测值 |
|---|---|
| CPU | Loongson-3A6000-HV，4 核 8 线程，`loongarch64`，支持 `lsx`/`lasx`（满足 `la64v1.0` 基线） |
| 内存 | 63 GiB，无 swap 分区（系统里用 zram 兜底） |
| 固件 | UEFI（新世界协议，`/sys/firmware/efi/efivars` 可写），`fw_platform_size=64` |
| 目标盘 | `/dev/nvme0n1`，Kingston OM8PDP3256B-A01，256 GB（238.5 GiB），SN `50026B7684F8B67B` |
| 原盘状态 | 安装前是**非空盘**：`nvme0n1p1` 1 GiB vfat（旧 EFI）+ `nvme0n1p2` 237.5 GiB btrfs（旧 Arch 残留）；2026-11-28 已整盘抹掉重分区（见 [`03-install.md`](03-install.md)） |
| 启动介质 | Arch Linux LoongArch64 liveUSB（`sda`，iso9660，标签 `ARCH_202610`，28.9 GiB） |

最低要求：龙芯 3A5000 / 3A6000 / 3B6000 / 3C5000 / 3C6000 / 2K3000 之一（支持 `la64v1.0`）、
UEFI 新世界固件、一块可以整盘抹掉的盘。内存建议 ≥ 8 GiB；构建大包时越大越稳。

### 1.2 软件前提

- 一个能启动、能联网、能 SSH 登录的 LoongArch64 Arch Linux liveUSB。本仓库实测用 Arch 2026.10 liveUSB，
  从操作机 `ssh root@192.168.50.14` 密钥登录（无需密码）。
- 操作机（可选）：本仓库用一台同网段的机器做代理跳板，见 §2。

### 1.3 抹盘前的安全复核（务必先做）

**抹盘不可逆。** 执行任何分区/格式化命令前，先复核目标盘确实是你要抹的那块：

```bash
lsblk -o NAME,SIZE,MODEL,SERIAL /dev/nvme0n1
nvme list                      # 确认只有这一块 NVMe，型号/序列号与本仓库记录一致
```

本仓库记录的目标盘是 `/dev/nvme0n1`（Kingston `50026B7684F8B67B`）；`sda` 是正在运行的 liveUSB，**禁止触碰**。
判定依据见 [`01-environment.md`](01-environment.md) §3。

## 2. 网络与代理前提

### 2.1 实测连通性（2026-11-28，liveUSB 上）

| 端点 | 直连 | 说明 |
|---|---|---|
| `https://api.github.com` | 200（两轮均通） | GitHub API，可直连 |
| `https://github.com` | **不稳定**（2026-11-28 17:12 连续 5 次超时 000，每次 12 秒；早前单次 200） | 网页与仓库访问；`git push/pull`、flake 拉 github 源码建议走代理 |
| `https://codeload.github.com` | 301（可达） | flake 源码包下载 |
| `https://cache.nix4loong.cn` | 302 → 跟随跳转后 200 | 龙架构二进制缓存；**curl 需加 `-L`** |
| `https://download.nix4loong.cn/nix-channels/loong-master` | 302 → 200 | Nix4Loong channel |
| `https://hydra.nix4loong.cn` | 200 | 构建服务 |
| `https://mirrors.nju.edu.cn/nix4loong/store`、`https://mirror.sysu.edu.cn/nix4loong/store` | 200 | 缓存镜像 |
| `https://raw.githubusercontent.com` | **超时（000）** | 必须走代理 |
| `https://www.google.com` | 超时 | 必须走代理 |

> 注意：`cache.nix4loong.cn` 与 `download.nix4loong.cn` 会返回 302 重定向，`curl` 不加 `-L` 看到的是 302，
> 这**不是故障**；跟随跳转后是 200。

### 2.2 代理配置（需要时临时启用）

liveUSB 侧临时 enable（只影响当前 shell）：

```bash
export http_proxy="http://<代理机IP>:20171"
export https_proxy="http://<代理机IP>:20171"
export no_proxy="localhost,127.0.0.1,<本机网段>"
```

只给单条命令走代理：

```bash
curl -x http://<代理机IP>:20171 https://raw.githubusercontent.com/NixOS/nixpkgs/master/README.md
```

给 Nix 守护进程配代理时要注意：Nix 下载由守护进程（`nix-daemon`）发起，shell 里的 `export` 不生效，
需要写进 systemd 单元环境或 `/etc/systemd/system/nix-daemon.service.d/`。

结论：**Nix4Loong 全套端点与 `api.github.com` 直连稳定，不用挂代理**；但 **`github.com` 直连不稳定**
（实测连续 5 次超时），所以 `git push/pull`、flake 拉取 github 源码、下载 GitHub 仓库归档这类操作要走代理，
`raw.githubusercontent.com` 也必须走代理。构建过程中遇到 github 超时是网络问题、不是配置错误，
配好代理或重试即可。

## 3. 安装 Nix（实测）

> **先做这一步，否则一定失败**：Arch liveUSB 的根文件系统是 256 MiB 的 tmpfs overlay
> （`df -h /` → `airootfs 256M`），直接装 Nix 会写满根分区报 `ENOSPC`。先给 `/nix` 单独挂一块内存盘：
>
> ```bash
> mount -t tmpfs -o size=32g tmpfs /nix
> df -h /nix          # 实测：tmpfs 32G，挂载成功后再装
> ```
>
> 代价：`/nix` 在内存里，**重启就没了**（Nix 安装、下载的包、构建产物全部要重来）。所以
> 「装 Nix → 构建 → 安装」要在同一次 liveUSB 会话里做完；中途要重启就先完成安装。

在 liveUSB 上用 Nix4Loong 的安装器（它基于官方 `nix-installer`）：

```bash
curl --proto '=https' --tlsv1.2 -sSf -L https://install.nix4loong.cn | sh -s -- install
```

实测结果（2026-11-28）：

- Nix 版本：`nix (Nix) 2.34.9`，`/nix/var/nix/profiles/default/bin/nix`
- 安装方式：多用户（daemon），`systemctl is-active nix-daemon` → `active`，开机自启 `enabled`
- 安装器写入的关键配置 `/etc/nix/nix.custom.conf`：

```ini
extra-system-features = gccarch-la64v1.0 gccarch-loongarch64
substituters = https://cache.nix4loong.cn https://mirrors.nju.edu.cn/nix-channels/store https://cache.nixos.org
trusted-public-keys = cache.nix4loong.cn-2:ezZrinY0iBgG5wY+KJOATVPjtNQnQI3skCWrur4rnPk= cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY=
```

`gccarch-la64v1.0` 是龙芯必需的编译特性；缓存公钥只认 `-2`（`-1` 已于 2026-11-10 轮换作废）。

验证安装（下面三条都已实测通过）：

```bash
nix --version
systemctl status nix-daemon --no-pager | head -3

# 缓存与网络是否通：从 Nix4Loong 缓存拉一个小包
nix build --no-link 'github:loongson-community/nixpkgs/loong-master#hello'
# 实测输出：copying path '/nix/store/bp6xdhnkv7jbf68dzrlw3v6d5yiix613-hello-2.12.3' from 'https://cache.nix4loong.cn'...
```

注意：在 liveUSB 上**不要**用 `nix run nixpkgs#hello` 验证——此时 `nixpkgs` 指向官方
NixOS/nixpkgs（注册表默认值），它没有 `loongarch64-linux` 的包，会报
`does not provide attribute 'packages.loongarch64-linux.hello'`。这不是安装失败。
装好系统后，配方里的 `nix.registry.nixpkgs.flake = nixpkgs` 会把 `nixpkgs#` 指向龙芯分支，那时才能用。
在 liveUSB 上要做同类检查，用上面那条带完整 flake 地址的命令，或者：

```bash
# 在 nixos/ 目录下，用配方锁定的 nixpkgs 评估（不下载）
nix eval --raw .#nixosConfigurations.loongarch64.pkgs.hello.name
# 实测输出：hello-2.12.3
```

## 4. 构建系统闭包（实测通过）

```bash
cd nixos
nix build .
readlink -f result
```

实测结果（2026-11-28，`BUILD_EXIT=0`）：

```
nixpkgs 锁定提交  6aa9dfb5ba1a3e8fb95f0efe20a7db5674c07792（loongson-community/nixpkgs/loong-master）
内核             linux-6.18.65
系统闭包         /nix/store/jmw72spfl3s91vxd7wls1c4z6smym0lm-nixos-system-loongarch64-27.05.20261127.6aa9dfb
闭包引用数       647
构建耗时         约 97 秒（依赖已就位；本地构建 127 个派生，日志 2210 行）
```

说明：这 97 秒不含首次下载依赖的时间；缓存没覆盖的包会在本机编译，耗时另计。

**复现核对（实测）**：把仓库里的 `nixos/` 原样复制到另一个目录，再执行 `nix build .`，得到的 store path
与上表完全相同（`jmw72spfl3s91vxd7wls1c4z6smym0lm-nixos-system-loongarch64-27.05.20261127.6aa9dfb`）。
说明配方文件与 `flake.lock` 一致，构建结果可复现。

只做配置评估、不下载不编译（改配置后快速检查语法）：

```bash
nix eval .#nixosConfigurations.loongarch64.config.system.build.toplevel.drvPath
```

关于 `flake.lock`：仓库已经带了 `nixos/flake.lock`，锁定 nixpkgs 提交
`6aa9dfb5ba1a3e8fb95f0efe20a7db5674c07792`，所以本文记录的构建结果可以复现。想升级 nixpkgs 时执行
`nix flake update`，重新构建验证后连 `flake.lock` 一起提交。

配方每一部分的作用、可改项，见 [`../nixos/README.md`](../nixos/README.md)。

## 5. 抹盘并安装到 NVMe（实测已完成）

> 本节已于 2026-11-28 实际执行：整盘抹掉 → GPT 分区 → `nixos-install` 24 秒完成 → 重启从 NVMe 启动成功。
> 完整输出、分区表与踩坑见 [`03-install.md`](03-install.md)；下面是可直接照抄的步骤。
> 配方里的硬件配置按下面的分区方案写好（`/dev/nvme0n1p1` → `/boot`，`/dev/nvme0n1p2` → `/`）。

### 5.1 分区与格式化

```bash
# 抹盘前复核（见 §1.3），确认后：
wipefs -a /dev/nvme0n1
parted /dev/nvme0n1 -- mklabel gpt
parted /dev/nvme0n1 -- mkpart ESP fat32 1MiB 2GiB      # ESP 建议 ≥ 2 GiB（见下方说明）
parted /dev/nvme0n1 -- set 1 esp on
parted /dev/nvme0n1 -- mkpart root ext4 2GiB 100%

mkfs.fat -F 32 /dev/nvme0n1p1
mkfs.ext4 /dev/nvme0n1p2

mount /dev/nvme0n1p2 /mnt
mkdir -p /mnt/boot
mount /dev/nvme0n1p1 /mnt/boot
```

ESP 大小说明：配方设了 `boot.loader.systemd-boot.configurationLimit = 10`。实测每代在 ESP 上占约
49 MB（内核 22.7 MB + initrd 26.1 MB）；按 100 MB/代保守估算，保留 10 代约 0.5–1 GB。所以建议 **2 GiB**；
若坚持用 1 GiB 的 ESP，请把 `configurationLimit` 调到 4–5。

### 5.2 安装

实测走的是「用现成闭包离线安装」——不重新生成硬件配置、不依赖外网，速度最快：

```bash
cd nixos   # 含 flake.lock 的仓库副本
nix run .#nixos-install -- --root /mnt \
  --system /nix/store/jmw72spfl3s91vxd7wls1c4z6smym0lm-nixos-system-loongarch64-27.05.20261127.6aa9dfb \
  --no-root-passwd
```

实测 09:34:20 → 09:34:44（UTC），退出码 0，最后输出 `installation finished!`；`/mnt/nix/store` 得到
647 个 path，systemd-boot 自动写入 EFI 条目。

如果你的机器磁盘/UUID 与配方不同，也可以先按真实分区重新生成硬件配置，再从 flake 安装：

```bash
cd nixos
# 按真实分区生成（会写入真实 UUID），覆盖仓库里的 hardware-configuration.nix
nix run .#nixos-generate-config -- --root /mnt --show-hardware-config > hardware-configuration.nix

# 安装：构建/下载闭包到 /mnt/nix/store，装好 systemd-boot 与启动项
nix run .#nixos-install -- --root /mnt --flake .#loongarch64 --no-root-passwd
```

引导器用 **systemd-boot**（NixOS 默认的 UEFI 引导器，Nix4Loong 官方镜像同款；本机 UEFI 新世界固件支持良好）。
若安装时提示无法写入 NVRAM（`efibootmgr` 失败），把 `hardware-configuration.nix` 里的
`boot.loader.efi.canTouchEfiVariables` 改成 `false`，安装器会退到可移动介质路径
`EFI/BOOT/BOOTLOONGARCH64.EFI`，不依赖 NVRAM 也能启动。

### 5.3 首次启动验证（实测）

```bash
reboot            # 实测 09:35:14 UTC 发出，约 1 分钟后 22 端口恢复
```

进入新系统后验证（下面是本机实测输出）：

```bash
$ nixos-version
27.05.20261127.6aa9dfb (Axolotl)
$ uname -r
6.18.65
$ findmnt -no SOURCE,FSTYPE /
/dev/nvme0n1p2 ext4        # 确认跑在 NVMe 上，不是内存盘
$ bootctl list
title: NixOS (Generation 1 NixOS Axolotl 27.05.20261127.6aa9dfb (Linux 6.18.65), ...) (default) (selected)
```

EFI 启动项：安装后 `efibootmgr` 多出 `0009 Linux Boot Manager` / `000A Fallback`（指向新 ESP，
并被自动排到 `BootOrder` 首位）。抹盘前指向旧 ESP 的 `0006/0007` 变成死项，排在新条目之后不影响启动；
新系统默认没装 `efibootmgr`，要清理时用 `nix shell nixpkgs#efibootmgr` 临时取用。

## 6. 装好之后的首次使用

### 6.1 登录方式

配方（`../nixos/modules/users.nix`、`../nixos/modules/networking.nix`）设定了：

| 项目 | 设定 |
|---|---|
| 普通用户 | `user`（`wheel` 组，可 `sudo`，sudo 需要密码） |
| SSH | 开启，端口 22，**只允许公钥登录**（`PasswordAuthentication = false`） |
| root | 只能用密钥登录（`PermitRootLogin = prohibit-password`） |
| 控制台 | 用 `initialHashedPassword` 对应的首次密码登录；**首次登录后立即 `passwd` 改掉** |

**重要**：仓库里的 `adminKeys` 和 `initialHashedPassword` 是验证机器的，别人拿到后必须换掉：

```bash
# 换公钥：把你自己的公钥填进 modules/users.nix 的 adminKeys（RSA 公钥最稳，见下）
cat ~/.ssh/id_rsa.pub
# 换首次密码哈希（生成后填进 initialHashedPassword）
openssl passwd -6
```

SSH 连进来（**实测用 RSA 密钥**）：

```bash
ssh -i ~/.ssh/id_rsa user@<机器IP>
```

> 实测踩坑：**ed25519 公钥登录会被拒**——服务端日志只有 `Connection closed by authenticating user ...
> [preauth]`，客户端日志显示服务器接受了该公钥、随后以 `publickey-hostbound-v00@openssh.com` 方式签名，
> 然后 `Permission denied (publickey)`；root 与普通用户都一样。改用 RSA 密钥即可正常登录。
> 想继续用 ed25519 的话，在 `adminKeys` 里再放一把 RSA 公钥。

### 6.2 改配置与重建

```bash
sudo nixos-rebuild switch --flake /path/to/nixos#loongarch64
```

新一代系统立即生效；旧代次保留在 systemd-boot 菜单里可回退（保留代次数由 `configurationLimit` 控制）。
`/nix/store` 每周自动清理 30 天前的旧代次（`../nixos/modules/nix.nix` 里的 `nix.gc`）。

## 7. 复装与重建

- **改配置重建**：见 §6.2，不需要重装。
- **整机复装**：从 liveUSB 启动 → 按 §3 装 Nix → 按 §5 重分区并安装一遍。配方不含盘外状态，重装后与首装一致。
- **换机器复用**：按 [`../nixos/README.md`](../nixos/README.md) 的「换成你自己的」一节，改用户、主机名、
  硬件配置（磁盘路径/UUID）后重新构建安装。

## 8. caelestia 桌面（构建与部署）

本仓库在基础系统之上提供一套 caelestia 桌面（Hyprland + Caelestia Shell）。配方事实来自
[`07-caelestia-build.md`](07-caelestia-build.md)，部署与验证来自 [`08-caelestia-deploy.md`](08-caelestia-deploy.md)；
上游反馈见 [`09-upstream-feedback.md`](09-upstream-feedback.md)。

### 8.1 配方结构（相对基础系统的增量）

```
nixos/
├── modules/kernel.nix              # linuxPackages_latest 7.3.6 + gcc/clang/rustc 工具链
├── modules/desktop/hyprland.nix    # Hyprland、greetd→cage→foot→tuigreet、门户、polkit、thunar、qt
├── modules/desktop/audio.nix       # PipeWire + wireplumber + rtkit
├── modules/desktop/fonts.nix       # CJK/emoji/Nerd Font/图标字体
├── modules/desktop/input.nix       # fcitx5 + 中文输入 + 主题
├── modules/desktop/apps.nix        # 实测可构建的应用清单
├── modules/desktop/heavy-apps.nix  # 可选变体：thunderbird/krita/telegram（不在默认闭包）
├── modules/services/v2raya.nix     # v2rayA 2.5.16（官方上游源码构建），放行 2017
├── modules/home.nix                # home-manager：Caelestia、dots 覆写、hyprland-session.target
├── packages/                       # vendor：caelestia-shell / cli / m3shapes + hm-module
├── patches/utmp-raw-loongarch64.patch  # tuigreet 的 Rust 依赖补 loongarch64
└── dots/                           # Hyprland 覆写（hypr-user.lua / hypr-vars.lua）与图标
```

上游 caelestia 三个 flake 不导出 loongarch64-linux（由 `systems.flakeExposed` 决定），所以走 vendor + 本地
`callPackage` 路线；quickshell 0.3.2 在 nixpkgs 中已可用。

### 8.2 构建

```bash
cd nixos
nix build . --out-link result-desktop --max-jobs 3 --cores 3 --keep-going   --option substituters "https://cache.nix4loong.cn https://mirrors.nju.edu.cn/nix4loong/store"
nix flake check --option substituters "…"
```

实测（2026-11-28 22:39）：构建成功，桌面闭包
`/nix/store/q1hhg5l1qyfnnvgxrm5804kz8i58qcc2-nixos-system-loongarch64-27.05.20261127.6aa9dfb`
（部署代；1794 path / 19.9 GB，内核 linux 7.3.6，v2raya 2.5.16）。首次构建在 3A6000 上要本地编译
Hyprland/quickshell/ffmpeg/python3 等重件，约 3 小时（依赖多为缓存时更快）。

### 8.3 部署（保证随时可登录）

```bash
# ① 记录回滚锚点
nixos-rebuild list-generations | tail -3
# ② 先 test：立即激活但不动默认启动项
sudo nixos-rebuild test --flake /root/nixos#loongarch64 --option substituters "…"
# ③ 验证 SSH 仍可登录、v2raya active、/proc/sys/vm/mmap_rnd_bits = 18
# ④ 预检 greetd 配置（command 必须单行）
cat /etc/greetd/config.toml
# ⑤ 固化默认启动项后重启
sudo nixos-rebuild boot --flake /root/nixos#loongarch64 --option substituters "…"
systemctl reboot
```

回滚：`sudo nixos-rebuild switch --rollback`，或在 systemd-boot 菜单里选上一代（内核 6.18.65、无桌面）。

### 8.4 首次进入桌面

- 开机 → greetd/tuigreet 登录 → 会话选择 Hyprland（或 `start-hyprland`）→ Caelestia 桌面。
- 输入法：首次用 `fcitx5-configtool` 添加拼音，之后 Ctrl+Space 切换。
- 截屏/录屏：`grim` / `slurp` / `swappy` / gpu-screen-recorder；真机截图见 [`images/desktop-01-caelestia.png`](images/desktop-01-caelestia.png)（桌面）与 [`images/desktop-02-apps.png`](images/desktop-02-apps.png)（五应用）。
- 配色初始化：首次登录后 `caelestia scheme set -n caelestia`（`~/.config/hypr` 由 home-manager 生成且只读时，
  先 `chmod -R u+w ~/.config/hypr`，下次 rebuild 会恢复只读）。

### 8.5 v2rayA

`services.v2raya.enable = true`（v2raya 2.5.16 + 自带 v2raya_core，由本仓库 packages/v2raya 从官方源码构建）。
浏览器打开 `http://<机器IP>:2017` 创建管理员、导入订阅；局域网共享在「设置 → 地址与端口」开启。
注意：代理的端到端连通性取决于你自己的节点，属一次性人工配置。

### 8.6 五款国内常用应用与 liblol 兼容层

> 后续变化：WPS 365 因「新建文档卡死」已弃用并移除（根因见 `07` §12），办公改用本仓库源码构建的
> LibreOffice 无 Java 版；telegram-desktop 也已在 unstable 源持续更新（见 `15-unstable.md`）。

微信、QQ、WPS 的官方龙芯包是"旧世界 ABI"（`GLIBC_2.27` 等符号 + `/lib64/ld.so.1` 解释器），新世界 NixOS 直接运行会报版本错误。本仓库的解法：

- **内核模块** `la_ow_syscall`（AOSC liblol 的一部分）：给新世界内核补旧世界系统调用，随主系统启动加载（`nixos/modules/kernel.nix` 的 `boot.kernelModules`）；
- **用户空间库** `liblol`：重映射 glibc 符号版本；三个应用的包在安装阶段把解释器改写为 liblol 的 `preload/ld.so.1`、RUNPATH 前置，多进程应用拉起的子进程同样生效；
- **放置**：模块进主系统（极小），三款闭源应用进 `loongarch64-heavy` 变体（主闭包保持全自由软件）。

用户视角：**从应用菜单直接打开，无需任何环境变量**。排查：`lsmod | grep la_ow` 看模块是否在位；起不来时看 `journalctl -b -k | grep -i la_ow` 与 `coredumpctl`。回滚：去掉 `boot.kernelModules` 里的 `la_ow_syscall` 重新 switch 即可，不影响系统其他部分。详见 `07` §12、`11`（新旧世界 ABI 背景与调研）。

### 8.7 已知限制（如实记录）

- QQ 音乐：龙芯无官方包（微信/QQ 已由 liblol 支持，见 8.6）；godot、localsend、obs-studio、steam
  同样不可用——原因见 `07` §4。
- Chromium 已不再是限制：158 已在龙芯从源码构建成功并发布到两套缓存（见
  [`18-chromium.md`](18-chromium.md)）；其余 Chromium 系与 Electron 应用
  （google-chrome、obsidian、android-studio）仍无官方龙芯构建，可参照 DSH 桌面的路线用
  龙芯社区移植版 Electron 逐个移植（见 8.8）。
- LibreOffice 以「无 Java 版」源码构建后可用（不依赖 openjdk），已取代卡死弃用的 WPS 365（见 `07` §12）。
- deepseek-harness-desktop：已由本仓库做成原生 Nix 包并装进台式机（见 8.8 与
  [`20-dsh-desktop.md`](20-dsh-desktop.md)），不再列为缺口。
- GTK 应用使用默认 Adwaita 主题（adw-gtk3 依赖 dart-sass 预编译二进制）。
- 未使用 NetworkManager（沿用 dhcpcd），Caelestia 的网络状态小组件不显示（GNOME 变体用 NetworkManager，无此限制）。
- `telegram-desktop` 在 `loongarch64-heavy` 变体里（本地编译数小时，不在默认闭包）；`thunderbird`（需数小时本地编译且被 rustc SIGBUS 打断）与 `krita`（依赖的 mlt 在龙芯 configure 失败）暂缓，原因见 `modules/desktop/heavy-apps.nix` 注释。
- 部署后若需长期开机直进桌面，可把 greetd 的 autologin 配置从临时（`/run`）迁到持久配置（见 `08` §6/§7）。
- 当前仍存在的已知问题（微信识字子进程崩溃记录噪音、Electron 版本落后、SSH 密钥类型限制等）
  与各自的复查条件，
  集中在 [`21-known-issues.md`](21-known-issues.md)。
- DSH 桌面的图片花屏已本地修复（2026-12-11，默认改走 X11 后端、GPU 加速保留），见
  [`20-dsh-desktop.md`](20-dsh-desktop.md) §20.8。


### 8.8 DeepSeek Harness 桌面（原生 Nix 包，2026-12-11 起）

上游 `dsh-tauri/deepseek-harness-desktop` 的 WebView 运行时是 Electron（官方没有龙芯发行版，现用龙芯社区
移植版 43.7.7），且 DSH 内核依赖的 `@deepseek-ai/node-addon-*` 原生模块只发布 linux-x64 / linux-arm64
预编译件。本仓库的解法是**全部从源码打成 Nix 包**：Rust 宿主（dsh-tauri v0.34.0）+ 龙芯社区版
Electron 43.7.7 + 随包 dsh 内核（带锁文件、`npm ci` 可复现），内核需要的两个龙芯原生平台包也在沙箱里
从源码构建（仓库不含入库二进制）。龙芯补丁在 `nixos/patches/dsh-electron-loongarch/`（宿主三件）与
`nixos/patches/dsh-node-addon-loongarch/`（内核原生模块，含 LoongArch64 架构解码器移植）。
布局与官方离线包一致，配方在 `nixos/packages/deepseek-harness-desktop/`。

- 包已装进台式机系统并发布到 unstable 缓存；应用菜单「DeepSeek Harness」是唯一入口——更早的
  「Firefox 打开 Web 界面」套壳启动器已退役并从系统移除。
- 桌面应用在龙芯上只用随包内核（2026-12-11 起）：宿主补丁让本地核心探测在龙芯上直接返回「没有本地内核」，
  本机 PATH / 用户目录里的 dsh 不再被优先使用；设置里显式选过「本地内核」也只会被忽略、不会被改写。
  本机 dsh 与桌面版从此无关，`npm update -g` 不再影响桌面版（原先「先不要升级本机 dsh」的提醒不再适用）；
  说明与验证见 [`20-dsh-desktop.md`](20-dsh-desktop.md) §20.9。
- 花屏已修复（2026-12-11）：GPU 进程在 Wayland 下崩溃导致的图片花屏，通过默认改走 X11 后端
  解决、GPU 加速保留——见 [`21-known-issues.md`](21-known-issues.md) §21.1 与 `20-dsh-desktop.md` §20.8。

打包、验证、发布的完整记录与待办见 [`20-dsh-desktop.md`](20-dsh-desktop.md)。

### 8.9 上游反馈

已就 6 个上游提交 8 条 issue（tuigreet、cpptrace、caelestia-cli、caelestia-shell、v2rayA、
loongson-community/nixpkgs），含复现命令与一条被归档仓库拒绝的记录：见
[`09-upstream-feedback.md`](09-upstream-feedback.md)。

## 9. 排错索引

| 现象 | 原因 | 处理 |
|---|---|---|
| 缓存签名错误 / 公钥过期 | 用了旧 `-1` 公钥 | 换成 `cache.nix4loong.cn-2:...`（§3） |
| 装 Nix 时报 `ENOSPC` / `No space left on device` | liveUSB 根分区只有 256 MiB | 先 `mount -t tmpfs -o size=32g tmpfs /nix` 再装（§3 开头） |
| 重启后 Nix 和构建结果全没了 | `/nix` 挂在 tmpfs 上，内存盘不持久 | 正常现象；「装 Nix→构建→安装」要在同一次会话内做完 |
| `raw.githubusercontent.com` 超时 | 未配代理 | 按 §2.2 临时启用代理 |
| `curl` 看 Nix4Loong 端点返回 302 | 正常重定向 | 加 `-L` 再看；服务本身正常 |
| 构建报 `gccarch-*` / 架构特性错误 | 缺 `extra-system-features` | 检查 `/etc/nix/nix.custom.conf` 是否有 `gccarch-la64v1.0 gccarch-loongarch64` |
| 安装后进不了系统 | 固件 NVRAM 未写入 | 把 `canTouchEfiVariables` 设 `false` 重装，或固件里手动加启动项 |
| ESP 空间不足 | EFI 分区太小（1 GiB）+ 保留代次多 | ESP 给 2 GiB，或调小 `configurationLimit` |
| SSH 报 `Permission denied (publickey)`（ed25519） | 本机 OpenSSH 10.6p2 的 hostbound 校验问题 | 改用 RSA 密钥 `ssh -i ~/.ssh/id_rsa ...`，或给账号补一把 RSA 公钥 |
| 重装后 SSH 提示主机密钥变了 | 重装生成新主机密钥 | `ssh-keygen -R <机器IP>` 清旧指纹 |
| 重启后落回 liveUSB | 固件启动顺序里旧条目/死项排在前面 | 用 `efibootmgr -o` 把新 NixOS 条目排首位；本次安装的新条目已被自动排到首位 |
| `nixos-rebuild test` 退出码 4、报 sysctl 失败 | 新内核 `vm.mmap_rnd_bits` 上限是 18，nixpkgs 默认写 20 | 已在 `modules/kernel.nix` 设 `boot.kernel.sysctl."vm.mmap_rnd_bits" = 18`（`08` §3.1） |
| tuigreet 编译报 `target platform is not supported` | `utmp-raw` 无 loongarch64 分支 | 配方已带 `patches/utmp-raw-loongarch64.patch`（`07` §5.1） |
| 首次登录 Caelestia 读不到配置/桌面残缺 | dots 目录属主不是 1000:100 | `chown -R 1000:100 ~/.config/caelestia`（home-manager 正常会自动处理） |
| 开机弹出「Failed to save config」 | `caelestia/shell.json` 被 home-manager 托管为只读 store 链接 | 本配方不托管 settings（留空），改 GUI 保存即可 |
| `caelestia scheme set` 不生效或报 scheme.current 缺失 | `~/.config/hypr` 只读、CLI 需完整 PATH | `chmod -R u+w ~/.config/hypr` 后重跑；并把 `current.lua` 链接到 `default.lua`（`08` §3.5） |
| 桌面里 `hyprctl dispatch exec` 报 Lua 语法错 | Hyprland 0.57 的 Lua 配置引擎差异 | 改用会话内环境直接拉起应用（`08` §3.2） |
| 部署后出网异常/机器从外部不可达 | 待排查：r8169 与新内核、v2rayA TUN 规则、断电 | 现场先看 `ip a`、`ip r`、`dmesg` 里的 r8169 记录、`nft list ruleset`、`systemctl status dhcpcd` |

| 微信 / QQ / WPS 启动报 `GLIBC_2.27 not found` | 没走 liblol 兼容加载器 | 从应用菜单启动（配方包装器已把解释器指向 `liblol/preload/ld.so.1`）；自建启动命令时同样要经该加载器，见 8.6 与 `07` §12.3 |
| `lsmod` 里没有 `la_ow_syscall` | 树外模块只在开机时的模块树里加载 | 确认 `boot.kernelModules` 含 `la_ow_syscall` 后**重启**（`nixos-rebuild test` 只激活系统，不重载模块树） |
| 三款应用启动后闪退/黑窗 | 旧世界系统调用缺失或子进程没走兼容层 | `journalctl -b -k | grep -i la_ow`、`coredumpctl`；确认模块已加载、应用经包装器启动（多进程应用的子进程靠 RUNPATH 前置生效） |

| 开机后无法登录：SSH 能握手认证但不派生会话（命令无输出），`systemctl` 报「传输端点尚未连接」，网页类服务仍 200 | 新代次启动时 PID 1（systemd）异常——重型变体闭包实测出现过一次 | 断电重启，在启动菜单**选上一个可用代次**（如桌面代次 Gen 4，不要选默认的新代次）；恢复后 `journalctl -b -1` 取卡死时刻日志再排查（`08` §11 有本次事件的完整记录） |

| DSH 桌面双击后停在启动失败页 | 桌面应用只用随包内核（2026-12-11 起），与「本机执行过 `npm update -g @deepseek-ai/dsh`」无关 | 看桌面日志里内核进程入口是否指向包内 `resources/dsh`；仍起不来按 [`20-dsh-desktop.md`](20-dsh-desktop.md) 排查（背景见 8.8） |
| 插图区域雪花噪点（历史现象） | 曾因 GPU 进程在 Wayland 下崩溃退回软件渲染；已本地修复（2026-12-11），默认改走 X11 后端、GPU 加速保留 | 见 [`21-known-issues.md`](21-known-issues.md) §21.1 与 [`20-dsh-desktop.md`](20-dsh-desktop.md) §20.8；维护指引在 `nixos/scripts/dsh-desktop/README.md` |

## 10. 文档索引

| 文档 | 内容 |
|---|---|
| [`../README.md`](../README.md) | 一页看懂：项目定位、目录、最短路径、常见问题 |
| [`01-environment.md`](01-environment.md) | 目标机器探测、网络与代理实测、抹盘目标判定 |
| [`02-build.md`](02-build.md) | Nix 安装、配方逐项说明、构建过程与实测输出、给安装卡的输入 |
| [`03-install.md`](03-install.md) | 抹盘前核对、分区表、`nixos-install` 命令与退出码、首启证据、踩坑与复装 |
| [`04-github.md`](04-github.md) | GitHub 建仓与推送记录 |
| [`05-acceptance.md`](05-acceptance.md) | 对照总卡要求的 17 项验收核对表 |
| [`06-caelestia-probe.md`](06-caelestia-probe.md) | 桌面可行性探测：组件清单、loong-master 包可用性、风险与移植路线 |
| [`07-caelestia-build.md`](07-caelestia-build.md) | 桌面配方、vendor 三包、utmp-raw 补丁、构建记录、上游反馈素材 |
| [`08-caelestia-deploy.md`](08-caelestia-deploy.md) | 部署序列、进桌面取证、遇到的问题、回滚与已知限制 |
| [`09-upstream-feedback.md`](09-upstream-feedback.md) | 对 6 个上游的 8 条反馈（链接、复现、被拒记录） |
| [`10-desktop-acceptance.md`](10-desktop-acceptance.md) | caelestia 桌面交付的验收核对表 |
| [`11-app-research.md`](11-app-research.md) | 五款国内常用应用的调研与可行性方案（新旧世界 ABI 背景） |
| [`12-laptop.md`](12-laptop.md) | 龙芯笔记本 3A6000：装机、缓存服务、headless 清理 |
| [`13-binary-cache.md`](13-binary-cache.md) | 二进制缓存站点：构建、签名、分发、客户端接入、发布后拉取问题的处理（§13.10） |
| [`14-autoupdate.md`](14-autoupdate.md) | 上游版本巡检与自动更新管线（nvchecker + 定时器） |
| [`15-unstable.md`](15-unstable.md) | NixOS-Unstable 跟进与夜间构建管线（独立 unstable 源、失败告警发 ntfy 私有频道） |
| [`16-pnpm.md`](16-pnpm.md) | pnpm 的 LoongArch64 支持（上游已官方支持，含自维护方案） |
| [`17-gnome.md`](17-gnome.md) | GNOME 51 桌面（当前默认桌面）的构建与部署 |
| [`18-chromium.md`](18-chromium.md) | Chromium 158 龙芯构建：补丁层次、发布；带 Google 凭证的版本已彻底放弃（状态行与处置手册 §18.9） |
| [`19-kernel.md`](19-kernel.md) | 内核 7.3.8：clang-23 + full-LTO + PREEMPT_RT 实时版 |
| [`20-dsh-desktop.md`](20-dsh-desktop.md) | 原生 DeepSeek Harness 桌面的移植、打包与发布 |
| [`20-instant-update.md`](20-instant-update.md) | 即时更新管线：自定义产物发布与客户端拉取验证 |
| [`21-known-issues.md`](21-known-issues.md) | 已知问题与复查条件总表 |
| [`22-deploy-gate.md`](22-deploy-gate.md) | 切换系统的放行门槛：无「试启动通过」记录不能切换；两道闸——周日窗口之外拒绝切换、会落到本地编译则拒绝 |
| [`23-troubleshooting.md`](23-troubleshooting.md) | 排错速查表与专项处置记录：现象、实际是什么、怎么办、详细位置 |
| [`24-chromium-google-desktop.md`](24-chromium-google-desktop.md) | 含 Google 凭证 chromium 的台式机自行编译方案（已作废，仅存历史） |
| [`25-writing-guide.md`](25-writing-guide.md) | 团队写作规范：一个作者、只写一处、统一写法 |
| [`26-desktop-access.md`](26-desktop-access.md) | 台式机登录（一人一把钥匙）、使用与更新规定（Human 的一页）、团队成员操作规范、给使用者的一页 |
| [`27-desktop-updates.md`](27-desktop-updates.md) | 台式机应用指向 unstable 源新版：覆盖层的维护方法（含周更首次启用引导 §27.6.1） |
| [`28-signing-keys.md`](28-signing-keys.md) | 二进制缓存的签名密钥：离线备份、保管与换钥流程 |
| [`../nixos/README.md`](../nixos/README.md) | 配方逐文件说明、构建/安装命令、可改项 |
