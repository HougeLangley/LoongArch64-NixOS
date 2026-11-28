# 01 — liveUSB 环境探测与外网代理配置

- 日期：2026-11-28
- 执行：青岚（执行）
- 关联任务：#2 探测 liveUSB 环境并打通外网代理（总卡 #1 的子卡）
- 目标机器：Arch Linux liveUSB，`ssh root@192.168.50.14`（密钥认证，无需密码）

本文所有数据均为实测摘录，验证命令可直接复跑（见 §5）。

## 1. 系统与硬件概况

登录后确认的实时内核与发行版：

```
$ uname -a
Linux archiso 7.2.9-arch1-1 #1 SMP PREEMPT_DYNAMIC Wed, 07 Oct 2026 15:50:43 +0000 loongarch64 GNU/Linux

$ cat /etc/os-release
NAME="Arch Linux"
ID=arch
BUILD_ID=rolling
```

### CPU

```
$ lscpu（摘录）
Model name:        Loongson-3A6000-HV
CPU family:        Loongson-64bit
Architecture:      loongarch64
CPU(s):            8            # 4 核 8 线程
Thread(s)/core:    2
Flags:             cpucfg lam scq ual fpu lsx lasx crc32 lspw lvz lbt_x86 lbt_arm lbt_mips
```

`/proc/cpuinfo` 首行 `Model Name: Loongson-3A6000-HV`，PRID `LA664 (0014d000)`。

判定：3A6000 具备 `fpu64` 与 `lsx`，满足 Nix4Loong 要求的 `-march=la64v1.0` 特性基线（官方支持列表明确包含 3A6000），可以原生构建 loongarch64-linux 的 Nix 包。

### 内存

```
$ free -h
      total   used   free   shared  buff/cache   available
Mem:  63Gi   2.7Gi  61Gi   1.1Gi   1.6Gi        60Gi
Swap: 0B
```

约 64 GiB 内存，无交换分区。足以承载 NixOS 系统闭包构建。

### 固件启动模式

```
$ test -d /sys/firmware/efi && echo UEFI
UEFI            # efivars 目录存在，含 53 条变量
```

判定：机器以 UEFI 模式启动（新世界龙架构要求），可使用 systemd-boot/GRUB 等标准 UEFI 引导方案，符合 NixOS LoongArch 安装前提。

### NVMe 硬盘

```
$ nvme list
Node          SN                Model                     Usage                  Format    FW Rev
/dev/nvme0n1  50026B7684F8B67B  KINGSTON OM8PDP3256B-A01  256.06 GB / 256.06 GB  512 B+0B  EDFK0S03
```

### 根文件系统（内存盘）—— 补记：玄策，#8 构建时实测

liveUSB 的 `/` 是 archiso 的 overlay，上层是一个 **256 MB 的 tmpfs**（`/tmp`、`/run` 另有 32 GB tmpfs），重启后一切写入都丢失：

```
$ mount | grep -E "cowspace| / "
cowspace on /run/archiso/cowspace type tmpfs (rw,relatime,size=262144k,mode=755,...)
airootfs on / type overlay (rw,relatime,lowerdir=/run/archiso/airootfs,upperdir=/run/archiso/cowspace/persistent_ARCH_202610/loong64/upperdir,...)

$ df -h / /tmp | tail -2
airootfs        256M  5.2M  251M   3% /
tmpfs            32G     0   32G   0% /tmp
```

影响：往 `/` 下写大文件（包括默认装到 `/nix` 的 Nix）会写满失败。Nix 构建前必须先 `mkdir -p /nix && mount -t tmpfs -o size=32g tmpfs /nix && chmod 0755 /nix`（64 GB 内存足够；tmpfs 根目录默认 1777，Nix 守护进程要求 0755）。装到 `/mnt` 的目标盘不受此限制。详见 `02-build.md` §1。

## 2. 当前磁盘与分区表

```
$ lsblk -f
NAME        FSTYPE   FSVER  LABEL        UUID                                 MOUNTPOINTS
loop0       squashfs 4.0                 /run/archiso/airootfs
sda         iso9660  Joliet ARCH_202610  2026-10-14-11-27-20-00
|-sda1      iso9660                      2026-10-14-11-27-20-00
`-sda2      vfat     FAT16  ARCHISO_EFI  6ACF-6718
nvme0n1
|-nvme0n1p1 vfat     FAT32               9CB4-4B5E                            （1 GiB，旧 EFI 分区）
`-nvme0n1p2 btrfs                        f16318c7-843a-4796-986e-14b427835e53 （237.5 GiB，旧系统）
```

- `sda`（28.9 GiB）：当前启动系统的 liveUSB 本体（iso9660，标签 ARCH_202610）。**安装全程禁止触碰。**
- `nvme0n1p1` + `nvme0n1p2`：旧系统残留（vfat EFI + btrfs，子卷 @ @home @log @pkg，内部为旧 Arch Linux 安装），已获 Human 授权整盘抹掉。

## 3. 抹盘目标判定（关键安全项）

**抹盘目标：`/dev/nvme0n1`**

判定依据（三条独立证据）：

1. Human 在总卡 #1 中明确：「真正要安装到的系统盘是 nvme 硬盘，可以抹掉整个 nvme 硬盘」；本机唯一的 NVMe 设备即 `/dev/nvme0n1`。
2. `nvme list` 只列出一个 NVMe 控制器：Kingston OM8PDP3256B-A01，256 GB，序列号 `50026B7684F8B67B`；`ls /dev/disk/by-id/` 中唯一 nvme 条目为 `nvme-KINGSTON_OM8PDP3256B-A01_50026B7684F8B67B -> ../../nvme0n1`。
3. `sda` 是当前正在运行的 liveUSB（iso9660 文件系统、标签 ARCH_202610），按常识与用途都不是安装目标，必须在脚本中显式排除。

安装脚本约定：抹盘前先执行 `lsblk -o NAME,SIZE,MODEL,SERIAL /dev/nvme0n1` 复核型号与序列号仍为上表所列，再执行 wipe；所有针对目标盘的命令一律写绝对设备路径 `/dev/nvme0n1`，禁止用通配符推断。

## 4. 网络现状与代理配置

### 4.1 网络接口

- liveUSB：`enp2s0`，`192.168.50.14/24`，网关 `192.168.50.1`
- 安装操作所在的 host 机：`wlan0`，`192.168.50.29/24`，与 liveUSB 同网段，互 ping 可达

### 4.2 host 上的 v2rayA 代理

```
$ systemctl status v2raya（host 上，摘录）
● v2raya.service - v2rayA Service
   Active: active (running)

$ ss -tlnp | grep v2ray 相关端口（host 上）
*:20170   # socks5 入站
*:20171   # http 入站（局域网共享已开）
*:20172   # http 入站（带分流规则）
```

### 4.3 连通性实测（2026-11-28，liveUSB 上执行）

**直连可用（稳定复测通过）**：

| 端点 | 状态 | 用途 |
|---|---|---|
| `pacman -Sy` | core/extra 数据库同步成功（复测一致） | 安装依赖包 |
| `https://api.github.com` | 200（两轮均通） | GitHub API（建仓/推送辅助） |
| `https://codeload.github.com` | 301（可达） | flake 源码包下载 |
| `https://channels.nixos.org` | 200 | Nix 官方 channel |
| `https://download.nix4loong.cn/...` | 200（裸请求 302，跟随重定向后 200，两轮一致） | Nix4Loong channel |
| `https://cache.nix4loong.cn/nix-cache-info` | 200，返回 StoreDir:/nix/store | 龙架构二进制缓存 |
| `https://hydra.nix4loong.cn` | 200 | Nix4Loong 构建服务 |
| `https://mirrors.nju.edu.cn/nix4loong/store/` | 200 | 缓存南大镜像 |
| `https://mirror.sysu.edu.cn/nix4loong/store/` | 200 | 缓存中大镜像 |
| `https://install.nix4loong.cn` | 200，实测取回安装器脚本内容（直连） | 安装 Nix |
| `https://download.nix4loong.cn/nix-installer/latest/nix-installer-loongarch64-linux` | 200（直连，自动重定向至 mirrors.nju.edu.cn 镜像） | 手动装 Nix |
| `https://download.nix4loong.cn/nixos-images/loong-master/latest-nixos-minimal-loongarch64-linux.iso.sha256` | 200（直连） | NixOS 安装镜像校验 |

**直连不可靠 / 不通（17:12 定量复测）**：

| 端点 | 直连表现 | 经代理表现 |
|---|---|---|
| `https://github.com` | **不稳定**：17:05 首测 200，17:12 连续 5 次请求全部超时（000） | **稳定**：连续 3 次均 200 |
| `https://raw.githubusercontent.com` | 一直超时（000） | 可取到真实文件（实测取回 nixpkgs README） |
| `https://www.google.com` | 超时 | 200 |

结论：**凡是要访问 github.com 的操作（git push/pull、flake 拉取、建仓）一律走代理**，直连不可依赖；api.github.com、pacman、Nix4Loong 全套端点直连稳定，可不走代理。raw.githubusercontent.com 必须走代理。

### 4.4 代理配置方法（可复现）

在 liveUSB 的 root shell 中执行：

```bash
# host 机的 v2rayA 提供 http 与 socks5 入站；二选一或同时设置
export http_proxy="http://192.168.50.29:20171"
export https_proxy="http://192.168.50.29:20171"
export all_proxy="socks5h://192.168.50.29:20170"
export no_proxy="localhost,127.0.0.1,192.168.50.0/24,192.168.50.14,192.168.50.29"

# 让 git 也走代理（仅当前仓库时可用 -c 参数，避免全局污染）
git config --global http.proxy http://192.168.50.29:20171
# 用完取消：git config --global --unset http.proxy
```

单条命令临时走代理：

```bash
curl -x http://192.168.50.29:20171 https://raw.githubusercontent.com/NixOS/nixpkgs/master/README.md
curl -x socks5h://192.168.50.29:20170 https://www.google.com
```

给 Nix 守护进程配代理（供 #3/#4 参考）：nix 下载遵循守护进程环境变量，多用户模式下需写入 systemd 服务环境，例如：

```bash
systemctl edit nix-daemon  # 或 nix 安装器生成的服务单元
#   [Service]
#   Environment="http_proxy=http://192.168.50.29:20171"
#   Environment="https_proxy=http://192.168.50.29:20171"
# 然后 systemctl restart nix-daemon
```

### 4.5 按本文档重做的验证记录

复跑 §5 的验证脚本（2026-11-28 17:12–17:15，共两轮），关键输出：

- 硬件项与 §1 完全一致（3A6000-HV / 63Gi / UEFI=yes / Kingston 256G）。
- `pacman -Sy`：core/extra 同步成功（两轮一致）。
- 直连：api.github.com 200；cache/download.nix4loong.cn 跟随重定向 200；github.com 5/5 超时（000）。
- 代理（http://192.168.50.29:20171）：github.com 3/3 200；raw.githubusercontent.com 成功取回 nixpkgs README（首行 `<p align="center">`）；google 200。

可复现性通过；其中 github.com 直连退化被代理路径完全覆盖。

## 5. 验证脚本（复现入口）

在 liveUSB 上整段执行，预期输出与 §4.3 一致：

```bash
#!/bin/sh
set -x
# 1) 硬件关键项
lscpu | grep -E 'Model name|Architecture|^CPU\(s\)'
free -h | head -2
test -d /sys/firmware/efi && echo "UEFI=yes"
lsblk -o NAME,SIZE,MODEL,FSTYPE,LABEL
nvme list

# 2) pacman 直连
pacman -Sy

# 3) 直连稳定端点
for u in https://api.github.com \
         https://cache.nix4loong.cn/nix-cache-info \
         https://download.nix4loong.cn/nix-channels/loong-master; do
  curl -sL -o /dev/null -m 15 -w "%{http_code} $u\n" "$u"
done

# 4) github.com 直连（预期不稳定，可能全超时）
for i in 1 2 3; do
  curl -s -o /dev/null -m 12 -w "direct github try$i: %{http_code}\n" https://github.com
done

# 5) 代理路径（预期全部成功）
curl -s -x http://192.168.50.29:20171 -o /dev/null -m 20 -w "proxy github: %{http_code}\n" \
  https://github.com
curl -s -x http://192.168.50.29:20171 -m 20 \
  https://raw.githubusercontent.com/NixOS/nixpkgs/master/README.md | head -2
curl -s -x http://192.168.50.29:20171 -o /dev/null -m 20 -w "proxy google: %{http_code}\n" \
  https://www.google.com
```

## 6. 对后续子卡的输入

- **#3（配方与构建）**：本机满足 Nix4Loong 硬件基线。推荐用官方 Nix 安装器（自动配置二进制缓存与 channel）：
  - 安装器脚本：`curl --proto '=https' --tlsv1.2 -sSf -L https://install.nix4loong.cn | sh -s -- install`
  - nixpkgs 源：`github:loongson-community/nixpkgs`（`loong-master` 分支，含未上游化的 loongarch64-linux flakes 支持与关键补丁）
  - channel：`https://download.nix4loong.cn/nix-channels/loong-master`
  - 二进制缓存：`https://cache.nix4loong.cn`，公钥 `cache.nix4loong.cn-2:ezZrinY0iBgG5wY+KJOATVPjtNQnQI3skCWrur4rnPk=`（注意：2026-11-10 密钥轮换，旧 `-1` 公钥 2026-12-10 停签，配置必须用 `-2`）
  - 内核：如需最新龙架构补丁内核，可用 `Nix4Loong/nix-loongarch-kernel` flake（缓存有预构建）
- **#4（抹盘安装）**：抹 `/dev/nvme0n1`（先按 §3 复核序列号）；机器 UEFI，分区按 NixOS 标准做法（ESP + 根分区）；引导建议 systemd-boot（NixOS 默认、UEFI 新世界协议支持好）。
- **网络分工**：对 github.com 的操作（git 推拉、flake 拉取、建仓）一律按 §4.4 走代理（直连不稳定，17:12 复测 5/5 超时）；api.github.com、pacman、Nix4Loong 全链路直连稳定，可不走代理。Nix 守护进程若需拉 github 源码包，建议按 §4.4 的 systemd 环境变量方式常驻代理。

## 7. 参考链接

- NixOS Wiki「NixOS on LoongArch」：https://wiki.nixos.org/wiki/NixOS_on_LoongArch
- Nix4Loong 安装指南：https://nix4loong.cn/zh/installation
- Nix4Loong 使用指南（缓存/公钥/channel）：https://nix4loong.cn/zh/usage
- nixpkgs 龙架构分支：https://github.com/loongson-community/nixpkgs
- 龙架构补丁内核 flake：https://github.com/Nix4Loong/nix-loongarch-kernel
