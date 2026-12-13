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
| caelestia 桌面 | ✅ 已部署并验证真实进桌面（现为并存备选变体） | `docs/07-caelestia-build.md`、`docs/08-caelestia-deploy.md` |
| GNOME 51 桌面（默认桌面） | ✅ 2026-12-04 起为默认（GDM + gnome-session + 五个扩展 + Flat Remix 主题） | `docs/17-gnome.md` |
| 二进制缓存（笔记本节点） | ✅ 已部署并对外分发（stable + unstable 双源，各自独立密钥；发布的是台式机实际部署的配置，备选配置不再发布） | `docs/12-laptop.md`、`docs/13-binary-cache.md`、`docs/15-unstable.md` |
| 上游版本巡检与自动更新 | ✅ 管线运行中（stable 每日发布 + unstable 夜间跟随构建；告警按构建失败/分发失败/发布前检查失败/状态页未更新分类；每周垃圾回收有夜间构建守卫并为成功输出建 GC 根） | `docs/14-autoupdate.md`、`docs/15-unstable.md` |
| 自定义产物即时发布 | ✅ 已落地（chromium / 内核 / DSH 桌面等专项产物一条命令签名发布，客户端脚本验证拉取） | `docs/20-instant-update.md` |
| 切换系统的放行门槛 | ✅ 已落地并实测：没有「试启动通过」的放行记录就拒绝切换；两道闸——周日窗口之外拒绝切换、会落到本地编译则拒绝；演练模式、机器锁、审计留痕 | `docs/22-deploy-gate.md` |
| 台式机每周日自动更新（不在台式机上编译） | ✅ 已上线，首次启用 2026-12-20 的周日窗口（有人在用则跳过；缺产物则不更新、等下周） | `docs/26-desktop-access.md`、`docs/27-desktop-updates.md` |
| Chromium 158（龙芯移植，不含 Google 凭证） | ✅ 由笔记本管线构建并发布到两套二进制缓存；带 Google 凭证的版本已于 2026-12-11 彻底放弃，并从台式机与笔记本上全部删除（见 `docs/18-chromium.md` 的状态与 `docs/21-known-issues.md` §21.3）；台式机默认浏览器是 Firefox | `docs/18-chromium.md` |
| 内核 7.3.8（clang-23 + full-LTO + 实时） | ✅ 台式机运行中；7.3.7 回滚启动项实测可用 | `docs/19-kernel.md` |
| 原生 DeepSeek Harness 桌面 0.34.0 | ✅ Nix 包已装进台式机并发布缓存（dsh 内核全源码构建，无入库二进制） | `docs/20-dsh-desktop.md` |
| 笔记本 3A6000 基础系统 | ✅ 已安装运行（含 harmonia 缓存） | `docs/12-laptop.md` |
| 上游反馈 | ✅ 8 条 issue / 6 个上游 | `docs/09-upstream-feedback.md` |
| 推送 GitHub | ✅ 已完成 | https://github.com/HougeLangley/LoongArch64-NixOS |

> 仍然存在的已知问题（微信识字子进程崩溃记录噪音、Electron 版本落后、SSH 密钥类型限制等）与各自的临时规避、
> 复查条件、负责人，见 [`docs/21-known-issues.md`](docs/21-known-issues.md)。
> DSH 桌面的图片花屏已本地修复（2026-12-11，默认改走 X11 后端、GPU 加速保留），见
> [`docs/20-dsh-desktop.md`](docs/20-dsh-desktop.md) §20.8。

## 二进制缓存与自动更新（可选基础设施，已运行）

上游的 Nix4Loong 缓存不覆盖桌面应用、工具链等部分包，本仓库自带一条「打包机 → 缓存 → 分发」管线：

- **缓存站点**：`https://loongarch64nix.homebrewloongarch64.site/cache`，由龙芯笔记本 3A6000 打包机
  （harmonia，见 [`docs/12-laptop.md`](docs/12-laptop.md) §12.11）构建、签名，经 VPS 以 HTTPS 分发；
- **客户端接入**：公钥 `loongarch64nix-cache-1:dyh4+oDJs84HY7t3oK6erXfg1BSZtdQORzBTeFDgs5I=` 已写入
  `nixos/modules/nix.nix`，把站点 URL 加进 `substituters` 即生效；细节见 [`docs/13-binary-cache.md`](docs/13-binary-cache.md)；
- **上游巡检**：nvchecker 每日 02:30 检查 liblol、la_ow_syscall、内核 stable、nixpkgs loong-master、
  LibreOffice、Telegram、caelestia-dots 等源；内核/内核模块/兼容层/工具链只告警、不自动构建，
  其余包走「检出 → 构建 → 签名 → 推送 → 分发」流程，运行手册见 [`docs/14-autoupdate.md`](docs/14-autoupdate.md)。
- **unstable 源（第二套，独立分发）**：跟随 nixpkgs-unstable 的独立缓存（独立目录、独立签名密钥、
  独立 URL `/cache-unstable`），每日夜间构建精选包并签名发布，带失败告警与处理手册；
  见 [`docs/15-unstable.md`](docs/15-unstable.md)。
- **失败告警**：构建失败、超时被杀、笔记本失联都会进台账并触发告警；告警经团队自用的 ntfy 私有频道
  触达，演练已验证。处理流程见
  [`nixos/unstable-build/RUNBOOK.md`](nixos/unstable-build/RUNBOOK.md) 与 [`docs/15-unstable.md`](docs/15-unstable.md) §15.19。
- **自定义产物即时发布**：chromium、内核变体、deepseek-harness-desktop 等专项构建产物不进每日队列，
  构建完成后用 `nixos/cache-node/publish-artifact.sh` 一条命令签名发布，客户端用
  `nixos/scripts/dsh-desktop/verify-pull-from-unstable-cache.sh` 做带签名校验的拉取验证；
  见 [`docs/20-instant-update.md`](docs/20-instant-update.md)。
- **发布后拉不到新包？** 这是 Nix 把「查不到」在本地记了一小时（查询负缓存），不是网络或签名坏了；
  处理办法与本项目的长期处置（负缓存改为 60 秒、发布先数据后索引）见
  [`docs/13-binary-cache.md`](docs/13-binary-cache.md) §13.10 与 [`docs/23-troubleshooting.md`](docs/23-troubleshooting.md)。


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

> 本节是 caelestia 桌面代的实测记录（2026-11-29 前后，当时内核 7.3.6）。2026-12-04 起默认桌面已切换为
> GNOME 51（见 [`docs/17-gnome.md`](docs/17-gnome.md)），caelestia/Hyprland 保留为并存备选变体
> `loongarch64-heavy`；台式机内核现为 7.3.8（见 [`docs/19-kernel.md`](docs/19-kernel.md)）。

在基础系统之上，本仓库还包含一套**可真实进入的 caelestia 桌面**（Hyprland + Caelestia Shell），
已在龙芯 3A6000 + AMD RX 460 的机器上部署验证（真机 2560×1440）：

![caelestia 桌面（龙芯真机 2560×1440）](docs/images/desktop-01-caelestia.png)

五应用同屏（Firefox / Kate / gwenview / Thunar / foot）：

![桌面五应用同屏](docs/images/desktop-02-apps.png)

- **桌面**：Hyprland 0.57.2 + Caelestia Shell 1.0.0（quickshell 0.3.2）；登录链 greetd 0.10.3 → cage → foot → tuigreet。
- **内核**：linux 7.3.6（该 caelestia 部署代的实测值；台式机当前内核为 7.3.8，见 `docs/19-kernel.md`）。
- **应用**：firefox、mpv、kate、gwenview、thunar 等实测启动（5 应用抽查见 `docs/08-caelestia-deploy.md`；截图证据见该文）。
- **v2rayA**：**2.5.16（官方上游最新版）**，由本仓库 `nixos/packages/v2raya` 从 [v2rayA/v2rayA](https://github.com/v2rayA/v2rayA) 源码构建，Web 界面 `http://<机器IP>:2017`。
- **桌面闭包**：`/nix/store/q1hhg5l1qyfnnvgxrm5804kz8i58qcc2-nixos-system-loongarch64-27.05.20261127.6aa9dfb`（1794 path / 19.9 GB）。

怎么复现：见 [docs/07-caelestia-build.md](docs/07-caelestia-build.md)（配方结构、vendor 三包、补丁、8 次构建失败与处理）、
[docs/08-caelestia-deploy.md](docs/08-caelestia-deploy.md)（部署序列、进桌面取证、回滚与已知限制）。

### 桌面应用清单（含国内常用软件）

有两款国产软件（微信 / QQ）的官方龙芯包是"旧世界 ABI"，在新世界 NixOS 上直接跑会报 `GLIBC_2.27 not found`。本仓库用 AOSC 的 **liblol** 兼容层（内核模块 `la_ow_syscall` + 用户空间预加载库）把它们接进系统，**从应用菜单直接打开即可，无需任何额外设置**。办公套件方面，WPS 365 因"新建文档卡死"已弃用（根因与复现见 docs/07-caelestia-build.md §12、docs/08-caelestia-deploy.md §15），改用 **LibreOffice 无 Java 版**（本仓库源码构建）。

| 应用 | 状态 | 说明 |
|---|---|---|
| 微信 4.1.13.29 | ✅ 实机运行（登录二维码可见） | 官方龙芯 .deb 重打包 + liblol |
| QQ 3.2.35 | ✅ 实机运行（扫码登录界面） | 同上 |
| LibreOffice（无 Java） | ✅ 源码构建并运行（中文渲染、编辑、保存实测） | 替代已弃用的 WPS 365；不依赖 openjdk，构建产物见 docs/07-caelestia-build.md §12 |
| telegram-desktop 7.4.4 | ✅ 源码构建并运行 | 龙芯上 GCC 不稳定（三次崩溃位置互不相同），改用 clang 21.1.8 stdenv 构建；unstable 缓存另有 7.4.7 可持续更新（见 `docs/15-unstable.md`） |
| DeepSeek Harness 桌面 | ✅ 原生 Nix 包运行（0.34.0，已装进台式机系统） | 上游桌面版运行时是 Electron（龙芯用社区移植版 43.7.7），且 DSH 内核的 `node-addon-*` 原生模块只发 x64/arm64 预编译件。本仓库把宿主与内核全部从源码打成 Nix 包（配方 `nixos/packages/deepseek-harness-desktop/`，龙芯补丁在 `nixos/patches/dsh-electron-loongarch/` 与 `nixos/patches/dsh-node-addon-loongarch/`），布局与官方离线包一致、随包带内核。**旧的 Firefox 套壳启动器已从系统移除**，应用菜单「DeepSeek Harness」是唯一入口。桌面应用只用随包自带的 dsh 内核，不依赖本机用户目录里的 dsh（2026-12-11 起龙芯宿主补丁关闭了本地内核探测），`npm update -g @deepseek-ai/dsh` 不会再让桌面版起不来——原先「先不要升级本机 dsh」的提醒不再适用于桌面版（说明与验证见 `docs/20-dsh-desktop.md` §20.9）。图片花屏已本地修复（2026-12-11：默认改走 X11 后端、GPU 加速保留），见 `docs/20-dsh-desktop.md` §20.8 |

实机截图：[微信登录](docs/images/34-wechat-login-loongarch64.png)、[QQ 登录](docs/images/34-qq-login-loongarch64.png)、[LibreOffice 中文渲染](docs/images/51-libreoffice-headless-zh-render.png)、[LibreOffice Writer](docs/images/52-writer-committed.png)、[telegram 欢迎页](docs/images/34-telegram-welcome-loongarch64.png)、[DSH 原生运行](docs/images/44-dsh-native-gui.png)。兼容层原理、模块签名踩坑、四轮编译对照见 [docs/07 §12](docs/07-caelestia-build.md)，新旧世界 ABI 与调研过程见 [docs/11](docs/11-app-research.md)。

**明确缺口**（龙芯上确实做不了，不回避）：QQ 音乐（无官方龙芯包；微信/QQ 已经由 liblol 兼容层支持，见上）、
godot、localsend、obs-studio、steam；GTK 应用回落到默认 Adwaita 主题（adw-gtk3 依赖 dart-sass 预编译二进制）。
**已不是缺口**：Chromium 浏览器已在龙芯从源码构建成功（见上方成就表与 `docs/18-chromium.md`）；
Electron 应用可用龙芯社区移植版 Electron 43.7.7 逐个移植，DeepSeek Harness 桌面已按这条路线跑通
（`docs/20-dsh-desktop.md`），google-chrome、obsidian、android-studio 等其余 Electron 应用目前未做。
逐项原因见 [docs/07 §4](docs/07-caelestia-build.md)。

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
│   ├── 10-desktop-acceptance.md   # caelestia 桌面交付的验收核对表
│   ├── 11-app-research.md         # 五款国内常用应用的调研与可行性方案
│   ├── 12-laptop.md               # 龙芯笔记本 3A6000：装机、缓存服务、headless 清理
│   ├── 13-binary-cache.md         # 二进制缓存站点：构建、签名、分发、客户端接入
│   ├── 14-autoupdate.md           # 上游版本巡检与自动更新管线（nvchecker + 定时器）
│   ├── 15-unstable.md             # NixOS-Unstable 跟进与夜间构建管线（独立 unstable 源）
│   ├── 16-pnpm.md                 # pnpm 的 LoongArch64 支持（上游已官方支持，含维护方案）
│   ├── 17-gnome.md                # GNOME 51 桌面（当前默认桌面）的构建与部署
│   ├── 18-chromium.md             # Chromium 158 龙芯构建（补丁层次、发布；带凭证版本已放弃，见文中状态）
│   ├── 19-kernel.md               # 内核 7.3.8：clang-23 + full-LTO + PREEMPT_RT 实时版
│   ├── 20-dsh-desktop.md          # 原生 DeepSeek Harness 桌面的移植、打包与发布
│   ├── 20-instant-update.md       # 即时更新管线：自定义产物发布与客户端拉取验证
│   ├── 21-known-issues.md         # 已知问题与复查条件总表（现象/规避/材料/复查条件/负责人）
│   ├── 22-deploy-gate.md          # 切换系统的放行门槛：无「试启动通过」记录不能切换
│   ├── 23-troubleshooting.md      # 排错速查表：现象 → 实际是什么 → 怎么办 → 详细位置
│   ├── 24-chromium-google-desktop.md # 含凭证 chromium 的台式机方案（已作废，仅存历史）
│   ├── 25-writing-guide.md          # 团队写作规范：一个作者、只写一处、统一写法
│   ├── 26-desktop-access.md         # 台式机登录：一人一把钥匙与临时自动登录（已于 2026-12-11 关闭）
│   ├── 27-desktop-updates.md        # 台式机应用指向 unstable 源新版：覆盖层维护方法
│   └── images/                    # 真机截图（2560×1440）
└── nixos/                         # NixOS 配方（flake）
    ├── README.md                  # 配方逐文件说明与可改项
    ├── flake.nix                  # 入口：nixpkgs 来源、整机配置、安装工具
    ├── flake.lock                 # 锁定 nixpkgs 精确提交，保证构建结果可复现
    ├── configuration.nix          # 主配置：拼装硬件配置与各功能模块
    ├── hardware-configuration.nix # 磁盘、引导（systemd-boot）、initrd 内核模块
    ├── modules/
    │   ├── kernel.nix             # 内核与工具链（当前 7.3.8 clang-23 full-LTO 实时版，见 docs/19-kernel.md）
    │   ├── desktop/               # gnome（默认）/ hyprland / audio / fonts / input / apps / heavy-apps
    │   ├── services/v2raya.nix    # v2rayA 2.5.16（官方源码构建）
    │   ├── unstable-build.nix     # unstable 夜间构建管线（见 docs/15-unstable.md）
    │   ├── cache-node.nix         # 笔记本打包机缓存服务（见 docs/13-binary-cache.md）
    │   ├── home.nix               # home-manager：桌面配置、dots 覆写、会话 target
    │   ├── nix.nix                # Nix 设置 + Nix4Loong 与本项目二进制缓存
    │   ├── networking.nix         # DHCP、防火墙、SSH（仅公钥登录）
    │   └── users.nix              # 普通用户、SSH 公钥、首次密码
    ├── packages/                  # 自维护包：chromium、linux-kernel-org、deepseek-harness-desktop、
    │                              #   dsh-core-loong64、v2raya、liblol、caelestia 组件等
    ├── patches/                   # 龙芯补丁集（chromium / dsh / kernel / pnpm / tuigreet / utmp-raw）
    ├── unstable-build/            # 夜间管线脚本与运行手册 RUNBOOK（见 docs/15-unstable.md）
    ├── cache-node/                # 缓存发布脚本（publish.sh / publish-artifact.sh）
    ├── scripts/                   # 专项脚本（kernel / dsh-desktop 等的验证与发布工具）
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
nixos-version && uname -r                      # 首次安装记录（2026-11-28）：27.05.20261127.6aa9dfb / 6.18.65；当前配方内核跟随 kernel.org stable（现为 7.3.8，见 docs/19-kernel.md）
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

**Q：龙芯上能用 Chromium 和 Electron 应用吗？**
Chromium 可以：158.0.8127.107 已在龙芯笔记本上从源码构建成功并发布到 stable/unstable 两套缓存。
曾有一个支持 Google 账户登录的变体，因不能像 Google Chrome 那样正常使用已彻底放弃（含凭证的产物
已从两台机器与公网缓存全部删除，对应 OAuth 项目已由 Human 在 Google 侧删除、凭证已失效，
见 `docs/21-known-issues.md` §21.3）。台式机默认浏览器是 Firefox，系统默认不安装 chromium，
需要时可从缓存拉取（配方与发布记录见 `docs/18-chromium.md`，拉取方法见 `docs/20-instant-update.md`）。
Electron 应用方面，官方不发龙芯版 Electron，本仓库用
龙芯社区移植版 Electron 43.7.7 把 DeepSeek Harness 桌面做成了原生包（`docs/20-dsh-desktop.md`）；
obsidian、android-studio 等其余 Electron 应用可按同一路线移植，目前未做。
逐项原因与替代路线见 `docs/07-caelestia-build.md` §4、`docs/11-app-research.md`，未回避。

**Q：装坏之后怎么重装？**
重新用 liveUSB 启动，按「最短路径」第 4 步重跑一遍即可。本配方不依赖盘外状态，重装后系统与首次安装完全一致。

## 换成你自己的机器要改什么

| 要改的地方 | 文件 | 说明 |
|---|---|---|
| 用户名、SSH 公钥、首次密码 | `nixos/modules/users.nix` | `userName`、`adminKeys`、`initialHashedPassword`（`openssl passwd -6` 生成） |
| 主机名 | `nixos/configuration.nix` | `networking.hostName` |
| 磁盘设备路径、文件系统 | `nixos/hardware-configuration.nix` | 或用 `nixos-generate-config` 自动生成 |
| ESP 大小 | 分区时决定 | 配方默认 `/boot` 在 ESP 上，只保留 10 代系统；实测每代约 49 MB（内核 22.7 + initrd 26.1），按 100 MB/代保守估算保留 10 代约 0.5–1 GB，建议 ESP ≥ 2 GiB |
| 桌面模块（可选） | `nixos/modules/desktop/`、`nixos/modules/home.nix` | 不需要桌面就把 `configuration.nix` 里对 desktop/home 模块的 import 去掉；内核由 `nixos/packages/linux-kernel-org` 跟随 kernel.org stable（现为 7.3.8，见 `docs/19-kernel.md`） |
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
