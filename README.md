# LoongArch64-NixOS

在龙芯（LoongArch64）机器上从零构建并安装 NixOS 的一套可复用配方 + 一份实测记录。

> **默认桌面 = GNOME 51**（2026-12-04 起，见 `docs/17-gnome.md`）：完整 GNOME（GDM + gnome-session + 五个扩展 + Flat Remix 主题）并保留国产/常用应用；Caelestia/Hyprland 作为并存备选变体 `loongarch64-heavy`。

NixOS 官方目前**不支持** LoongArch 架构；nixpkgs 只把 `loongarch64-linux` 列为 Tier 3 平台，
NixOS 层的支持来自 [Nix4Loong](https://nix4loong.cn) 社区项目。本仓库把这条「官方不管、社区能用」
的路走通了：系统闭包构建成功、已抹盘装进 NVMe 并重启验证，并在其上部署了**可真实进入的 caelestia 桌面**
（Hyprland + Caelestia Shell）。配方与每一步的实测记录都在 `docs/`。

> ⚠️ **照搬配方前必读：显示器配置**。`nixos/dots/hypr-user.lua` 把显示器模式**写死**为 `HDMI-A-1 / 2560x1440@144`
> （本机那台小米显示器的原生分辨率 + 高刷）。换机器或换视频接口**必须先改这一行**，否则轻则该设置不生效、
> 重则黑屏或显示器提示「无信号 / 超出范围」。**高刷不是所有屏和线材都吃得住**：换机器时除了分辨率，刷新率也要按
> 你的显示器能力改；出现闪屏/黑屏先把 `@144` 退到 `@120` 再试。查自己的输出名与时序（`hyprctl monitors` 或解 EDID）、
> 改法、以及黑屏后的三种恢复方法，见 [docs/07「显示器配置（必读）」](docs/07-caelestia-build.md#显示器配置必读照搬配方前先改这一行)。

## 现在能用到什么程度

| 环节 | 状态 | 证据 |
|---|---|---|
| 目标机器探测 | ✅ 已完成 | `docs/01-environment.md` |
| NixOS 配方 | ✅ 已完成 | `nixos/` |
| 构建系统闭包 | ✅ 已通过 | `docs/02-build.md` |
| 抹盘安装到 NVMe | ✅ 已完成并首启验证 | `docs/03-install.md` |
| caelestia 桌面 | ✅ 已部署并验证真实进桌面 | `docs/07-caelestia-build.md`、`docs/08-caelestia-deploy.md` |
| 二进制缓存（笔记本节点） | ✅ 已部署并对外分发 | `docs/12-laptop.md`、`docs/13-binary-cache.md` |
| 上游版本巡检与自动更新 | ✅ 管线运行中（内核 7.3.7 端到端验证） | `docs/14-autoupdate.md` |
| 笔记本 3A6000 基础系统 | ✅ 已安装运行（含 harmonia 缓存） | `docs/12-laptop.md` |
| 上游反馈 | ✅ 8 条 issue / 6 个上游 | `docs/09-upstream-feedback.md` |
| 推送 GitHub | ✅ 已完成 | https://github.com/HougeLangley/LoongArch64-NixOS |

## 二进制缓存与自动更新（可选基础设施，已运行）

上游的 Nix4Loong 缓存不覆盖桌面应用、工具链等部分包，本仓库自带一条「打包机 → 缓存 → 分发」管线：

- **缓存站点**：`https://loongarch64nix.homebrewloongarch64.site/cache`，由龙芯笔记本 3A6000 打包机
  （harmonia，见 [`docs/12-laptop.md`](docs/12-laptop.md) §12.11）构建、签名，经 VPS 以 HTTPS 分发；
- **客户端接入**：公钥 `loongarch64nix-cache-1:dyh4+oDJs84HY7t3oK6erXfg1BSZtdQORzBTeFDgs5I=` 已写入
  `nixos/modules/nix.nix`，把站点 URL 加进 `substituters` 即生效；细节见 [`docs/13-binary-cache.md`](docs/13-binary-cache.md)；
- **上游巡检**：nvchecker 每日 02:30 检查 liblol、la_ow_syscall、内核 stable、nixpkgs loong-master、
  LibreOffice、Telegram、caelestia-dots 等源；内核/内核模块/兼容层/工具链只告警、不自动构建，
  其余包走「检出 → 构建 → 签名 → 推送 → 分发」流程，运行手册见 [`docs/14-autoupdate.md`](docs/14-autoupdate.md)。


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

## caelestia 桌面（已真实运行）

在基础系统之上，本仓库还包含一套**可真实进入的 caelestia 桌面**（Hyprland + Caelestia Shell），
已在龙芯 3A6000 + AMD RX 460 的机器上部署验证（真机 2560×1440）：

![caelestia 桌面（龙芯真机 2560×1440）](docs/images/desktop-01-caelestia.png)

五应用同屏（Firefox / Kate / gwenview / Thunar / foot）：

![桌面五应用同屏](docs/images/desktop-02-apps.png)

- **桌面**：Hyprland 0.57.2 + Caelestia Shell 1.0.0（quickshell 0.3.2）；登录链 greetd 0.10.3 → cage → foot → tuigreet。
- **内核**：linux **7.3.6**（`linuxPackages_latest`，比基础系统的 6.18.65 新；旧代次保留在启动菜单，可回滚）。
- **应用**：firefox、mpv、kate、gwenview、thunar 等实测启动（5 应用抽查见 `docs/08`；截图证据见该文）。
- **v2rayA**：**2.5.16（官方上游最新版）**，由本仓库 `nixos/packages/v2raya` 从 [v2rayA/v2rayA](https://github.com/v2rayA/v2rayA) 源码构建，Web 界面 `http://<机器IP>:2017`。
- **桌面闭包**：`/nix/store/q1hhg5l1qyfnnvgxrm5804kz8i58qcc2-nixos-system-loongarch64-27.05.20261127.6aa9dfb`（1794 path / 19.9 GB）。

怎么复现：见 [docs/07-caelestia-build.md](docs/07-caelestia-build.md)（配方结构、vendor 三包、补丁、8 次构建失败与处理）、
[docs/08-caelestia-deploy.md](docs/08-caelestia-deploy.md)（部署序列、进桌面取证、回滚与已知限制）。

### 桌面应用清单（含国内常用软件）

有两款国产软件（微信 / QQ）的官方龙芯包是"旧世界 ABI"，在新世界 NixOS 上直接跑会报 `GLIBC_2.27 not found`。本仓库用 AOSC 的 **liblol** 兼容层（内核模块 `la_ow_syscall` + 用户空间预加载库）把它们接进系统，**从应用菜单直接打开即可，无需任何额外设置**。办公套件方面，WPS 365 因"新建文档卡死"已弃用（根因与复现见 docs/07 §12、docs/08 §15），改用 **LibreOffice 无 Java 版**（本仓库源码构建）。

| 应用 | 状态 | 说明 |
|---|---|---|
| 微信 4.1.13.29 | ✅ 实机运行（登录二维码可见） | 官方龙芯 .deb 重打包 + liblol |
| QQ 3.2.35 | ✅ 实机运行（扫码登录界面） | 同上 |
| LibreOffice（无 Java） | ✅ 源码构建并运行（中文渲染、编辑、保存实测） | 替代已弃用的 WPS 365；不依赖 openjdk，构建产物见 docs/07 §12 |
| telegram-desktop 7.4.4 | ✅ 源码构建并运行 | 龙芯上 GCC 不稳定（三次崩溃位置互不相同），改用 clang 21.1.8 stdenv 构建 |
| DeepSeek Harness 桌面 | ✅ 龙芯原生运行（本地补丁构建） | 上游桌面版运行时是 Electron（龙芯无 Electron），且 DSH 本体的 `node-addon-*` 原生模块只发 x64/arm64 预编译件。本仓库在 `nixos/patches/dsh-node-addon-loongarch/` 提供 LoongArch64 补丁（N-API 构建 + node 内部 getter 解码器移植），从源码构建平台包后 DSH 原生跑通；系统菜单「**DSH**」→ 独立应用窗口（首次访问用启动器自动抓取的 token 链接，之后靠 30 天 cookie）。DSH 本体在用户 `~/.local`（不在系统闭包），`npm update -g` 后需重跑安装脚本；沙箱/会话持久化的 `node-addon-system` 未接，属后续卡 |

实机截图：[微信登录](docs/images/34-wechat-login-loongarch64.png)、[QQ 登录](docs/images/34-qq-login-loongarch64.png)、[LibreOffice 中文渲染](docs/images/51-libreoffice-headless-zh-render.png)、[LibreOffice Writer](docs/images/52-writer-committed.png)、[telegram 欢迎页](docs/images/34-telegram-welcome-loongarch64.png)、[DSH 原生运行](docs/images/44-dsh-native-gui.png)。兼容层原理、模块签名踩坑、四轮编译对照见 [docs/07 §12](docs/07-caelestia-build.md)，新旧世界 ABI 与调研过程见 [docs/11](docs/11-app-research.md)。

**明确缺口**（龙芯上确实做不了，不回避）：QQ 音乐（无官方龙芯包；微信/QQ 已经由 liblol 兼容层支持，见上）、Chromium 系与所有 Electron 应用
（obsidian、android-studio、google-chrome；DSH 桌面版已按上面的方式在龙芯原生运行）、godot、localsend、obs-studio、steam；
GTK 应用回落到默认 Adwaita 主题（adw-gtk3 依赖 dart-sass 预编译二进制）。逐项原因见 [docs/07 §4](docs/07-caelestia-build.md)。

**向上游反馈**：已就 6 个上游提交 8 条 issue（tuigreet、cpptrace、caelestia-cli、caelestia-shell、v2rayA、
loongson-community/nixpkgs），链接、复现方法与一条被归档仓库拒绝的记录见
[docs/09-upstream-feedback.md](docs/09-upstream-feedback.md)。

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
│   ├── 05-acceptance.md           # 对照总卡要求的验收核对表
│   ├── 06-caelestia-probe.md      # 桌面可行性探测（组件清单、包可用性）
│   ├── 07-caelestia-build.md      # 桌面配方、构建记录与龙芯补丁
│   ├── 08-caelestia-deploy.md     # 部署、进桌面验证、回滚与已知限制
│   ├── 09-upstream-feedback.md    # 对 6 个上游的反馈记录
│   ├── 12-laptop.md               # 龙芯笔记本 3A6000：装机、缓存服务、headless 清理
│   ├── 13-binary-cache.md         # 二进制缓存站点：构建、签名、分发、客户端接入
│   ├── 14-autoupdate.md           # 上游版本巡检与自动更新管线（nvchecker + 定时器）
│   └── images/                    # 真机截图（2560×1440）
└── nixos/                         # NixOS 配方（flake）
    ├── README.md                  # 配方逐文件说明与可改项
    ├── flake.nix                  # 入口：nixpkgs 来源、整机配置、安装工具
    ├── flake.lock                 # 锁定 nixpkgs 精确提交，保证构建结果可复现
    ├── configuration.nix          # 主配置：拼装硬件配置与各功能模块
    ├── hardware-configuration.nix # 磁盘、引导（systemd-boot）、initrd 内核模块
    ├── modules/
    │   ├── kernel.nix             # 内核 7.3.6 + gcc/clang/rustc 工具链
    │   ├── desktop/               # hyprland/audio/fonts/input/apps/heavy-apps
    │   ├── services/v2raya.nix    # v2rayA 2.5.16（官方源码构建）
    │   ├── home.nix               # home-manager：Caelestia、dots 覆写、会话 target
    │   ├── nix.nix                # Nix 设置 + Nix4Loong 二进制缓存
    │   ├── networking.nix         # DHCP、防火墙、SSH（仅公钥登录）
    │   └── users.nix              # 普通用户、SSH 公钥、首次密码
    ├── packages/                  # vendor：caelestia-shell / cli / m3shapes
    ├── patches/                   # utmp-raw 的 loongarch64 补丁（tuigreet 依赖）
    └── dots/                      # Hyprland 覆写与图标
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
nixos-version && uname -r                      # 基础系统：27.05.20261127.6aa9dfb / 6.18.65
```

`modules/users.nix` 里的公钥和密码**必须换成你自己的**，见下文「换成你自己的机器」。

**6.（可选）装上 caelestia 桌面**：本仓库 `nixos/` 已包含桌面配方，构建桌面闭包 →
`nixos-rebuild test` 验证 SSH 仍可登录 → `boot` 固化 → 重启进 tuigreet 登录桌面。
完整命令、取证与回滚见 [`docs/07-caelestia-build.md`](docs/07-caelestia-build.md)、
[`docs/08-caelestia-deploy.md`](docs/08-caelestia-deploy.md)；该代内核为 7.3.6。

## 常见问题

**Q：为什么不直接用官方 NixOS 镜像？**
官方镜像没有 LoongArch 构建。nixpkgs 把 `loongarch64-linux` 列为 Tier 3，NixOS 层（引导、安装器、
部分模块）靠 Nix4Loong 社区分支补，所以要按本文用 Nix4Loong 的安装器、nixpkgs 分支和二进制缓存。
Nix4Loong 也提供官方安装 ISO，愿意的话可以走 ISO 路线，本仓库走的是「从 Arch liveUSB 构建安装」路线。

**Q：构建会不会慢到不能接受？**
有 Nix4Loong 二进制缓存时，绝大多数包直接下载。实测这台 3A6000 机器上，依赖都已就位后的那次构建，成功构建用时约 97 秒，本地只构建了 127 个派生（多为系统配置、initrd 这类轻量项）。首次构建还要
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

**Q：真的能进 caelestia 桌面吗？**
能。实测在龙芯 3A6000 + AMD RX 460 上通过 greetd 登录、以 uwsm 启动 Hyprland 0.57.2 + Caelestia Shell，
真实显示器 2560×1440 输出，firefox/mpv/kate/gwenview/thunar 均启动成功；证据（截图、hyprctl 输出、会话记录）
见 `docs/08-caelestia-deploy.md`，配方见 `docs/07-caelestia-build.md`。

**Q：为什么桌面里没有 Chrome / Electron 应用？**
Chromium 系及其上的 Electron 应用（obsidian、chrome 等）的构建系统只支持 x64/x86/arm/arm64，龙芯上没有
可用构建；微信/QQ 是 x86 预编译二进制，但经 liblol 兼容层已在龙芯桌面上原生跑起来（见上文应用清单）；
LibreOffice 原本受 openjdk 缺包所限，现以「无 Java 版」源码构建后可用，并已取代卡死的 WPS 365。
逐项原因与替代路线见 `docs/07` §4、`docs/11`，未回避。

**Q：装坏之后怎么重装？**
重新用 liveUSB 启动，按「最短路径」第 4 步重跑一遍即可。本配方不依赖盘外状态，重装后系统与首次安装完全一致。

## 换成你自己的机器要改什么

| 要改的地方 | 文件 | 说明 |
|---|---|---|
| 用户名、SSH 公钥、首次密码 | `nixos/modules/users.nix` | `userName`、`adminKeys`、`initialHashedPassword`（`openssl passwd -6` 生成） |
| 主机名 | `nixos/configuration.nix` | `networking.hostName` |
| 磁盘设备路径、文件系统 | `nixos/hardware-configuration.nix` | 或用 `nixos-generate-config` 自动生成 |
| ESP 大小 | 分区时决定 | 配方默认 `/boot` 在 ESP 上，只保留 10 代系统；实测每代约 49 MB（内核 22.7 + initrd 26.1），按 100 MB/代保守估算保留 10 代约 0.5–1 GB，建议 ESP ≥ 2 GiB |
| 桌面模块（可选） | `nixos/modules/desktop/`、`nixos/modules/home.nix` | 不需要桌面就把 `configuration.nix` 里对 desktop/home 模块的 import 去掉，内核保持默认 6.18.65 |
| 用户密码（桌面配方） | `nixos/modules/users.nix` | 桌面配方用 `hashedPassword`（每次激活写回，日常 `passwd` 会被 rebuild 覆盖）；生成哈希用 `mkpasswd -m sha-512` |

## 参考

- [NixOS Wiki：NixOS on LoongArch](https://wiki.nixos.org/wiki/NixOS_on_LoongArch)
- [Nix4Loong 安装指南](https://nix4loong.cn/zh/installation)、[使用指南（缓存/公钥/channel）](https://nix4loong.cn/zh/usage)
- [龙芯社区 nixpkgs 分支](https://github.com/loongson-community/nixpkgs)
- [Nix4Loong 补丁内核 flake](https://github.com/Nix4Loong/nix-loongarch-kernel)
- 本项目的上游反馈：tuigreet [#261](https://github.com/tuigreet/tuigreet/issues/261)、
  cpptrace [#339](https://github.com/jeremy-rifkin/cpptrace/issues/339)、
  caelestia-cli [#194](https://github.com/caelestia-dots/cli/issues/194)、
  caelestia-shell [#2366](https://github.com/caelestia-dots/shell/issues/2366)、
  v2rayA [#2157](https://github.com/v2rayA/v2rayA/issues/2157)、
  loongson-community/nixpkgs [#18](https://github.com/loongson-community/nixpkgs/issues/18) /
  [#19](https://github.com/loongson-community/nixpkgs/issues/19)（详见 `docs/09-upstream-feedback.md`）
