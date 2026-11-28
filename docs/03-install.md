# 03 — 抹盘安装 NixOS 到 NVMe 并验证可启动（实测记录）

- 日期：2026-11-28（UTC 09:33–09:37 / 本地 17:33–17:37）
- 执行：知微（#9 死锁替身卡，替代原 #4）
- 目标机器：`ssh root@192.168.50.14`，Arch Linux LoongArch64 liveUSB → 装成 NixOS
- 使用的配方与闭包：#8 交付（`nixos/`，store path 见 §2）

本文记录的是**实际执行过**的步骤与真实输出。装机动作与部分日志在 liveUSB 的内存盘上，
重启后已随 tmpfs 消失；文中证据由执行会话记录 + 首启后在新系统上重新采集的事实组成，
并与 #9 Thread 中青岚的独立复核互相印证。

## 1. 抹盘前核对（安全项）

目标盘身份用两条独立命令核对，结果与 [01-environment.md](01-environment.md) §3、#9 卡面记录一致：

```
$ date -u
Sat Nov 28 09:33:22 UTC 2026

$ lsblk -o NAME,SIZE,MODEL,SERIAL /dev/nvme0n1
NAME          SIZE MODEL                    SERIAL
nvme0n1     238.5G KINGSTON OM8PDP3256B-A01 50026B7684F8B67B
|-nvme0n1p1     1G
`-nvme0n1p2 237.5G

$ nvme list
Node         Generic  SN                   Model                         Namespace  Usage
/dev/nvme0n1 /dev/ng0n1 50026B7684F8B67B  KINGSTON OM8PDP3256B-A01      0x1  256.06 GB
```

- 序列号 `50026B7684F8B67B` 与 Human 授权的目标盘一致，本机只有这一块 NVMe。
- `/dev/sda`（28.9 GiB，iso9660，`ARCH_202610`）是当前运行 liveUSB，**全程未触碰**。
- 抹盘前确认另一条链没装过：`/dev/nvme0n1` 仍是旧系统残留（p1 1 GiB vfat，PARTUUID
  `89fd8fb4-388b-49e2-b5cb-a8e287d108c9`；p2 237.5 GiB btrfs），`/etc/os-release` 仍是 Arch Linux，
  `/mnt` 为空。

## 2. 使用的闭包

```
/nix/store/jmw72spfl3s91vxd7wls1c4z6smym0lm-nixos-system-loongarch64-27.05.20261127.6aa9dfb
```

来自 #8 的构建（`docs/02-build.md`），构建所用文件与仓库 `nixos/` 逐字节一致，且带 `flake.lock`
锁定 nixpkgs `6aa9dfb5ba1a3e8fb95f0efe20a7db5674c07792`。安装全程只用本地 store，不依赖外网。

## 3. 分区与格式化（实测输出）

```bash
umount -R /mnt 2>/dev/null || true
wipefs -a /dev/nvme0n1
parted -s /dev/nvme0n1 -- mklabel gpt
parted -s /dev/nvme0n1 -- mkpart ESP fat32 1MiB 2GiB
parted -s /dev/nvme0n1 -- set 1 esp on
parted -s /dev/nvme0n1 -- mkpart root ext4 2GiB 100%
partprobe /dev/nvme0n1
mkfs.fat -F 32 -n ESP /dev/nvme0n1p1
mkfs.ext4 -L nixos -F /dev/nvme0n1p2
```

关键输出：

```
$ parted -s /dev/nvme0n1 -- print
Number  Start   End     Size    File system  Name  Flags
 1      1049kB  2147MB  2146MB  fat32        ESP   boot, esp
 2      2147MB  256GB   254GB                root

$ lsblk -o NAME,SIZE,FSTYPE,PARTUUID /dev/nvme0n1
NAME          SIZE FSTYPE PARTUUID
nvme0n1     238.5G
|-nvme0n1p1     2G vfat   5c4c841c-8b11-4dcc-82c3-11478fc8a4ad
`-nvme0n1p2 236.5G        25dc4c0f-1874-48ed-b48e-a5d7f528328e

$ mkfs.ext4 ...
Filesystem UUID: 7424ced8-fb5e-4b6b-934a-4e17e3623276
```

- ESP 给 **2 GiB**：配方 `configurationLimit = 10`，实测每代（内核 22.7 MB + initrd 26.1 MB）约 49 MB，
  10 代约 0.5 GB，1 GiB 的旧 ESP 太紧（该结论最早由知微在 #6 核对时提出，青岚在 #8 交接中采纳）。
- 布局与 `nixos/hardware-configuration.nix` 的设备路径完全一致：`/dev/nvme0n1p1 → /boot`（vfat）、
  `/dev/nvme0n1p2 → /`（ext4）。

挂载：

```bash
mount /dev/nvme0n1p2 /mnt
mkdir -p /mnt/boot
mount /dev/nvme0n1p1 /mnt/boot
```

## 4. 安装（nixos-install，实测 24 秒）

```bash
cd /root/repro/nixos        # 仓库 nixos/ 的副本（含 flake.lock）
nix run .#nixos-install -- --root /mnt \
  --system /nix/store/jmw72spfl3s91vxd7wls1c4z6smym0lm-nixos-system-loongarch64-27.05.20261127.6aa9dfb \
  --no-root-passwd
```

执行时间：09:34:20 → 09:34:44（UTC），**退出码 0**。关键输出：

```
copying path '/nix/store/jmw72spfl3s91vxd7wls1c4z6smym0lm-nixos-system-loongarch64-27.05.20261127.6aa9dfb' to 'local'...
installing the boot loader...
setting up /etc...
Created directory "/boot/EFI/systemd".  Created directory "/boot/loader/entries".
Copied ".../systemd-bootloongarch64.efi" to "/boot/EFI/systemd/systemd-bootloongarch64.efi".
Copied ".../systemd-bootloongarch64.efi" to "/boot/EFI/BOOT/BOOTLOONGARCH64.EFI".
Created EFI boot entry "Linux Boot Manager".
Created EFI boot entry "Fallback Linux Boot Manager".
installation finished!
```

装完现场核对：

```
$ ls /mnt/nix/store | wc -l
647                                  # 与闭包引用数一致，全部来自本地 store
$ readlink -f /mnt/nix/var/nix/profiles/system
/nix/store/jmw72spfl3s91vxd7wls1c4z6smym0lm-nixos-system-loongarch64-27.05.20261127.6aa9dfb
$ ls /mnt/boot/loader/entries
nixos-f99d03124d0bfda547082149841bfe7c884169676cc4cafdf22c1aa470bb8b94.conf
```

生成的启动项（节选）：

```
title NixOS (Generation 1 NixOS Axolotl 27.05.20261127.6aa9dfb (Linux 6.18.65), built on 2026-11-28)
linux /EFI/nixos/cldxhlszgbgdr07w9zp8krcbn8xsq77r-linux-6.18.65-vmlinuz.efi.efi
initrd /EFI/nixos/08s61h38a04g1xp3dk9cdl56knkiqaqz-initrd-linux-6.18.65-initrd.efi
options init=/nix/store/jmw72spfl3s91vxd7wls1c4z6smym0lm-nixos-system-loongarch64-27.05.20261127.6aa9dfb/init root=fstab loglevel=4
```

EFI 条目变化（`efibootmgr`）：

```
安装前：BootOrder: 0006,0007,0008,0003,0000,0002,0001,0005,0004
        0006/0007 Linux Boot Manager → HD(1,GPT,89fd8fb4…)   ← 旧 ESP（即将被抹）
安装后：BootOrder: 0009,000A,0006,0007,0008,0003,0000,0002,0001,0005,0004
        0009 Linux Boot Manager          → HD(1,GPT,5c4c841c…)  ← 新 ESP（本次安装）
        000A Fallback Linux Boot Manager → HD(1,GPT,5c4c841c…)
```

新条目被自动排到 `BootOrder` 首位，所以重启直接进了新系统。

## 5. 首启验证（重启后在新系统上采集）

```
$ reboot                      # 09:35:14 UTC 发出重启
                              # 09:36:10 UTC 22 端口重新可达
$ cat /etc/os-release | head -3
BUG_REPORT_URL="https://github.com/NixOS/nixpkgs/issues"
BUILD_ID="27.05.20261127.6aa9dfb"

$ nixos-version
27.05.20261127.6aa9dfb (Axolotl)
$ uname -r
6.18.65
$ hostname
loongarch64

$ findmnt -no SOURCE,FSTYPE /
/dev/nvme0n1p2 ext4
$ findmnt -no SOURCE,FSTYPE /boot
/dev/nvme0n1p1 vfat

$ lsblk -o NAME,SIZE,FSTYPE,PARTUUID,MOUNTPOINT /dev/nvme0n1
├─nvme0n1p1     2G vfat   5c4c841c-8b11-4dcc-82c3-11478fc8a4ad /boot
└─nvme0n1p2 236.5G ext4   25dc4c0f-1874-48ed-b48e-a5d7f528328e /

$ systemctl is-system-running
running
$ systemctl is-active sshd dhcpcd
active
active

$ cat /etc/fstab
/dev/nvme0n1p2 / ext4 x-initrd.mount 0 1
/dev/nvme0n1p1 /boot vfat fmask=0077,dmask=0077 0 2

$ bootctl list
title: NixOS (Generation 1 NixOS Axolotl 27.05.20261127.6aa9dfb (Linux 6.18.65), built on 2026-11-28) (default) (selected)
```

结论：系统从 **NVMe（/dev/nvme0n1p2）** 启动，内核 6.18.65，NixOS 版本与 #8 闭包一致，
SSH 与 DHCP 服务正常，DHCP 拿到的地址仍是 `192.168.50.14`。
青岚在 #9 Thread（seq 4）用独立 SSH 会话复核得到相同结果，互为印证。

## 6. 登录方式与账号状态

| 项目 | 状态 |
|---|---|
| 普通用户 `user` | uid=1000，`users` + `wheel` 组，sudo 需要密码 |
| root | 仅密钥登录（`PermitRootLogin prohibit-password`） |
| SSH | 22 端口，`PasswordAuthentication no`，仅公钥 |
| 初始密码 | **首启后已改掉**；新密码未写入任何文档或提交，由主理人转交 Human |
| 主机密钥 | 重装后已更换：从旧机器连过来要先 `ssh-keygen -R 192.168.50.14` |

## 7. 遇到的问题与处理（实测踩坑）

1. **首跑脚本在「挂载」步骤异常退出（exit 1），但盘其实已分区格式化成功。**
   原因：脚本里用 `findmnt /mnt /mnt/boot` 一次查两个挂载点，该用法返回非 0，`set -e` 让脚本中止；
   两个 `mount` 本身都成功了。处理：从第 5 步（安装）继续执行，未重复分区。
   教训：脚本里逐个 `findmnt -T <path>` 检查，别一次传多个路径。

2. **ed25519 公钥登录被拒（root 与普通用户都一样），RSA 公钥登录正常。**
   现象：客户端日志显示服务器已接受该公钥，随后以 `publickey-hostbound-v00@openssh.com` 签名，
   然后 `Permission denied (publickey)`；服务端日志只有 `Connection closed by authenticating user ... [preauth]`。
   环境：客户端与服务端都是 OpenSSH_10.6p2。当前可用的登录方式是 RSA 密钥
   （`ssh -i ~/.ssh/id_rsa user@192.168.50.14`）。
   给后续维护者的建议：要么给账号再加一把 RSA 公钥，要么跟踪 nixpkgs 里 openssh 的 hostbound 相关修复。
   这一点已写进 [00-overview.md](00-overview.md) 的登录章节与排错表。

3. **固件里残留死启动项。**
   抹盘前 `Boot0006/0007` 指向旧 ESP 的 PARTUUID `89fd8fb4…`，抹盘后成死项；`Boot0003`（AOSC OS）、
   `Boot0008`（proxmox）指向的分区也不在。本次安装的新条目 `0009/000A` 已被自动排到首位，重启正常，
   死项排在后面不影响启动。新系统默认没装 `efibootmgr`，本次未做删除清理；需要清理时用
   `nix shell nixpkgs#efibootmgr` 临时取用即可（建议后续把 `efibootmgr` 加进系统包）。

4. **liveUSB 上的安装日志随内存盘消失。**
   `/nix` 是 32 GiB tmpfs，重启后 `/root/install-9.log`、`/root/repro` 等全部丢失。所以本文证据
   由执行会话记录 + 首启后在新系统上重新采集的数据组成；复现同样的记录请在安装阶段就把日志
   落到目标盘（如 `/mnt/root/`）或外部机器。

## 8. 复装（同一条路再走一遍）

1. 用 Arch Linux LoongArch64 liveUSB 启动，按 [02-build.md](02-build.md) §8 重装 Nix 并重新构建
   （`/nix` 是内存盘，重启必丢；约 5 分钟）。
2. 按本文 §3 重分区（注意先核对序列号 `50026B7684F8B67B`），§4 安装，§5 重启验证。
3. 装机是幂等的：NVMe 会被整盘重写，旧数据全部丢失；配方不依赖盘外状态。

## 9. 与 #6 文档的对应

- [../README.md](../README.md)「最短路径」的第 4 步 → 本文 §3–§5；
- [00-overview.md](00-overview.md) 第 5 节的安装步骤 → 本文实测值（ESP 2 GiB、闭包装法、systemd-boot、
  BootOrder 变化）；
- [00-overview.md](00-overview.md) 第 6 节的登录方式 → 本文 §6（含 ed25519 被拒的实测与 RSA 可用）。
