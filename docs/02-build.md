# 02 — Nix 安装、系统配方与构建记录

- 日期：2026-11-28
- 执行：玄策（编程）
- 关联任务：#8 编写 NixOS LoongArch64 配方并构建通过（替代 #3）
- 机器：`ssh root@192.168.50.14`（龙芯 3A6000 Arch Linux liveUSB，详见 `01-environment.md`）

本文所有输出均为 liveUSB 上的实测摘录。复现脚本见 §8。

## 0. 结果一览

| 项目 | 结果 |
|---|---|
| Nix 版本 | `nix (Nix) 2.34.9`（Nix4Loong 安装器 `nix-installer 2.34.9`） |
| `nix-build` 可用 | 是，`nix-build '<nixpkgs>' -A hello` 产出 `/nix/store/hq9ri4ynsc9rcgnyk7fq1ha5g4gg9xkh-hello-2.12.3`，运行输出 `Hello, world!` |
| nixpkgs 来源 | `github:loongson-community/nixpkgs` 分支 `loong-master`，锁定提交 `6aa9dfb5ba1a3e8fb95f0efe20a7db5674c07792` |
| NixOS 版本 | `27.05.20261127.6aa9dfb (Axolotl)`，内核 `6.18.65`，systemd `262.2` |
| 构建命令 | `cd nixos && nix build . --out-link /tmp/nixos-result` |
| **系统闭包 store path** | `/nix/store/jmw72spfl3s91vxd7wls1c4z6smym0lm-nixos-system-loongarch64-27.05.20261127.6aa9dfb` |
| 闭包大小 | 647 个 store path，NAR 合计 1,723,901,592 字节（约 1.72 GB） |
| 构建耗时 | 97 秒（09:21:33 → 09:23:10 UTC，含从 GitHub 拉 nixpkgs 源码） |
| 缓存命中 | 603 个 path 直接从 `https://cache.nix4loong.cn` 下载；127 个在本机构建，全部是 NixOS 系统装配派生项（etc/单元文件/initrd 等，哈希随配置变化，必然本地生成）+ `glibc-locales`（因设置了 `zh_CN.UTF-8`）。**没有任何软件包需要本地编译。** |
| `nix flake check` | `all checks passed!` |

## 1. 构建环境要点（影响后续步骤的三个实测发现）

### 1.1 liveUSB 根文件系统只有 256 MB 可写，必须先把 /nix 挂成 tmpfs

```
$ mount | grep " / "
airootfs on / type overlay (rw,...,upperdir=/run/archiso/cowspace/persistent_ARCH_202610/loong64/upperdir,...)
$ mount | grep cowspace
cowspace on /run/archiso/cowspace type tmpfs (rw,relatimes,size=262144k,...)
$ df -h / | tail -1
airootfs        256M  5.2M  251M   3% /
```

archiso 的 overlay 上层是一个 256 MB 的 tmpfs。直接在 `/` 下装 Nix（默认装到 `/nix/store`）必然写满失败。机器有 64 GB 内存，所以先把 `/nix` 挂成 32 GB tmpfs：

```bash
mkdir -p /nix
mount -t tmpfs -o size=32g tmpfs /nix
```

注意这是内存盘：liveUSB 一重启，Nix 和整个 store 就没了，要重新走本文 §2–§4。构建产物（闭包）也因此不能跨重启保留。

### 1.2 tmpfs 根目录默认 1777，Nix 守护进程拒绝

第一次跑安装器报错：

```
error: Path "/nix" is world-writable or a symlink. That's not allowed for security.
```

tmpfs 挂载点默认权限是 `1777`（人人可写 + sticky）。Nix 出于安全要求 store 根目录不能全局可写。修正：`chmod 0755 /nix`，再重跑安装器。

### 1.3 这个版本的安装器没有 `--no-add-channel`

`nix-installer install --help` 列出的参数里有 `--add-channel`（加上它才会加 channel），默认不加。所以 `nix4loong-infect` 脚本里写的 `--no-add-channel` 在这里会报 `unexpected argument`，直接去掉即可。

## 2. 在 liveUSB 上安装 Nix（Nix4Loong 安装器）

### 2.1 代理环境变量

安装器要下载的东西（安装器本体、Nix 静态包）都由 `download.nix4loong.cn` 302 跳到南京大学镜像，直连可达。但为了保险（万一有请求落到 github.com），执行前设置代理，并把国内镜像放进 `no_proxy` 让它们直连：

```bash
export http_proxy="http://192.168.50.29:20171"  https_proxy="http://192.168.50.29:20171"
export HTTP_PROXY="$http_proxy"                 HTTPS_PROXY="$https_proxy"
export no_proxy="localhost,127.0.0.1,192.168.50.14,192.168.50.29,cache.nix4loong.cn,download.nix4loong.cn,install.nix4loong.cn,hydra.nix4loong.cn,mirrors.nju.edu.cn,mirror.sysu.edu.cn,api.github.com"
export NO_PROXY="$no_proxy"
```

### 2.2 安装

```bash
# 下载安装器（302 → https://mirrors.nju.edu.cn/nix4loong/nix-installer/latest/nix-installer-loongarch64-linux）
curl -sSf -L -m 60 -o /tmp/nix-installer https://download.nix4loong.cn/nix-installer/latest/nix-installer-loongarch64-linux
chmod +x /tmp/nix-installer
/tmp/nix-installer install --no-confirm
```

成功输出：

```
 INFO nix-installer 2.34.9 (Nix 2.34.9)
 INFO Step: Create directory `/nix`
 INFO Step: Provision Nix
 INFO Step: Create build users (UID 30001-30032) and group (GID 30000)
 INFO Step: Configure Nix
 INFO Step: Create or insert file `/etc/environment`
 INFO Step: Create directory `/etc/tmpfiles.d`
 INFO Step: Configure upstream Nix daemon service
 INFO Step: Remove directory `/nix/temp-install-dir`
 INFO Running self test for shell sh
 INFO Running self test for shell bash
 INFO Running self test for shell zsh
Nix was installed successfully!
```

安装器生成的内容：
- `/etc/nix/nix.conf`：`extra-experimental-features = nix-command flakes`、`auto-optimise-store = true`、`extra-nix-path = nixpkgs=flake:nixpkgs`
- `/etc/nix/nix.custom.conf`（安装器按选项写入）：
  ```
  extra-system-features = gccarch-la64v1.0 gccarch-loongarch64
  substituters = https://cache.nix4loong.cn https://mirrors.nju.edu.cn/nix-channels/store https://cache.nixos.org
  trusted-public-keys = cache.nix4loong.cn-2:ezZrinY0iBgG5wY+KJOATVPjtNQnQI3skCWrur4rnPk= cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY=
  ```
  （已经配好 Nix4Loong 缓存和轮换后的 `-2` 公钥。）
- systemd 服务 `/etc/systemd/system/nix-daemon.service` → 指向 store 里的 `nix-2.34.9/lib/systemd/system/nix-daemon.service`，已启动。
- 32 个构建用户 `nixbld1`–`nixbld32`（UID 30001–30032）、组 `nixbld`（GID 30000）。

每次新开 shell 要先加载环境：

```bash
. /nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh
```

### 2.3 验证 Nix 与 nix-build

```
$ nix --version; nix-build --version
nix (Nix) 2.34.9
nix-build (Nix) 2.34.9

$ systemctl is-active nix-daemon
active

$ nix store ping
Store URL: local
Version: 2.34.9
Trusted: 1

$ time nix-build '<nixpkgs>' -A hello --no-out-link
unpacking 'https://channels.nixos.org/nixpkgs-unstable/nixexprs.tar.zst' into the Git cache...
this path will be fetched (75.8 KiB download, 284.6 KiB unpacked):
  /nix/store/hq9ri4ynsc9rcgnyk7fq1ha5g4gg9xkh-hello-2.12.3
copying path '/nix/store/hq9ri4ynsc9rcgnyk7fq1ha5g4gg9xkh-hello-2.12.3' from 'https://cache.nix4loong.cn'...
/nix/store/hq9ri4ynsc9rcgnyk7fq1ha5g4gg9xkh-hello-2.12.3
nix-build ... 2:05.00 total

$ /nix/store/hq9ri4ynsc9rcgnyk7fq1ha5g4gg9xkh-hello-2.12.3/bin/hello
Hello, world!
```

**注意**：安装器默认把 `<nixpkgs>` 指向 **上游** `channels.nixos.org/nixpkgs-unstable`（见第一行 unpacking），不是龙芯社区分支。这个只适合做冒烟测试；真正的系统构建必须像 §4 那样用 flake 显式锁定 `loongson-community/nixpkgs`。装到硬盘的系统里，`modules/nix.nix` 已把 `nix.registry.nixpkgs` 指向锁定版本，不受此影响。

## 3. 给 nix-daemon 配代理（拉 GitHub 上的 nixpkgs 源码）

flake 输入 `github:loongson-community/nixpkgs` 的解析走 `api.github.com`（直连可用），源码包走 `github.com/.../archive/<rev>.tar.gz`（直连不稳定，必须走代理，见 `01-environment.md` §4.3）。下载由 **nix-daemon** 进程执行，所以代理要写进它的 systemd 环境：

```bash
mkdir -p /etc/systemd/system/nix-daemon.service.d
cat > /etc/systemd/system/nix-daemon.service.d/proxy.conf <<'EOF'
[Service]
Environment="http_proxy=http://192.168.50.29:20171"
Environment="https_proxy=http://192.168.50.29:20171"
Environment="HTTP_PROXY=http://192.168.50.29:20171"
Environment="HTTPS_PROXY=http://192.168.50.29:20171"
Environment="no_proxy=localhost,127.0.0.1,cache.nix4loong.cn,download.nix4loong.cn,install.nix4loong.cn,hydra.nix4loong.cn,mirrors.nju.edu.cn,mirror.sysu.edu.cn,api.github.com"
Environment="NO_PROXY=localhost,127.0.0.1,cache.nix4loong.cn,download.nix4loong.cn,install.nix4loong.cn,hydra.nix4loong.cn,mirrors.nju.edu.cn,mirror.sysu.edu.cn,api.github.com"
EOF
systemctl daemon-reload && systemctl restart nix-daemon
```

验证：`systemctl show nix-daemon -p Environment` 能看到 `https_proxy=...`。实际构建日志证实缓存下载全部直连 `cache.nix4loong.cn`（603 次 copying），GitHub 源码包经代理拉取成功（期间有 2 次 15 秒超时后自动重试成功，见 §7）。

## 4. 配方（nixos/ 目录）

| 文件 | 内容 |
|---|---|
| `flake.nix` | 输入 `nixpkgs = github:loongson-community/nixpkgs/loong-master`；输出 `nixosConfigurations.loongarch64`、`packages.loongarch64-linux.{default, nixos-install, nixos-generate-config, nixos-enter}`、`checks.loongarch64-linux.system`；通过 `specialArgs` 把 `nixpkgs` 输入传给模块 |
| `flake.lock` | 构建时生成，锁定 rev `6aa9dfb5…`、narHash `sha256-6bDn7GATqDqHFHMMiv9WRcPOc3q0s2el/yER5z6M09Q=` |
| `configuration.nix` | 主机名 `loongarch64`、`system.stateVersion = "26.05"`、时区 `Asia/Shanghai`、locale `zh_CN.UTF-8`（`LC_MESSAGES` 用英文）、基础软件 vim/git/curl/wget/htop/tmux、`boot.tmp.cleanOnBoot`、`zramSwap` |
| `hardware-configuration.nix` | `nixpkgs.hostPlatform = loongarch64-linux`；systemd-boot（`canTouchEfiVariables = true`，`configurationLimit = 10`）；initrd 模块 nvme/xhci_pci/usb_storage/ahci/sd_mod；`/dev/nvme0n1p2` → `/`（ext4），`/dev/nvme0n1p1` → `/boot`（vfat，`fmask=0077 dmask=0077`）；无磁盘 swap |
| `modules/nix.nix` | `experimental-features = nix-command flakes`；缓存 `cache.nix4loong.cn` + 南大镜像，公钥只认 `-2`；`nix.registry.nixpkgs.flake = nixpkgs`（锁定版本）；`nix.channel.enable = false`；每周 gc 30 天 |
| `modules/networking.nix` | `useDHCP`、防火墙开启、openssh（`PasswordAuthentication no`、`KbdInteractiveAuthentication no`、`PermitRootLogin prohibit-password`、`X11Forwarding no`），附固定 IP 示例 |
| `modules/users.nix` | 普通用户 `user`（`wheel` 组，sudo 要密码），SSH 公钥 = host 机 `~/.ssh/id_ed25519.pub` + `id_rsa.pub`；root 同一组公钥（仅密钥登录）；`initialHashedPassword` 为随机密码的 sha512-crypt 哈希（明文只在团队 Thread 里交给 Human，装好后请 `passwd` 修改；公开仓库前建议换成自己的哈希） |
| `README.md` | 目录说明、技术路线、构建/安装/重建命令、换成自己公钥的方法 |

### 设计取舍（都有来源）

- **nixpkgs 用社区分支**：官方 NixOS/nixpkgs 对 `loongarch64-linux` 只是 Tier 3；Nix4Loong 文档明确推荐 Flakes 指向 `github:loongson-community/nixpkgs`（很多关键改动未上游化）。实测该分支 `loong-master` = NixOS `27.05pre`，`loongarch64-linux` 已在 `lib/systems/flake-systems.nix` 里，flakes 直接可用。来源：https://nix4loong.cn/en/usage 、https://wiki.nixos.org/wiki/NixOS_on_LoongArch
- **缓存公钥只用 `-2`**：Nix4Loong 2026-11-10 公告，旧 `-1` 因上游 Hydra 漏洞作废，12-10 停签。来源：https://nix4loong.cn/en/usage#binary-cache
- **systemd-boot**：Nix4Loong 的 Hydra 系统闭包（hydra-jobs `nixpkgs/closures.nix`）和官方安装镜像都用 `boot.loader.systemd-boot.enable = true`，龙架构的 systemd-boot 包因此在缓存里（本次构建日志里 `systemd-boot` 本地装配只需几秒）。GRUB 作为备选写在配置注释里。
- **内核用 nixpkgs 自带**：本机硬件 `lspci -k` 实测——网卡 Realtek RTL8111/8168（`r8169`）、显卡 AMD RX 460（`amdgpu`）、龙芯 AHCI/xHCI/HDAC 全是主线驱动；Nix4Loong 补丁内核解决的是 Motorcomm YT6801 网卡、龙芯温控 hwmon、PixArt 触摸板等本机没有的硬件，所以不引入第三方内核 flake（少一个 GitHub 依赖，构建更快）。
- **分区用设备路径**：`/dev/nvme0n1p1`/`p2`，这样配方在分区前就能完整构建，也和 `01-environment.md` 确认的唯一 NVMe 对应；安装卡可用 `nix run .#nixos-generate-config -- --root /mnt --show-hardware-config` 重新生成带 UUID 的版本覆盖。
- **不加 `hardware.enableRedistributableFirmware`**：基础系统无桌面，AMD 显卡固件（linux-firmware 约 1 GB、源码在 GitHub）对无头运行非必需；需要桌面时再加（配置注释已写）。

## 5. 构建

把 `nixos/` 目录复制到 liveUSB（`tar czf - nixos | ssh root@192.168.50.14 'tar xzf - -C /root/'`），然后在 liveUSB 上：

```bash
. /nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh
cd /root/nixos
nix build . --out-link /tmp/nixos-result --print-build-logs
readlink -f /tmp/nixos-result
```

结果：

```
Sat Nov 28 09:21:33 UTC 2026
unpacking 'github:loongson-community/nixpkgs/6aa9dfb5ba1a3e8fb95f0efe20a7db5674c07792' into the Git cache...
...（603 行 copying path ... from 'https://cache.nix4loong.cn'，127 行 building ...）
building '/nix/store/jb5zj04kvd3yi6gd1p3f19g1rj9i46gk-nixos-system-loongarch64-27.05.20261127.6aa9dfb.drv'...
BUILD_EXIT=0
Sat Nov 28 09:23:10 UTC 2026
/nix/store/jmw72spfl3s91vxd7wls1c4z6smym0lm-nixos-system-loongarch64-27.05.20261127.6aa9dfb
```

完整日志 2210 行保存在 liveUSB 的 `/root/nixos-build.log`（内存盘，重启即失）。构建完成后 `/nix/store` 共 3.4 GB（含 nixpkgs 源码、闭包和中间产物）。

本机构建的 127 个派生项分类（`grep '^building'` 去重后）：系统装配类（`etc`、`*-unit-*.service`、`system-units`、`initrd-*`、`activate`、`nix.conf`、`etc-fstab`、`*-authorized_keys`、`users-groups.json`、`boot.json`、`system-path` 等，NixOS 每台机器都必须本地生成）、`initrd-linux-6.18.65`、`linux-6.18.65-modules-shrunk`、`systemd-boot`、`install-systemd-boot.sh`、`hwdb.bin`、`glibc-locales-2.44-57`。其中只有 `glibc-locales` 是真正跑了 configure/make 的（约 30 秒）。

### flake.lock（构建时自动生成，已复制回仓库）

```json
{
  "nodes": {
    "nixpkgs": {
      "locked": {
        "lastModified": 1795821342,
        "narHash": "sha256-6bDn7GATqDqHFHMMiv9WRcPOc3q0s2el/yER5z6M09Q=",
        "owner": "loongson-community",
        "repo": "nixpkgs",
        "rev": "6aa9dfb5ba1a3e8fb95f0efe20a7db5674c07792",
        "type": "github"
      },
      "original": { "owner": "loongson-community", "ref": "loong-master", "repo": "nixpkgs", "type": "github" }
    },
    "root": { "inputs": { "nixpkgs": "nixpkgs" } }
  },
  "root": "root",
  "version": 7
}
```

## 6. 验证

### 6.1 版本与大小

```
$ /tmp/nixos-result/sw/bin/nixos-version
27.05.20261127.6aa9dfb (Axolotl)

$ nix path-info -S /nix/store/jmw72spfl3s91vxd7wls1c4z6smym0lm-nixos-system-loongarch64-27.05.20261127.6aa9dfb
/nix/store/jmw72spfl3s91vxd7wls1c4z6smym0lm-nixos-system-loongarch64-27.05.20261127.6aa9dfb	 1723901592
$ nix-store -qR /nix/store/jmw72spf... | wc -l
647
```

### 6.2 闭包内容抽查（都在 /tmp/nixos-result/ 下）

```
$ cat boot.json（摘录）
  "initrd": "/nix/store/08s61h38a04g1xp3dk9cdl56knkiqaqz-initrd-linux-6.18.65/initrd",
  "kernel": "/nix/store/cldxhlszgbgdr07w9zp8krcbn8xsq77r-linux-6.18.65/vmlinuz.efi",
  "kernelParams": [ "root=fstab", "loglevel=4", "lsm=landlock,yama,bpf" ],
  "label": "NixOS Axolotl 27.05.20261127.6aa9dfb (Linux 6.18.65)",
  "system": "loongarch64-linux"

$ ls -laL kernel initrd        → 22.7 MB  kernel（vmlinuz.efi）, 26.1 MB  initrd
$ cat etc/fstab
/dev/nvme0n1p2 /     ext4 x-initrd.mount 0 1
/dev/nvme0n1p1 /boot vfat fmask=0077,dmask=0077 0 2

$ grep -E "^(PasswordAuthentication|PermitRootLogin|KbdInteractiveAuthentication|X11Forwarding)" etc/ssh/sshd_config
KbdInteractiveAuthentication no
PasswordAuthentication no
PermitRootLogin prohibit-password
X11Forwarding no

$ ls etc/systemd/system/multi-user.target.wants/ | grep -E "ssh|dhcpcd|firewall"
dhcpcd.service
sshd-keygen.service
sshd.service

$ grep -E "substituters|trusted-public-keys|experimental" etc/nix/nix.conf
experimental-features = nix-command flakes
extra-substituters = https://cache.nix4loong.cn https://mirrors.nju.edu.cn/nix4loong/store
extra-trusted-public-keys = cache.nix4loong.cn-2:ezZrinY0iBgG5wY+KJOATVPjtNQnQI3skCWrur4rnPk=

$ cat etc/systemd/zram-generator.conf
[zram0]
compression-algorithm=zstd
swap-priority=5
zram-size=50 / 100 * ram
```

内核 + initrd 共约 49 MB 一代，`configurationLimit = 10` 时 EFI 分区约需 0.5 GB 放内核；1 GiB 的 ESP 够用，2 GiB 更宽裕。

### 6.3 关键配置项求值（`nix eval .#nixosConfigurations.loongarch64.config.<项>`）

```
nixpkgs.hostPlatform.system                              "loongarch64-linux"
nixpkgs.hostPlatform.linuxArch                           "loongarch"
users.users.user.isNormalUser                    true
users.users.user.extraGroups                     [ "wheel" ]
services.openssh.enable                                  true
services.openssh.settings.PasswordAuthentication         false
services.openssh.settings.PermitRootLogin                "prohibit-password"
boot.loader.systemd-boot.enable                          true
boot.loader.systemd-boot.configurationLimit              10
boot.loader.efi.canTouchEfiVariables                     true
boot.kernelPackages.kernel.version                       "6.18.65"
fileSystems."/".device                                   "/dev/nvme0n1p2"
fileSystems."/".fsType                                   "ext4"
fileSystems."/boot".device                               "/dev/nvme0n1p1"
fileSystems."/boot".fsType                               "vfat"
networking.hostName                                      "loongarch64"
networking.useDHCP                                       true
networking.firewall.enable                               true
system.stateVersion                                      "26.05"
system.nixos.version                                     "27.05.20261127.6aa9dfb"
nix.channel.enable                                       false
nix.registry.nixpkgs.flake.rev                           "6aa9dfb5ba1a3e8fb95f0efe20a7db5674c07792"
zramSwap.enable                                          true
i18n.defaultLocale                                       "zh_CN.UTF-8"
```

在 hardware-configuration.nix 加入 `nixpkgs.hostPlatform` 一行后重新 `nix build .`，得到完全相同的 store path（该选项不改变派生项哈希）。

### 6.4 flake 输出

```
$ nix flake check
checking flake output 'checks'...
running 0 flake checks...
all checks passed!

$ nix flake show（去掉颜色码）
├───checks
│   └───loongarch64-linux
│       └───system: derivation 'nixos-system-loongarch64-27.05.20261127.6aa9dfb'
├───nixosConfigurations
│   └───loongarch64: NixOS configuration
└───packages
    └───loongarch64-linux
        ├───default: package 'nixos-system-loongarch64-27.05.20261127.6aa9dfb'
        ├───nixos-enter: package 'nixos-enter'
        ├───nixos-generate-config: package 'nixos-generate-config'
        └───nixos-install: package 'nixos-install'
```

`nix run .#nixos-install -- …`、`nix run .#nixos-generate-config -- …`、`nix build .#nixos-enter` 都能正常启动脚本（liveUSB 没有 `man`，所以 `--help` 显示 "No manual entry"，属正常）。

## 7. 构建日志里的警告（都无害，但要知道）

| 警告 | 原因 / 处理 |
|---|---|
| `unable to download 'https://github.com/loongson-community/nixpkgs/archive/6aa9dfb….tar.gz': Timeout was reached … retrying (attempt 1/5)`、`(attempt 2/5)` | github.com 直连/代理偶发超时，Nix 自动重试第 3 次成功。若 5 次都失败：重跑 `nix build`（已下载的缓存不丢），或临时改用不依赖 GitHub 的源：`nix build . --override-input nixpkgs https://download.nix4loong.cn/nix-channels/loong-master/nixexprs.tar.xz`（注意这样 flake.lock 会变） |
| `warning: creating lock file "/root/nixos/flake.lock"` | 首次构建生成锁文件，正常；已复制回仓库 |
| `install-info: warning: no info dir entry in system-path/share/info/gawknotes.info` | nixpkgs 自身 `system-path` 派生项的老问题，不影响系统 |
| `glibc-locales> configure: WARNING:` | glibc 的 configure 脚本固有输出，构建成功 |

## 8. 复现脚本

在 liveUSB 上以 root 执行（假设 §2 的代理环境变量已设置）：

```bash
#!/bin/sh
# 1) /nix 内存盘 + 权限
mkdir -p /nix && mount -t tmpfs -o size=32g tmpfs /nix && chmod 0755 /nix
# 2) 安装 Nix
curl -sSf -L -m 60 -o /tmp/nix-installer https://download.nix4loong.cn/nix-installer/latest/nix-installer-loongarch64-linux
chmod +x /tmp/nix-installer && /tmp/nix-installer install --no-confirm
# 3) nix-daemon 代理（§3 的 drop-in），然后
systemctl daemon-reload && systemctl restart nix-daemon
. /nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh
# 4) 冒烟
nix --version && nix-build '<nixpkgs>' -A hello --no-out-link
# 5) 构建（nixos/ 已复制到 /root/nixos，flake.lock 随仓库带上则不会联网解析 nixpkgs 分支）
cd /root/nixos && nix build . --out-link /tmp/nixos-result && readlink -f /tmp/nixos-result
nix flake check
```

## 9. 给安装卡（抹盘安装）的输入

- 闭包可直接装：`nix run .#nixos-install -- --root /mnt --system /nix/store/jmw72spfl3s91vxd7wls1c4z6smym0lm-nixos-system-loongarch64-27.05.20261127.6aa9dfb --no-root-passwd`（前提：分区与 `hardware-configuration.nix` 一致——ESP=`/dev/nvme0n1p1` 挂 `/mnt/boot`、ext4 根=`/dev/nvme0n1p2` 挂 `/mnt`）。这样 `nixos-install` 会从 liveUSB 的 `/nix/store` 复制闭包到 `/mnt/nix/store`，不再联网。
- 若安装卡改了分区表或想用 UUID：先用 `nix run .#nixos-generate-config -- --root /mnt --show-hardware-config > hardware-configuration.nix` 重新生成（它会把 `nixpkgs.hostPlatform`、`fileSystems`（含 UUID）写好；systemd-boot 两行需从现有文件搬过去或用 `--boot-loader` 选项），再 `nix build .` 一次（全部命中缓存，约 1–2 分钟）后 `nixos-install --root /mnt --flake .#loongarch64`。
- `nixos-install` 的 `--system`/`--flake` 构建都是以 `--store /mnt` 进行，并把 liveUSB 的 `/nix/store` 作为额外 substituter（脚本内 `sub="auto?trusted=1"`）。
- systemd-boot 首装会尝试 `efibootmgr` 写 NVRAM；若固件不支持，把 `boot.loader.efi.canTouchEfiVariables` 改为 `false` 重建（装到 `EFI/BOOT/BOOTLOONGARCH64.EFI`）。
- `/nix` 是内存盘：liveUSB 重启后要按 §8 重装 Nix 再构建（约 5 分钟）。
- 首次登录：用户 `user`，SSH 公钥为 host 机的 `~/.ssh/id_ed25519.pub` / `id_rsa.pub`（root 同样可用密钥直登）。控制台/sudo 密码见团队 Thread（玄策在 #8 Thread 交付时附上），登录后请立即 `passwd` 修改。
