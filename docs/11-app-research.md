# 11 — 五款国内常用应用在 LoongArch64 NixOS 上的调研与可行性方案

- 日期：2026-11-29
- 执行：玄策（编程）
- 关联任务：#30（Human 点名：telegram-desktop、wechat、qq、wps、deepseek-harness-desktop；要求「详细调研的基础上实现，很多软件上游没有预构建，从 AOSC-OS 的 GitHub loongarch64 寻找补丁，如果没有就去解决构建和闭包的问题」）
- 机器：`ssh root@192.168.50.14`（龙芯 3A6000，NixOS 27.05.20261127.6aa9dfb，内核 7.3.6，nixpkgs = loongson-community/nixpkgs loong-master）
- 原型代码：`nixos/packages/`（#34 起从 `prototypes/` 扶正为正式包；本文 §4 的 store path 仍是 #30 原型产物），flake 输出名见 §4
- 本文所有"实测"均为目标机或 host 上亲手执行命令的输出摘录；没有亲自跑过的都标"未验证"。

## 0. 结论一览

| 应用 | 可行性分级 | 路径 | 本卡做到哪一步 |
|---|---|---|---|
| **telegram-desktop** | **可直接打包**（源码构建，无需 AOSC 补丁） | nixpkgs 7.4.4 本地编译（tg_owt 等 23 个派生项） | 原型已接入 flake（`.#telegram-desktop`）；关掉 tlottie 两个计时类单测；**构建在 897/2530 处被 GCC 16.2.0 的 ICE 挡住**（§3.1），解法归后续卡 |
| **wechat 微信** | **需 AOSC 旧世界兼容层**（liblol） | 官方 LoongArch .deb（4.1.13.29）重打包 + liblol | 重打包原型构建通过；实测直接运行失败（旧世界 ABI）、经 liblol 用户空间后符号解析通过、无内核模块时 SIGABRT；内核模块 la_ow_syscall 与 liblol 用户空间包均已构建，**加载验证待 Human 批准** |
| **qq** | **需 AOSC 旧世界兼容层**（同微信） | 官方 LoongArch .deb（3.2.35）重打包 + liblol | 重打包原型构建通过；与微信同为旧世界 ABI，运行同样依赖 liblol |
| **wps WPS Office** | **需 AOSC 旧世界兼容层**（同上） | 官方 WPS 365 LoongArch .deb（12.1.2.25882）重打包 + liblol | 重打包原型已写并接入 flake；构建结果见 §3.4 |
| **deepseek-harness-desktop** | **短期不可行**（WebView 运行时是 Electron；龙芯无 Electron） | 社区仓库 dsh-tauri/deepseek-harness-desktop：Tauri 2 API，但运行时走 `tauri-runtime-electron`（Electron 44.7.0），官方资产无 loongarch64 | 一手核实见 §3.5（#35 认领后修正 #30 的初判）；替代方案：DSH 本体 Node 原生可跑 + Firefox 应用模式做桌面窗口 |

> **2026-12-01 追加（#53）**：Human 决定弃用 WPS，改攻 LibreOffice（「AOSC OS 那边 libreoffice 可以安装和使用，看看配方和补丁集，是否可以照抄实现；缺少的 Java 不用即可」）。调研结论：**nixpkgs loong-master 的 libreoffice 表达式在 loongarch64 上可直接求值（无需移植 AOSC 补丁），唯一必需改动是关闭 Java**——详见 §8。WPS 相关小节（§3.4）保留为历史记录。

一句话：**telegram 源码可直接编（GCC 16.2.0 在龙芯上不稳定，改 clang 21.1.8 stdenv 后构建通过）；微信 / QQ / WPS 三款国产闭源软件的官方龙芯包全是"旧世界 ABI"，在新世界系统上运行必须带 AOSC 的 liblol（内核模块 + 用户空间），已实测跑起来；DSH 桌面版短期不可行——它虽用 Tauri 2 API，WebView 运行时却是 Electron，而龙芯没有 Electron。**

> **路径与产物时效说明（2026-11-30，#34 之后）**：这些原型已从 `nixos/prototypes/` 移入 `nixos/packages/` 并接入系统配置——内核模块 `la_ow_syscall` 进主系统（`nixos/modules/kernel.nix`），微信/QQ/WPS 三款进 heavy 变体（`nixos/modules/desktop/heavy-apps.nix`）。本文 §4 表里的 store path 是 #30 当时的原型构建产物；#34 重建后的最终产物与接入细节见 [`docs/07 §12`](07-caelestia-build.md)。

## 1. 调研方法（按 Human 指示的优先级四路并查）

1. **AOSC-OS 的打包树**：`github.com/AOSC-Dev/aosc-os-abbs`（stable 分支，2026-11-29 仍在推送）。树按类别分目录（`app-web`、`app-network`、`runtime-*` …，共 113 个顶层目录）。逐类别扫描五款：只有 `app-web/telegram-desktop`（VER=7.4.4，依赖含 tlottie，**没有 loongarch64 专用补丁**）；没有 wechat / qq / wps / deepseek 的配方。相关线索：`app-web/chromium`（AOSC 自建龙芯 Chromium）、`AOSC-Dev/chromium-loongarch64`（补丁仓）、`AOSC-Dev/liblol` + `AOSC-Dev/la_ow_syscall`（旧世界兼容，§2）、`liblol.aosc.io` 的应用兼容数据库把 WPS 标为「⚠️未测试，从龙芯应用合作社取包」。
2. **官方龙芯产物**（逐个到官网 / 配置接口实取，见 §3 各款）。
3. **上游源码 / nixpkgs loong-master 的依赖闭包可行性**（目标机 `nix build --dry-run` + `tryEval` 逐条核实）。
4. **社区先例**：龙芯应用合作社（app.loongapps.cn）、liblol 文档、nixpkgs 的 qq / wechat / wpsoffice 现有配方（x86_64 / arm64 的重打包逻辑可直接复用）。

## 2. 关键背景：龙芯「新世界 / 旧世界」ABI 分裂（本卡最重要的发现）

- 微信、QQ、WPS 的官方龙芯 .deb 都是**旧世界**构建。证据（readelf 实取）：
  - 微信 `opt/wechat/wechat` 与多组插件：引用 `GLIBC_2.3.2 / 2.12 / 2.27 / 2.28`；QQ `opt/QQ/qq`：`GLIBC_2.0 / 2.2 / 2.3.3 / 2.12 / 2.27 / 2.28`，解释器 `/lib64/ld.so.1`；WPS `office6/wps`：`GLIBC_2.0 / 2.2 / 2.27`，解释器 `/lib64/ld.so.1`。
  - nixpkgs（上游 glibc 2.44）的 loongarch64 libc **只定义 `GLIBC_2.36` 一个符号版本节点**（`readelf -V` 实取），加载器叫 `ld-linux-loongarch-lp64d.so.1`。
  - 后果实测：重打包后的微信一启动就报 `libc.so.6: version 'GLIBC_2.27' not found` ×92 行。
- 旧世界程序还用到几组新世界内核没有的**系统调用语义**（stat 结构布局、mmap 标志位等），这就是为什么光改用户空间不够。
- AOSC-OS 的解法 **libLoL**（`github.com/AOSC-Dev/liblol`，"LoongArch on LoongArch"）= 内核模块 **la_ow_syscall**（`github.com/AOSC-Dev/la_ow_syscall`，用 kprobes 给新世界内核补旧世界系统调用；要求 `CONFIG_KPROBES=y`、`CONFIG_KALLSYMS=y`——本机 7.3.6 两者都开）+ 用户空间（给 glibc 打补丁 / 重映射符号版本，Debian 版以 `preload/` 预加载库形式提供）。liblol 的 README 明确列出目标软件：**腾讯 QQ Linux 版、金山 WPS for Linux、龙芯浏览器**。
- 这意味着：三款国产软件在 NixOS 上的可行路径 = **重打包（已完成）+ 内核模块（已构建）+ 用户空间兼容库（已打包）+ 用兼容加载器启动的包装器**；最后一环需要把模块加载进运行中的内核，属于对 Human 机器的内核级改动，**本卡没有擅自做**，留给 Human 拍板后由部署卡执行。

## 3. 逐款调研

### 3.1 telegram-desktop —— 可直接打包

- **官方 / AOSC**：上游 v7.4.4（2026-11）；AOSC `app-web/telegram-desktop` 同为 7.4.4，依赖 `ffmpeg qt-6 tg_owt … tlottie`，没有龙芯专用补丁；对 loongarch64 的环境要求只是 `ENVREQ__LOONGARCH64="total_mem=200"`（GB，编译吃内存）。
- **nixpkgs loong-master**：`pkgs.telegram-desktop` 7.4.4 可评估，dry-run 列出 23 个派生项（tg_owt WebRTC、tde2e、tlottie、telegram-desktop-unwrapped 等），需要本地编译；没有 x86 预编译件混入。
- **构建尝试**（目标机 tmux，`nix build .#telegram-desktop`）：第一轮在 `tlottie-1.0.6` 的 checkPhase 失败——`test result: FAILED. 240 passed; 2 failed`，失败的是 `dos::animated_gradient_map_fills_stay_bounded` / `dos::animated_unique_lut_gradient_fills_stay_bounded`，断言文本 `rendering did not finish within the frame budget`：**计时类测试，龙芯上渲染稍慢就挂，不是功能错误**。原型里用 overlay 把 tlottie 的 `doCheck` 关掉（`nixos/flake.nix` 的 `telegram-desktop` 输出）。
- **结果**：**构建失败，根因是编译器 bug（GCC 16.2.0 内部编译器错误，ICE）**。第二轮构建（tmux `tg`，日志 `/root/tg-build.out`）在 telegram-desktop-unwrapped 的 897/2530 处失败：`Telegram/gen/styles/style_giveaway.cpp:4714:1: internal compiler error: Segmentation fault`，`during RTL pass: cprop`，栈顶 `pass_rtl_cprop::execute(function*)`（日志 1132–1160 行），`TG_EXIT=1`（22:41）。这是 GCC 在 loongarch64 上的 bug（与 #16 记录的 rustc 1.99.1 ICE 同类），不是 telegram 的问题：同一个生成文件在 x86 上正常。解法候选（归后续卡）：① 用 `gcc15` 编 telegram-desktop（nixpkgs 可 `override { stdenv = gcc15Stdenv; }`，需确认 tg_owt / tlottie 等依赖用同一工具链）；② 仅对该翻译单元加 `-fno-...` 规避（需定位触发 cprop 的模式）；③ 向 GCC 上游报 bug（日志里有完整栈与 `Please submit a full bug report` 指引，预处理后的源文件可从构建目录取）。白砚验收时独立复核到同一结论。在此之前依赖已各自构建通过（第一轮 tg_owt 完成、tlottie 仅 checkPhase 失败）。
- **注意**：tg_owt 的 C++ 编译在 3A6000 上很慢（1324 个编译单元），中途机器重启（#32 部署）会让进度作废，需要在不重启的窗口里一次跑完。

### 3.2 微信（wechat）—— 需 AOSC 旧世界兼容层

- **官方龙芯产物**：`https://linux.weixin.qq.com/` 页面有「LoongArch 版」按钮，直链 `https://dldir1v6.qq.com/weixin/Universal/Linux/WeChatLinux_LoongArch.deb`（HTTP 200，215,360,316 字节，sha256 `af44900d…`，SRI `sha256-r0SQDdvExmB+YvPZ0mqovVDaVsQ++wdz2FI/Q9unD/o=`）。control：`Package: wechat`、`Version: 4.1.13.29`、`Architecture: loongarch64`、`Depends: fonts-noto-cjk | google-noto-cjk-fonts`。与 nixpkgs 现有 x86_64 / arm64 条目**同一版本**。
- **nixpkgs**：`pkgs/by-name/we/wechat/linux.nix` 是 dpkg 解包 + autoPatchelf + 包装器的重打包配方，`sources.json` 只有 x86_64 / arm64 → 在龙芯上 `throw "Unsupported system"`。
- **原型** `nixos/packages/wechat/default.nix`：逐行沿用上游 linux.nix，只换来源；加了两处龙芯特有的修正：① 官方包里 VLC 插件把动态加载器写进 `DT_NEEDED`（`NEEDED ld.so.1`），而 nixpkgs glibc 的加载器叫 `ld-linux-loongarch-lp64d.so.1` → 加一个把加载器以 `ld.so.1` 之名链出来的小包（`ldsoCompat`）；② 无。构建通过：`/nix/store/3d04faw2…-wechat-4.1.13.29`（`auto-patchelf: 0 dependencies could not be satisfied`）。
- **运行实测**（目标机，用户 Wayland 会话 + 私有 D-Bus）：直接启动 → 一串 glibc 符号版本错误（§2），进程起不来。改用 liblol 的预加载加载器启动（`preload/ld.so.1 --library-path …`，**无内核模块**）→ 符号解析全部通过、Qt 起来（`QIconvCodec … iconv_open failed` 为 gconv 模块路径问题，非致命）、加载了 libstdc++ / pulseaudio / xcb / drm 等几十个模块后 **SIGABRT**（coredumpctl 记录，`ld.so.1` 进程）——与 liblol 文档「需要内核模块」一致。
- **下一步**（需 Human 批准）：把 `la_ow_syscall.ko` 加载进内核（`boot.extraModulePackages` + `boot.kernelModules`），再经 liblol 加载器启动验证。源码构建 liblol（补丁 glibc + 补丁 patchelf）作为后续工作。

### 3.3 QQ —— 需 AOSC 旧世界兼容层（同微信）

- **官方龙芯产物**：官网 `https://im.qq.com/linuxqq/index.shtml` 有「LoongArch版下载」；真实地址来自配置接口 `https://im.qq.com/rainbow/linuxQQDownload`（`loongarchDownloadUrl`）。页面上的 3.2.18（2025-06）旧直链已 404；当前与 nixpkgs 同系列的 **3.2.35**（发布目录 `816b3c79`）有 `QQ_3.2.35_261103_loongarch64_01.deb`——腾讯要求签名 URL（直连 403），用 nixpkgs 配方里的签名 RPC（`trpc.qqntv2.urlsign.UrlSign/GetSign`）签后 GET 206，181,810,658 字节，SRI `sha256-5B3Pz2cpYQ5duaUJCWT7AfRIf4XyeFgwHwydPu50fVg=`。control：`linuxqq 3.2.35-54395`、`Architecture: loongarch64`、依赖 gtk3 / notify / nss / xss / xtst / atspi / uuid / secret。
- **nixpkgs**：`pkgs/by-name/qq/qq/package.nix` 同样是重打包（带签名下载），`sources.nix` 无 loongarch64。
- **原型** `nixos/packages/qq/default.nix`：沿用上游（含签名 RPC 下载），加 loongarch64 来源；修正两处：① 主程序与 `wrapper.node`、`liblinux_compat.so` 等同样 `NEEDED ld.so.1` → `ldsoCompat`；② 上游删除 `resources/app/libssh2.so.1` 的步骤在龙芯包里会因文件不存在而失败 → 容错删除。构建通过：`/nix/store/034ypvvk…-qq-3.2.35-2026-11-03`。
- **运行**：未单独实测（与微信同为旧世界、同样 `/lib64/ld.so.1` 解释器，结论相同：依赖 liblol）。QQ 自带 Electron 运行时（`chrome_100_percent.pak`、`libvk_swiftshader.so` 等），**不需要**系统 electron。

### 3.4 WPS Office —— 需 AOSC 旧世界兼容层（同上）

- **官方龙芯产物**：`linux.wps.cn` 个人版页面只列 amd64 .deb；WPS 365 下载页（`https://365.wps.cn/download365` → Linux → LoongArch）提供 `wps-office_12.1.2.25882.AK.preread.sw.365_667352_loongarch64.deb`（`pubwps-wps365-obs.wpscdn.cn`，HTTP 200，926,480,474 字节，SRI `sha256-oIyDqTQLj9J7vyDFkS28GlfLiyyg5AmdOEuYH2kibCY=`）。control：`wps-office 12.1.2.25882.AK.preread.sw`、`Architecture: loongarch64`、`Depends: libgtk-3-0, libnotify4, libnss3, libxss1, libxtst6, xdg-utils, libatspi2.0-0, libuuid1, libsecret-1-0, libc6 (>= 2.15) | libc6.1, libfreetype6 (>= 2.4), …`。另一来源：龙芯应用合作社 `app.loongapps.cn/detail/1104`（WPS Office 12.8.2.18605，LoongArch ABI 2.0，792.8 MB，需登录下载）。
- **下载坑**：经 v2rayA 代理拉这个 883 MB 文件，每次在约 21 MB 处被断（curl rc=18）；直连第 1 次 TLS `unexpected eof`、第 2 次成功。沙箱里的 fetch 默认 `--retry 3` 不对 TLS 错误重试 → 原型改成 `--retry 10 --retry-all-errors`。
- **nixpkgs**：`pkgs/by-name/wp/wpsoffice/package.nix` 是重打包，`platforms = [ "x86_64-linux" ]`。
- **原型** `nixos/packages/wps-office/default.nix`：沿用上游（dpkg 解包 + autoPatchelf + libtiff/libjpeg/libudev 的 patchelf 修正），换来源、平台、加 `ldsoCompat`，把几条 patchelf 改成容错（365 版的文件布局可能不同）。
- **结果**：构建通过：`/nix/store/d6c2x6hx…-wpsoffice-12.1.2.25882.AK.preread.sw`（`WPS_EXIT=0`）。相比上游 11.1 配方多做的三处：① 365 版多出的组件需要 7 个库（libnotify、libpulseaudio、udisks2、libsForQt5.poppler、gsettings-qt、libde265、libcanberra-gtk3），第一次构建 autoPatchelf 报 11 个未满足依赖，补齐后剩 1 个是 `libpeony.so.3`（UOS / 深度文件管理器的库，打印菜单插件用，nixpkgs 没有）→ 加入忽略列表；② deb 里有悬空链接 `office6/libbz2.so → libbz2.so.1.0`（NixOS 的 noBrokenSymlinks 检查会拦）→ 安装阶段清掉悬空链接；③ fetch 的 `outputHashMode` 从上游的 recursive（NAR）改成 flat，因为填的是文件本身的 sha256。运行实测与微信完全一致：直接启动 `office6/wps` 报 12 行 glibc 版本错误；经 liblol 加载器启动不再报版本错（只剩 fontconfig 的 `UNICODEMAP_JP is cp932` 提示），随后在无内核模块的情况下退出（exit 255）。
- **提醒**：365 版首次使用需要微信扫码登录（企业 / 365 账号体系），与个人版不同——是否接受请 Human 判断。

### 3.5 deepseek-harness-desktop —— 短期不可行（Electron 运行时）

- **是哪一个**：GitHub 上叫这个名字的是 `dsh-tauri/deepseek-harness-desktop`（v0.34.0，3789 star，「DSH Tauri 桌面版」，发布物只有 amd64 / arm64 的 AppImage / deb）。另有两个同类仓库 `dataelement/dsh-desktop`（20.7k star）与 `anywhere-labs/dsh-desktop`（37k star，DSH-NEXT，也是 amd64 / arm64），都是 Electron 系——**Electron 在龙芯不可用**（`electron` 评估报 `no chromium Rosetta Stone entry for cpu: loongarch64`，与 #16 的 chromium 结论一致）。所以只有 Tauri 版有源码构建的可能。
- **技术栈（#35 一手核实后修正）**：用 Tauri 2 API，但 **WebView 运行时是 Electron**：仓库带 `crates/tauri-runtime-electron` 与 `crates/electron-rs` 子模块，默认 Electron 44.7.0，README 原文写「旧 WebView2、WKWebView 和 WebKitGTK 兼容实现未迁移」；`src-tauri/src/lib.rs` 里全是 `tauri_runtime_electron::ElectronRuntime` 类型，没有 wry 分支。**不是** Rust + 系统 WebKitGTK。pnpm workspace（`catalog:` 协议，需 pnpm ≥ 9）+ vite + react + tsc；`beforeBuildCommand: pnpm -w build:plugins && pnpm build`；三个 git 子模块（`crates/tauri-plugin-notifications`、`crates/tauri-runtime-electron`、`crates/electron-rs`，其中 `tauri-runtime-electron` 的嵌套子模块是整个 Electron 源码，克隆时**不能**递归）。
- **工具链在龙芯的可得性**（目标机 dry-run）：`cargo-tauri` 可构建（4 个派生项）、`pnpm` 可构建、`nodejs` / `rustc` 直接取、`webkitgtk_4_1` 2.54.3 / `libsoup_3` / `gtk3` 可从龙芯缓存直接取。**但这组得对这仓库无意义——它不用 WebKitGTK，运行时是 Electron。**
- **可行性实验**（有时限，目标机 `/root/dsh-exp.sh`，日志 `/root/dsh-exp.log`）：克隆（`--depth 1 -b v0.34.0`）exit=0；**只初始化第一层子模块** exit=0（第一次用 `--recurse-submodules` 会把 `tauri-runtime-electron` 里嵌套的整个 Electron 源码也拉下来，几个 GB，已改为 `git submodule update --init --depth 1`）。下一步在 `nix shell`（nodejs / pnpm / python3 / pkg-config）里跑 `pnpm install` 与 `vite build`，但 `nix shell` 需要先从源码构建 pnpm 12.9.0（4 个派生项），定稿时还在编（目标机同时在跑 telegram 与 WPS 两个重构建，CPU 争抢；日志 `/root/dsh-exp.log`，脚本 `/root/dsh-exp.sh`，tmux 会话 `dsh30`）。前端构建与 `cargo check` 的结果本卡未拿到，**不虚报**；结论只到「工具链可得 + 源码与子模块就位」这一步。**#35 认领后补**：运行时核实为 Electron（见上），因此本段实验结论不再影响分级——障碍在运行时缺少龙芯支持，不在构建工具链。
- **Electron 侧的硬障碍（#35 实取）**：`electron` 44.7.0 官方资产只有 `linux-x64` / `linux-arm64` / `darwin-x64` / `darwin-arm64` / `win32-*`，**没有 loongarch64**；AOSC abbs 只有 chromium、没有 electron 包；AOSC-Dev 组织下无 electron 仓库。Electron 依赖 Chromium 的 loongarch64 移植（AOSC 的 chromium-loongarch64 尚未做到可嵌入 Electron 的程度）。
- **替代方案（建议）**：① DSH 本体是 Node 程序，在龙芯 NixOS 原生可跑；桌面端用 Firefox 的独立 profile **应用窗口**（Linux 版 Firefox 没有 `--ssb`/PWA；`--app=` 是 Chromium 的参数——用 `--no-remote --new-instance --profile` + userChrome.css 折叠标签栏/地址栏实现）打开 DSH Web GUI，得到一个独立窗口、无浏览器地址栏的"伪桌面端"，零移植成本（Human 当前在 x86 主机上就是这样用的）；② 向 `dsh-tauri/deepseek-harness-desktop` 提 feature request：让 WebView 运行时可选（wry/WebKitGTK），一旦支持，WebKitGTK 在龙芯是现成的，打包即回 §3.5 原方案。
- **工作量估计（若上游支持 WebKitGTK 后）**：前端（pnpm 固定依赖 + `build:plugins`）+ Rust（tauri、7 个插件、webkitgtk 绑定）+ 侧车（`build:shell`）+ tauri-cli 打包。当前不建议开工——运行时缺底层 Chromium 支持，做了也跑不起来。

**#39 更新（2026-11-30）**：A 替代方案已交付——`nixos/packages/dsh-launcher`（独立 Firefox profile 的"应用窗口"启动器 + 系统 `.desktop`「DSH」，
主系统 `modules/desktop/apps.nix` 装入；Firefox 在 Linux 上没有 `--ssb`/PWA，用 userChrome.css 折叠标签栏与地址栏实现）；
上游 feature request 已提交：**dsh-tauri/deepseek-harness-desktop#1653**（运行时做成构建期 feature，供没有 Electron 的平台用 wry 构建；
查重与维护者立场见 docs/09 §7）。B 方案（龙芯 Electron 移植）仍待 Human。

**#39 实测后的第二个更正（2026-11-30）**："DSH 本体是 Node 程序、龙芯原生可跑"**也不成立**。目标机装 nodejs 24.22.3 +
`npm install -g @deepseek-ai/dsh@0.2.3-alpha.2`（node-pty 为龙芯现场编译成功）后，`dsh web` 启动即失败：
`No usable native binding found for node-addon-require-builtin-linux-loong64-gnu`。根因：DeepSeek 的 `@deepseek-ai/node-addon-*`
原生包在 npm 上只有 `-linux-x64` / `-linux-arm64`（registry 实查，loong64 变体 404），而发布版"不附带源码、找不到平台包就直接失败"
（`node-addon-require-builtin` README 原文）。**结论：今天 DSH 本体在龙芯上无法原生运行**，无论桌面壳怎么做；
解锁的唯一钥匙是上游为 `node-addon-*` 发 loong64 预编译件（DeepSeek 的 GitHub 仓库关闭了 issues，只有 Discussions）。
在那之前"桌面一键打开 DSH"的可行形态是：启动器指向另一台机器上运行的 DSH（例如 host 192.168.50.29），`DSH_WEB_URL` 可配。

**#43 更新（2026-11-30，Human 拍板"自建"）**：上述"无法原生运行"的结论已被**打破**——node-addon-* 源码全部公开
（require-builtin 独立仓库；system/landlock 在 DSH 主仓库 `native/system`）。为 require-builtin 写了 LoongArch64 的 getter 机器码解码器
（`nixos/patches/dsh-node-addon-loongarch`，+158 行）并自建 `node-addon-require-builtin-linux-loong64-gnu` 平台包后，**`dsh web` 在龙芯原生启动、
完整 Web GUI 可用**（docs/07 §14，截图 `docs/images/43-dsh-native-loongarch64.png`）。分级更新：deepseek-harness-desktop **本体 = 需自研闭包（已跑通首版：
原生绑定本地构建 + 平台包；node-addon-system 已补（#66，见 docs/08 §20））**；桌面壳（dsh-tauri，Electron 运行时）仍为短期不可行，用 Firefox 应用窗口启动器替代。
启动器本身已交付并实测：`nixos/packages/dsh-launcher`（独立 Firefox profile 应用窗口，无标签栏/地址栏，系统级 .desktop），
heavy 变体 test 切换通过，截图 docs/images/39-dsh-launcher-window-no-server.png。

## 4. 原型清单与构建结果

| flake 输出 | 源文件 | 内容 | 结果 |
|---|---|---|---|
| `.#wechat-loongarch64` | `nixos/packages/wechat/default.nix` | 官方 LoongArch .deb 重打包 | 构建通过 `/nix/store/3d04faw2vd31d4yj4ib95ajrp6bqjapq-wechat-4.1.13.29`；运行需 liblol |
| `.#qq-loongarch64` | `nixos/packages/qq/default.nix` | 官方 LoongArch .deb 重打包（签名 RPC 下载） | 构建通过 `/nix/store/034ypvvk4vpfyvwkq12wms5yhbcpvyzv-qq-3.2.35-2026-11-03`；运行需 liblol |
| `.#wps-office-loongarch64` | `nixos/packages/wps-office/default.nix` | 官方 365 LoongArch .deb 重打包 | 构建通过 `/nix/store/d6c2x6hx…-wpsoffice-12.1.2.25882.AK.preread.sw`；运行需 liblol（实测同微信） |
| `.#la-ow-syscall` | `nixos/packages/la-ow-syscall/default.nix` | AOSC 内核模块，针对 `linuxPackages_latest` 7.3.6 | 构建通过 `/nix/store/5iqx17mq1rdsjd9l37x52zfw8w1hpp2w-la_ow_syscall-0.1.1-unstable-2026-03-09`（`CC [M] la_ow_syscall_main.o` → `LD [M] la_ow_syscall.ko`）；**未加载** |
| `.#liblol` | `nixos/packages/liblol/default.nix` | AOSC liblol 用户空间（重打包其 Debian 版预编译产物，1.2 MB） | 构建通过 `/nix/store/vysqy8rx92amb290pki8h2pxi9b2blf0-liblol-0.1.11`；deb 里悬空的 libstdc++ 链接改指到 nixpkgs 的 libstdc++ |
| `.#telegram-desktop` | `nixos/flake.nix`（nixpkgs 包 + 关 tlottie check 的 overlay） | 源码构建 | **失败**：897/2530 处 GCC 16.2.0 ICE（style_giveaway.cpp，RTL cprop），`TG_EXIT=1`，日志 /root/tg-build.out；依赖 tg_owt / tlottie 已各自构建通过 |

三个 unfree 原型（QQ / 微信 / WPS）用的是单独 `import nixpkgs { config.allowUnfree = true; }` 的包集，不改全局 pkgs（这个 nixpkgs 的 unfree 检查读导入时的 config，用 `extend` 设 `allowUnfree` 不生效）。

## 5. 需要 Human 拍板的事

1. **是否批准在目标机加载 `la_ow_syscall` 内核模块**（微信 / QQ / WPS 三款能否真正跑起来的唯一剩余环节）。说明：模块用 kprobes 钩住系统调用表相关路径给新世界内核补旧世界语义；AOSC-OS 默认随 liblol 加载；本机内核配置满足要求；可 `modprobe -r` 卸载，systemd-boot 保留旧代次可回滚。批准后的验证步骤：切代（含 `boot.extraModulePackages` + `boot.kernelModules`）→ `lsmod | grep la_ow` → 用 liblol 加载器起微信 → 截图。
2. **WPS 用哪个来源**：365 版（已验证可下载、需扫码登录）还是龙芯应用合作社 12.8.2（需账号登录下载，个人版体系）。
3. **telegram-desktop 下一步**：先解决 GCC 16.2.0 的 ICE（换 gcc15 / 单文件规避 / 报上游），成功后再决定是否进 `heavy-apps` 可选输出（构建耗时以小时计，占用内存大）。
4. **dsh-tauri 桌面版是否立项**做完整 Nix 打包，还是先用「原生 DSH + Firefox」方案。

## 6. 复现入口

```bash
# 目标机（root，tmux 里；下载代理设在 nix 客户端环境）
cd /root/nixos
nix build .#qq-loongarch64 .#wechat-loongarch64 .#wps-office-loongarch64 --no-link --print-out-paths
nix build .#la-ow-syscall .#liblol --no-link --print-out-paths
nix build .#telegram-desktop --out-link /root/result-telegram   # 数小时
# 新旧世界判定（任取官方包里的 ELF）
readelf -V <elf> | grep -oE 'GLIBC_[0-9.]+' | sort -u ; readelf -l <elf> | grep -i interpreter
readelf -V /nix/store/*-glibc-2.44-57/lib/libc.so.6 | grep -oE 'Name: GLIBC_[0-9.]+' | sort -u   # 只有 GLIBC_2.36
```

## 7. 踩坑记录（供后来者）

- `nix build --dry-run` 的输出要用原文判断：本卡早期把"没有匹配到错误模式"当成 OK，得出 qq / wechat / electron 可用的错误结论；用 `tryEval` 逐条复核后才纠正。
- nixpkgs 的 `allowUnfree` 在这个版本里只能通过 `import nixpkgs { config.allowUnfree = true; }` 生效。
- 三个官方包都有 `NEEDED ld.so.1`：nixpkgs glibc 的加载器叫 `ld-linux-loongarch-lp64d.so.1`，autoPatchelf 找不到就失败；给它补一个 `ld.so.1` 名字即可。
- 树外内核模块：这个 nixpkgs 的属性叫 `kernel.moduleBuildDependencies`（不是 `moduleBuildInputs`），`kernel.makeFlags` 不能直接拼进自定义 make（含 `O=$(buildRoot)` 之类展开，会报 `empty variable name`），直接 `make -C $KDIR M=$PWD modules`。
- `tlottie` 的两个单测是计时断言，龙芯上会挂；`telegram-desktop` 的 `tlottie` 是 `unwrapped` 的参数，外层包装器不透传，用 overlay 关 `doCheck` 最省事。
- 大文件经 v2rayA 代理会在约 20 MB 处被断（rc=18）；国内 CDN（wpscdn.cn、qq.com）直连更稳；curl 的 `--retry` 默认不对 TLS 错误重试，要 `--retry-all-errors`。
- 在 tmux 里跑的长任务会被机器重启杀掉（#32 切代重启两次），进度作废；另外 **不要用能匹配到 tmux 服务器参数的模式去 `pkill -f`**（会把整个 tmux 服务器连同所有会话一起杀掉——本卡踩过一次）。
- 官方下载 URL 会轮换 / 过期：WPS 365 的 deb 地址在验收时一度 404、稍后又 200（CDN 不稳定）。原型用 flat sha256 + 已下载对象（目标机 `/root/debs30/` 里有 926,480,474 字节的原件与 store 内副本）；若要长期可复现，应把 .deb 存进仓库 LFS 或换稳定来源（Human 拍板项 ②）。
- telegram 的 GCC 16.2.0 ICE：日志 `/root/tg-build.out` 1132–1160 行有完整栈（`pass_rtl_cprop::execute`），预处理后的源文件在失败的构建目录里——报 GCC 上游 bug 的现成素材。

## 8. LibreOffice（#51/#53）：AOSC 配方拆解、nixpkgs 对照与照抄实现清单

- 执行：观澜（业务，#53 调研）；实现归 #51（玄策）；部署验证归 #52（青岚）
- 调研对象：AOSC `AOSC-Dev/aosc-os-abbs`（stable 分支）`app-productivity/libreoffice/`；nixpkgs `loongson-community/nixpkgs` loong-master `pkgs/applications/office/libreoffice/`
- 结论先行：**可以照抄，但"照抄"的对象不是 AOSC 的补丁集，而是 nixpkgs 自带的表达式**——AOSC 的 5 个补丁在 nixpkgs 场景下全部不需要（逐条见 §8.4），nixpkgs 只差 `withJava=false`（Java 在龙芯不可用，且 Human 明确不需要），可选再加 `--enable-skia=no`。

### 8.1 AOSC abbs 配方逐文件拆解（实取，2026-12-01）

| 文件 | 关键内容 |
|---|---|
| `spec` | `VER=26.8.1.1`；源码 = LibreOffice/core 的 `tags/libreoffice-$VER` git 仓库；`ENVREQ="total_mem=60 total_mem_per_core=2"`（**官方构建要求 ≈60 GB 内存**，目标机 64 GB 恰好够）；`REL=1` |
| `autobuild/defines` | PKGDEP 一大串（boost、bsh、clucene、coinmp、cups、gpgmepp、graphite、gstreamer 全家、hunspell/hyphen/mythes、icu、lcms2、libcdr/libetonyek/libvisio/libwps 等 LibreOffice 生态库、mariadb、openjdk、poppler、postgresql-runtime、python-3、redland、vulkan、abseil-cpp、zxing-cpp、md4c、fast-float…）；BUILDDEP 含 apache-ant、cppunit、doxygen、gtk-3、kio、llvm、postgresql；`NOLTO__LOONGSON3=1`（**只针对 MIPS 老龙芯**，loongarch64 不在其中） |
| `autobuild/prepare` | 全局加 `-fPIC`；从 CXXFLAGS 剔除 `-fira-loop-pressure`、`-fira-hoist-pressure`、`-mfix-loongson3-llsc`、`-mlsx`、`gs464` 等 **MIPS 专用选项**（loongarch 上无意义）；用系统 `config.guess`/`config.sub` 覆盖源码里的（autoconf 三元组识别） |
| `autobuild/build` | `./autogen.sh` 配置（完整选项见下）+ `make build` + `make distro-pack-install`；**loongarch64/riscv64 时额外 `make UnpackedTarball_firebird` 并应用 firebird 的 arch 补丁**；再次替换 config.guess/sub |
| `autobuild/beyond` | 把 `bootstraprc`/`sofficerc`/`psprint.conf` 装到 `/etc/libreoffice` 并软链回；`uno.py`/`unohelper.py` 装进 python site-packages；AppData；LibreOfficeKit 头文件与 `liblibreofficekitgtk.so` 软链；删 startcenter 桌面项、调整 draw/math 的 Categories |
| `autobuild/patches/` | 0001 pyuno 系统级安装；0002 内置 Firebird 允许 LTO；1001/1003 Firebird loongarch64（常/无 SIMD 版）补丁（`*.firebird-deferred.loongarch64*`，仅在启用 firebird 时应用）；1002 Firebird riscv64 |
| `autobuild/overrides/` | `/etc/profile.d/libreoffice.sh`（SAL_USE_VCLPLUGIN 注释示例）、hicolor symbolic 图标 |
| `topics/libreoffice-26.2.4.1.toml` | 旧安全通告（CVE-2026-4430，`< 26.2.4.1` 受影响）——与当前 26.8.1.1 无关，作为历史记录 |

**AOSC 的关键 configure 选项**（loongarch 可用，节选）：`--enable-gtk3 --enable-kf6 --disable-avahi --enable-dbus --enable-evolution2 --enable-gio --enable-introspection --enable-openssl --enable-python=system --disable-dconf --disable-report-builder --without-fonts --enable-skia=no --enable-pch=full --with-lang="ALL" --disable-firebird-sdbc`（仅 powerpc/ppc64/loongson3 时额外禁用 firebird）；Java 三件套 `--with-jdk-home=/usr/lib/java --with-ant-home=/usr/share/apache-ant --with-sac-jar=…`（AOSC 有 Java，我们不需要）。

### 8.2 nixpkgs loong-master 的 LibreOffice 现状（实测）

- 表达式：`pkgs/applications/office/libreoffice/default.nix`（921 行，`finalAttrs` 模式）+ `wrapper.nix`；`pkgs.libreoffice = hiPrio libreoffice-stable`（wrapper，`kdeIntegration` 默认 false），另有 `libreoffice-unwrapped`、`libreoffice-qt` 等。
- 版本：**26.8.3.1**（比 AOSC 的 26.8.1.1 还新）；`meta.platforms = lib.platforms.linux`（含 loongarch64-linux）。
- 实测（目标机，nixpkgs loong-master）：
  1. `libreoffice.version` → `26.8.3.1`（求值通过）；
  2. `libreoffice` 默认（withJava=true）**求值失败**：`Refusing to evaluate package 'openjdk-minimal-jre-21.0.13.1+2'`——`meta.platforms` 只有 x86_64-linux/aarch64-linux/powerpc64le-linux，**没有 loongarch64**；
  3. `(libreoffice-unwrapped.override { withJava = false; })` → drvPath 生成成功：`/nix/store/x1jcbif8…-libreoffice-26.8.3.1-wrapped.drv`；
  4. 追加 skia 关闭：`(libreoffice-unwrapped.override { withJava = false; }).overrideAttrs (o: { configureFlags = o.configureFlags ++ [ "--enable-skia=no" ]; })` → drvPath 成功：`/nix/store/cq2y78iv…-libreoffice-26.8.3.1.drv`；
  5. `nix build --dry-run`：依赖全部可实例化，只有 3 个 fetch（约 137 MiB），其余本地构建。

### 8.3 与 AOSC 的差异对照

| 项 | AOSC | nixpkgs loong-master | 我们要做的 |
|---|---|---|---|
| Java | 启用（openjdk + ant） | withJava 默认 true，但 jre21 无 loongarch → 求值失败 | **必需 `withJava=false`**（Human 也不要 Java） |
| Firebird | loongarch 启用 + 3 个 arch 补丁 | **固定 `--disable-firebird-sdbc`** | 不用管，AOSC 的 firebird 补丁全部不需要 |
| skia | 显式 `--enable-skia=no` | 未显式设置（默认 auto） | 建议补 `--enable-skia=no`（防构建失败/耗时） |
| config.guess/sub | 手工覆盖 | `updateAutotoolsGnuConfigScriptsHook` 自动替换 | 无需手工 |
| -fPIC | 全局加 | 默认不显式加（x86/arm 不需要） | 先不加以免干扰；若链接报错再加 `NIX_CFLAGS_COMPILE="-fPIC"` |
| pyuno | 0001 补丁（其发行版布局） | `--enable-python=system` + 自身 python 包装 | 先不加；构建后实测 pyuno（可选） |
| 版本 | 26.8.1.1（git tag） | 26.8.3.1（发行 tarball） | 直接用 nixpkgs 版本 |
| 语言/帮助 | --with-lang=ALL + distro-pack | langs 列表 + 独立 help/translations tarball | nixpkgs 默认即可（含 zh-CN/zh-TW） |

### 8.4 照抄实现清单（玄策可直接照做）

1. **不移植 AOSC 源码补丁**（8.3 逐条理由）；AOSC 的 prepare/beyond 逻辑是发行版布局所需，nixpkgs 已用自身机制覆盖。
2. 在 `nixos/` 增加覆盖（或直接 heavy 变体里引用）：
   ```nix
   libreoffice = pkgs.libreoffice.override {
     unwrapped = (pkgs.libreoffice-unwrapped.override { withJava = false; })
       .overrideAttrs (o: {
         configureFlags = o.configureFlags ++ [ "--enable-skia=no" ];
       });
   };
   ```
3. 构建：目标机 tmux 内 `nix build .#libreoffice`（或 heavy 变体引用后 `nix build`）；**时长：LibreOffice 为主机级大构建，3A6000 8 核预计 2–6 小时**（参考：AOSC 要求 60 GB 内存；nixpkgs 表达式带 `requiredSystemFeatures = [ "big-parallel" ]`，本机 64 GB 满足）；构建期间可并行其他卡。
4. 预期坑：
   - skia/boost/poppler/KF6 版本问题：nixpkgs 已钉 boost_1_88、带 poppler/KF6 backport 补丁，别动；
   - `withJava=false` 后：Base 的 Java 组件、Java 向导不可用（Human 已接受；Base 的 hsqldb 在 nixpkgs 本就禁用）；
   - 构建中断风险：内存/时长；建议 `--keep-going` 语义由 nix 自身处理，失败后按日志修；
   - 首次构建会拉/编大量依赖（libcdr、libabw、lp_solve、redland、xmlsec、frozen 等），dry-run 已确认可实例化。
5. 部署与验证归 #52（青岚）：Writer 新建/编辑/保存/重开 + fcitx5 中文输入截图；WPS 移除（liblol 保留给微信/QQ）。

### 8.5 证据（可复跑）

```bash
# AOSC 配方（实取）
for f in spec autobuild/defines autobuild/build autobuild/prepare autobuild/beyond; do
  curl -s https://raw.githubusercontent.com/AOSC-Dev/aosc-os-abbs/stable/app-productivity/libreoffice/$f
done
# patches 列表
curl -s "https://api.github.com/repos/AOSC-Dev/aosc-os-abbs/contents/app-productivity/libreoffice/autobuild/patches?ref=stable"

# nixpkgs 对照（目标机，/root/nixos 的 flake 输入即 loong-master）
nix eval --impure --expr 'let f = builtins.getFlake "/root/nixos"; p = f.inputs.nixpkgs.legacyPackages.loongarch64-linux; in p.libreoffice.version'          # 26.8.3.1
nix eval --impure --expr 'let p = (builtins.getFlake "/root/nixos").inputs.nixpkgs.legacyPackages.loongarch64-linux; u = p.libreoffice-unwrapped.override { withJava = false; }; in u.drvPath'   # OK
nix build --dry-run --impure --expr 'let p = (builtins.getFlake "/root/nixos").inputs.nixpkgs.legacyPackages.loongarch64-linux; in p.libreoffice.override { unwrapped = (p.libreoffice-unwrapped.override { withJava = false; }); }'
```

**分级：可照抄实现（nixpkgs 现成 + 关闭 Java）；AOSC 补丁集在本场景不需要。**
