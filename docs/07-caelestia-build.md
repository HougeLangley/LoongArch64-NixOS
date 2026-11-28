# 07 — Caelestia 桌面与 v2rayA 配方、构建记录

- 日期：2026-11-28
- 执行：玄策（编程）
- 关联任务：#16 扩展 NixOS 配方构建 caelestia 桌面与 v2rayA（总卡 #14 的配方部分）
- 机器：`ssh root@192.168.50.14`（龙芯 3A6000，已装好 NixOS 27.05，见 `02-build.md` / `03-install.md`）
- 配方依据：`06-caelestia-probe.md`（青岚的探测结论）+ Human 的 x86_64 NixOS 文档包（Yoga-14-ILL10-20261128.zip）
- 长命令全部在目标机的 tmux 会话里执行（Human 要求）

本文所有输出均为目标机实测摘录。复现入口见 §9。

## 0. 结果一览

| 项目 | 结果 |
|---|---|
| NixOS / nixpkgs | `27.05.20261127.6aa9dfb (Axolotl)`，nixpkgs `loongson-community/nixpkgs` loong-master 锁定 `6aa9dfb5ba1a3e8fb95f0efe20a7db5674c07792`（与基础系统同一提交）；home-manager 锁定 `5f5abf5eb8de62d954232f3797b5bf4505656b91` |
| **新系统闭包 store path** | **#21 后（v2raya 2.5.16，部署用这个）：`/nix/store/i1smfjlwx0mpnabamalf0x3wyywgndss-nixos-system-loongarch64-27.05.20261127.6aa9dfb`**；#16 原版（v2raya 2.2.7.5）：`/nix/store/ws4jfvci6fsj7181hp7x8k8rwxccsa82-nixos-system-loongarch64-27.05.20261127.6aa9dfb` |
| 构建命令 | tmux 里：`nix build . --out-link /root/result-desktop --print-build-logs --max-jobs 3 --cores 3 --keep-going --option substituters "https://cache.nix4loong.cn https://mirrors.nju.edu.cn/nix4loong/store"`（客户端环境先 export 代理） |
| 构建结果 | #16：`BUILD_EXIT=0`，BUILD_END 2026-11-28T14:39:00Z；#21 增量重建：`BUILD_EXIT=0`，BUILD_END 2026-11-28T15:25:32Z；两次 `nix flake check` 都 `all checks passed!` |
| 闭包规模 | #21 后 1794 个 store path，NAR 合计 19,919,456,848 字节（约 19.9 GB，含 linux-firmware、Docker、gcc/clang/go/rustc 工具链）；与 #16 闭包（1795 / 19,922,531,560 字节）逐名对比只有 v2raya 相关 4 项不同 |
| 内核 / initrd | `linux-7.3.6/vmlinuz.efi` 23.7 MB + initrd 26.2 MB ≈ 50 MB/代（ESP 2 GiB 足够） |
| 桌面组件版本 | hyprland 0.57.2、quickshell 0.3.2、caelestia-shell 1.0.0（vendor rev 77a7e1e7）、caelestia-cli（rev ea4cc5e2）、m3shapes 1.0.0（rev 32ad9ce）、qtengine 0.2.4、xdg-desktop-portal-hyprland 1.5.0、greetd 0.10.3 + cage 0.3.1 + foot 1.28.0 + tuigreet 0.11.2（打补丁）、fcitx5 5.1.23、firefox 161.0、Qt 6.12.0 |
| v2rayA | **v2raya 2.5.16（官方最新 release，2026-11-18）+ 自带 v2raya_core 2.5.16（based on xray-core 26.10.31）+ v2raya-assets（geoip.dat / geosite.dat）**，由本仓库 `packages/v2raya` 从官方源码构建、`upstreamV2raya` overlay 接入 `services.v2raya` 模块（#21，§6）。#16 原版用 nixpkgs 2.2.7.5 + 外部 v2ray-core 5.49.0，已被替换 |
| 工具链 | gcc 16.2.0 / clang+llvm 21.1.8 / go 1.27.4 / rustc 1.99.1（全部进 `environment.systemPackages`） |
| 已启用的服务（闭包内核实） | graphical.target: greetd；multi-user.target: sshd、dhcpcd、v2raya、docker、avahi-daemon、home-manager-user |
| 用户层（home-manager） | `caelestia`、`caelestia-shell`、`firefox`（noGtkIm 包装）、`xrdb` 进 `~/.nix-profile/bin`；`~/.config/caelestia/{hypr-user.lua,hypr-vars.lua}` 托管链接；activation 含 `installCaelestiaDots`（dots 源 `caelestia-dots/caelestia@66125ba4` 在闭包里） |
| greetd 配置（避坑 #47 核实） | `greetd.toml` 的 `command` 是单行：`cage -s -- foot -F -f 'monospace:size=14' -- tuigreet --time --asterisks --cmd start-hyprland`；`start-hyprland` 由 `programs.hyprland.withUWSM = true` 提供 |
| 密码 | `users-groups.json` 含 user 条目；哈希即 `modules/users.nix` 的值（`nix eval` 核对）；明文未出现在任何文件 |
| SSH | `PasswordAuthentication no`、`PermitRootLogin prohibit-password`（闭包内 sshd_config 核实） |
| 评估验证 | 默认闭包不含 thunderbird/krita/telegram（0 条路径）；`loongarch64-heavy` 变体含 8 条；#21 后闭包不含 v2raya-2.2.7.5 / v2ray-core-5.49.0 |

## 1. 配方结构

在基础系统（`02-build.md` 的 8 个文件）之上，`nixos/` 扩展为：

```
nixos/
├── flake.nix                      + home-manager 输入；vendor 三包的 callPackage 与 shell↔cli 解环；三个 overlay：loongarchFixes（cpptrace 关单测）/ chinaNetworkFixes（prefetch-yarn-deps 走代理）/ upstreamV2raya（#21）
│                                  outputs: default(系统闭包) / loongarch64-heavy / heavy-apps / caelestia-shell / caelestia-cli / m3shapes / 安装工具 / checks
├── flake.lock                     + home-manager 节点（nixpkgs 节点不变：rev 6aa9dfb5…）
├── configuration.nix              + kernel / desktop/* / services/v2raya / home-manager 模块（不含 heavy-apps）
├── hardware-configuration.nix     + hardware.graphics.enable + enableRedistributableFirmware（AMD RX 460 需要）
├── modules/kernel.nix             linuxPackages_latest（7.3.6）+ gcc/gdb/cmake/ninja/pkg-config/clang/llvm/go/rustc/cargo
├── modules/desktop/hyprland.nix   programs.hyprland、greetd→cage→foot→tuigreet（含龙芯补丁包装）、xdg-desktop-portal、
│                                  polkit、gnome-keyring、libinput、udisks2/gvfs/tumbler、thunar、dconf、qt.enable、
│                                  QT_QPA_PLATFORMTHEME=qtengine、upower、avahi、samba-wsdd、gpu-screen-recorder、docker（nix-ld 龙芯不可构建，未启用）
├── modules/desktop/audio.nix      PipeWire + rtkit + wireplumber（不开全局 jack）
├── modules/desktop/fonts.nix      noto（含 CJK/emoji）、Nerd Font、material-symbols、rubik、文泉驿；fontconfig 默认
├── modules/desktop/input.nix      fcitx5 + 中文插件 + catppuccin 主题；GTK/QT/SDL/XMODIFIERS 环境变量
├── modules/desktop/apps.nix       应用清单（见 §4；只含龙芯实测可构建项）
├── modules/desktop/heavy-apps.nix 可选（不在默认配置）：thunderbird / krita / telegram-desktop → 单独 flake 输出 loongarch64-heavy / heavy-apps
├── modules/services/v2raya.nix    services.v2raya.enable（package = pkgs.v2raya → 经 overlay 为 2.5.16 自带核心），防火墙放行 2017（Web 界面）
├── modules/home.nix               home-manager：programs.caelestia（不托管 settings）、dots 两文件覆写、fcitx5 图标兜底、
│                                  hyprland-session.target、dots 本体「不存在才复制」的 activation
├── modules/users.nix              user / root：公钥、密码哈希（Human 指定值）、组（wheel/video/input/docker）、fish
├── packages/v2raya/default.nix            #21：v2raya 2.5.16 + v2raya_core 2.5.16，从官方 v2rayA/v2rayA 源码构建（AGPL-3.0 / MPL-2.0）
├── packages/m3shapes/default.nix          vendor github:soramanew/m3shapes@32ad9ce（Apache-2.0）
├── packages/caelestia-shell/default.nix   vendor github:caelestia-dots/shell@77a7e1e7（GPL-3.0）
├── packages/caelestia-cli/default.nix     vendor github:caelestia-dots/cli@ea4cc5e2（GPL-3.0）
├── packages/caelestia-hm-module.nix       vendor shell 仓库的 nix/hm-module.nix（programs.caelestia 选项）
├── patches/utmp-raw-loongarch64.patch     给 Rust crate utmp-raw 补 loongarch64（tuigreet 的依赖）
├── dots/hypr-user.lua / hypr-vars.lua     Caelestia dots 覆写（NixOS 路径、输入法、夜灯；编辑器/光标/挂起变量）
├── dots/icons/keyboard.svg                fcitx5 托盘图标兜底（Material Symbols keyboard，Apache-2.0）
└── README.md                      更新为新结构与构建/部署命令
```

与 Human x86_64 配置的对应关系：系统层 = 它的 configuration.nix（去掉 x86 专属：CachyOS 内核、Intel 显卡/NPU、蓝牙、
Clash Verge → 本卡按总卡要求换成 v2rayA）；用户层 = 它的 home.nix（去掉 x86 预编译应用与 Hermes/Pi agent，见 §4）；
dots 覆写 = 它的 §2.5（去掉笔记本专属的触摸板/HiDPI/HDMI 镜像项）。

## 2. 上游 Caelestia 三包的 vendor 与改动

### 2.1 为什么不直接引用上游 flake

docs/06 §4 的结论：上游 `caelestia-dots/shell`、`cli`、`soramanew/m3shapes` 用
`systems' = lists.intersectLists platforms.linux systems.flakeExposed` 决定输出平台，在它们各自锁定的官方 nixpkgs 下没有
`loongarch64-linux`，所以官方输出里没有龙芯包。按该结论走 vendor 路线：把三份表达式拿进本仓库 `packages/`，用本地
`pkgs.callPackage` 构建——这样用的是我们的 loong-master nixpkgs，不受上游输入限制，也不必再从 git.outfoxxed.me 等
额外源拉东西。（补充事实：如果给上游 flake 加 `inputs.nixpkgs.follows`，因为 loong-master 的 `flakeExposed` 含
`loongarch64-linux`，它的输出也会出现龙架构——这是可以反馈上游的一条信息，见 §8。）

### 2.2 每个包改了什么

| 包 | 来源 rev | 改动 | 理由 |
|---|---|---|---|
| `m3shapes` | soramanew/m3shapes `32ad9ce` | 源码从 `./..` 改为 `fetchFromGitHub` + narHash `sha256-YZelgEZflFNwGutX4/tIzBdbOeghJgE2oDw0uWYGxns=` | vendor |
| `caelestia-shell` | caelestia-dots/shell `77a7e1e7` | ① 源码改为 `fetchFromGitHub`（`sha256-YD3Kr0WBlw72iaQIMPXB5dgNOLFaqAzVOazD9nbMEKI=`）；② quickshell 用 nixpkgs 的 0.3.2，**不用** 上游的 `quickshell.withModules [...]`，改为在启动器 `makeWrapper` 里 `--prefix QML2_IMPORT_PATH`（m3shapes、qtmultimedia）和 `--prefix QT_PLUGIN_PATH`（qtimageformats、qtmultimedia）；③ 可执行名用 `${quickshell}/bin/quickshell`（nixpkgs 的 quickshell 不装 `qs` 别名）；④ cli 换成本仓库版本 | nixpkgs 的 quickshell 没有 `withModules` 这个 passthru；效果等价（都是把模块的 QML/插件目录塞进搜索路径） |
| `caelestia-cli` | caelestia-dots/cli `ea4cc5e2` | ① 源码改为 `fetchFromGitHub`（`sha256-WDW7qJRKnKSQJJZsjcM1zWsArTVYSiSXWn0swQ/7UTs=`）；② **去掉 `dart-sass` 硬依赖**；③ 加一行补丁：`apply_discord` 开头 `if shutil.which("sass") is None: return` | nixpkgs 的 dart-sass 是 x86_64/aarch64 预编译二进制，龙芯无包；上游只在生成 Discord 主题时调用 `sass`，没有 Discord 就用不到，补丁让它在没有 sass 时安静跳过而不是抛异常 |
| `caelestia-hm-module` | shell 仓库 `nix/hm-module.nix` | 上游通过 `importApply ./nix/hm-module.nix self` 从 flake 自身取默认包；改为显式接受 `{ caelestia-shell, caelestia-cli }` 两个参数，其余逐行保留 | 我们的包不在 flake 的 packages 输出里 |

`caelestia-shell` 与 `caelestia-cli` 互相引用（shell 的 with-cli 变体要把 cli 放进运行时依赖；cli 可选带 shell）。
`flake.nix` 里的解环顺序：先 `callPackage ./packages/caelestia-shell { caelestia-cli = null; withCli = false; }`
得到 base，再 `callPackage ./packages/caelestia-cli { caelestia-shell = base; withShell = false; }`，
最后 `base.override { inherit caelestia-cli; withCli = true; }`——与上游 `packages.<system>.with-cli` 等价。

### 2.3 dots 本体怎么落地

dots 仓库（`caelestia-dots/caelestia@66125ba4`，narHash `sha256-NNLicFSXQdcciGKq91/z5W4fyqQQBrmo5geKjZajaHA=`）用
`fetchFromGitHub` 取源，由 `modules/home.nix` 的 activation **复制**（不是链接）到 `~/.config/`：
`hypr/ fish/ foot/ fastfetch/ btop/ micro/`、`thunar/ → Thunar/`、`starship.toml`。**只在目标不存在时复制**，用户改过的不覆盖；
`~/.config/hypr` 必须可写，因为 Caelestia CLI 切配色时会写 `hypr/scheme/current.lua`（用 xdg.configFile 做只读链接会失败）。
两个覆写文件 `hypr-user.lua` / `hypr-vars.lua` 由 home-manager 托管成只读链接（它们只是输入）。
`programs.caelestia.settings` 刻意不设：shell.json 由 shell 自己写回（Human 避坑 #26）。

## 3. 内核与工具链（总卡 #14 第 3 点）

> **对 docs/06 的勘误（以本文为准）**：docs/06 §6 写「`linuxPackages_latest` 属性不存在、6.18.65 即最新」不准确——
> `nix eval …version` 能求值不代表闭包能构建，反过来也可能漏掉可用项；dry-run 实测 `linuxPackages_latest` = **7.3.6** 且全部命中缓存。
> 同理，docs/06 §3 标「可直接用」的 libreoffice / localsend / obs-studio / google-chrome / obsidian / android-studio / adw-gtk3 等
> 被 dry-run 拦下（依赖闭包里有龙芯无包的预编译件），排除原因见 §4。docs/06 已验收，不再改动；两处以本文为权威清单。

实测（目标机 `nix eval nixpkgs#…`，2026-11-28）：

| 项 | 版本 | 说明 |
|---|---|---|
| 内核 | **7.3.6**（`pkgs.linuxPackages_latest.kernel`） | 全部命中 cache.nix4loong.cn。默认内核是 6.18.65；docs/06 写「linuxPackages_latest 属性不存在」是用 `nix eval …version` 的误判。同一台机器上 Arch liveUSB 跑过 7.2.9，硬件兼容有实证。回滚靠 systemd-boot 保留的旧代次 |
| gcc | 16.2.0 | 默认 stdenv 也是它 |
| clang / llvm | 21.1.8 | caelestia-shell 用 clangStdenv 构建 |
| go | 1.27.4 | v2ray / v2raya 的 buildGoModule |
| rustc / cargo | 1.99.1 | tuigreet、starship、eza 等 |
| Qt | 6.12.0 | quickshell / caelestia / KDE 应用 |

## 4. 应用清单：进了什么、没进什么（全部 dry-run 实测）

**进了配方**（`modules/desktop/apps.nix` + `modules/home.nix`）：firefox 161、okular / gwenview / kate / kimageformats
26.08.3、qtengine 0.2.4、vlc、smplayer、mpv 0.42.0（无脚本、无 YouTube 集成）、7zz、file-roller、foot、fastfetch、btop、
htop、micro、starship、eza、zoxide、direnv、jq、lazygit、bat、ripgrep、ydotool、hyprpicker、xdg-user-dirs、trash-cli、
grim / slurp / swappy、wl-clipboard、cliphist、fuzzel、libnotify、gammastep、pwvucontrol、brightnessctl、ddcutil、lm_sensors、
polkit_gnome、papirus-icon-theme、bibata-cursors、fish、docker 29.9.3；桌面栈 hyprland 0.57.2、quickshell 0.3.2、
xdg-desktop-portal-hyprland 1.5.0、greetd 0.10.3、tuigreet 0.11.2（打补丁）、cage 0.3.1、fcitx5 全套、pipewire。

**可选（单独 flake 输出 `loongarch64-heavy` / `heavy-apps`，本地重编译数小时；不能放 specialisation，见 §5.2）**：thunderbird 161.0（本体 + nodejs）、krita 6.0.4.1
（+ opencv 4.13、mlt、pyqt6 等 29 个派生项）、telegram-desktop 7.4.4（+ tg_owt WebRTC、tde2e 等 23 个派生项）。

**没进配方，原因如下**：

| 项 | 原因（实测） | 对 Human 的影响 |
|---|---|---|
| qq / wechat / qqmusic | nixpkgs 里是 x86_64 预编译二进制，龙芯无包（docs/06 §7） | 需 Human 决策：AOSC 包移植 / wine / web 版 |
| chromium 及一切 Electron 应用（obsidian、android-studio 等） | Chromium 构建系统 `target_cpu` 只认 x64/x/arm/arm64，评估即报 "no chromium Rosetta Stone entry for cpu: loongarch64" | 浏览器用 firefox |
| google-chrome | 同上，且是 x86 预编译 | 同上 |
| libreoffice-stable / -fresh | 闭包依赖 openjdk-minimal-jre-21，龙芯无 openjdk 包 | 办公暂缺 |
| openjdk17 / 21 | 本身 `Refusing to evaluate`（platforms 不含 loongarch64） | Godot/Android 开发环境暂不可行 |
| godot_4、android-studio | meta 不含 loongarch64 / x86 预编译 | 同上 |
| localsend | 依赖 flutter-wrapped SDK（预编译二进制） | — |
| obs-studio | 包自身 meta.platforms 不含 loongarch64 | — |
| adw-gtk3 | 依赖 dart-sass（预编译二进制） | GTK 应用用默认 Adwaita；Caelestia 配色对 GTK 的接管会少一层 |
| yt-dlp | postPatch 用 deno（龙芯无包）→ mpv 也连带需要关 YouTube 支持 | — |
| nix-ld 2.0.7 | 自带 nolibc 头文件的 `_auxv` 没有 loongarch64 声明，C 部分编译失败 | 非 Nix 二进制的动态库兜底不可用（对龙芯意义不大） |
| steam | 客户端 x86 预编译（docs/06 §1.3） | 不复刻 |
| hermes-agent / Firecrawl / ZeroTier | 范围待 Human 定（docs/06 §7）；Hermes 上游平台支持未探测 | 另立卡 |

## 5. 龙芯移植补丁

### 5.1 `patches/utmp-raw-loongarch64.patch`（tuigreet 的 Rust 依赖）

- 现象：`tuigreet-0.11.2` 构建到 `utmp-raw v0.4.0` 时 `compile_error!("The target platform is not supported, please help us add it.")`。
- 原因：该 crate 的 `lib.rs` 用 `cfg_if!` 按 `target_arch` 选两组 utmp 结构体布局：`x32`（x86/x86_64/arm/mips/ppc/riscv/sparc…，
  32 位 `ut_session`/`tv_sec`/`tv_usec`，`struct utmp` 384 字节）与 `x64`（aarch64/s390x，64 位，400 字节）。没有 loongarch64 分支。
- 判断：loongarch64 是 LP64，glibc 没有龙芯专属的 `bits/utmp.h`，用的是通用布局（`long ut_session`、64 位 `timeval`），
  与 aarch64 同一组；x86_64 之所以在 x32 组是因为它有历史兼容用的 glibc 覆盖。按 400 字节算一遍也对得上。
- 补丁：在 x64 组加一行 `target_arch = "loongarch64",`（10 行 unified diff）。
- 注入方式：**不能**用 `cargoPatches`（nixpkgs 手册：它用于补 crate 自身源码如 Cargo.lock，会同时应用到主源码上，文件不存在就失败）。
  用 `pkgs.tuigreet.overrideAttrs (old: { cargoDeps = old.cargoDeps.overrideAttrs (o: { nativeBuildInputs = (o.nativeBuildInputs or []) ++ [ pkgs.patch ]; buildCommand = o.buildCommand + "\npatch -p1 -d \"$out/source-registry-0/utmp-raw-0.4.0\" < ${patch}"; }); })`。
  vendor 目录里每个 crate 的 `.cargo-checksum.json` 是 `{"files": {}}`，cargo 不校验单文件哈希，所以改文件是允许的。
  踩了两次坑：① 第一次把 `nativeBuildInputs` 整个覆盖成 `[ patch ]`，把 `fetch-cargo-vendor-util` 挤掉导致 exit 127——要追加；
  ② 第二次用 `postBuild`，vendor 构建成功但文件没变——这个 vendor 目录是 `runCommand` 派生项，不执行 postBuild（见 §5.3），
  改成接在 `buildCommand` 后面后才生效。
- 上游反馈价值：这是对 crates.io `utmp-raw` 的一行 PR，让 tuigreet 等所有依赖它的程序在龙芯上可编译。

### 5.2 配方层的 workaround（不是补丁但同属移植）

- `programs.qt.enable` → `qt.enable`（这版 nixpkgs 改名）；`qtengine` 通过 `qt.enable` 进入 `QT_PLUGIN_PATH`，`QT_QPA_PLATFORMTHEME=qtengine` 全局再设一次。
- `services.pipewire.jack.enable` 已弃用，不开；需要 JACK 的应用用 `pipewire.jack` 的 `pw-jack` 包装。
- home-manager 26.11 与 nixpkgs 27.05pre 的版本提示：`home.enableNixpkgsReleaseCheck = false`（龙芯分支没有对应的 HM 发行版，只能跟 unstable）。
- **cpptrace 1.0.4**（quickshell 的依赖）：上游 CMake 默认把单元测试一起编译，在 loongarch64 上链接 `test/unittest` 时
  `relocation truncated to fit: R_LARCH_PCREL20_S2 against 'raw_trace_multi_1()'`（LoongArch 链接松弛溢出，binutils 自己建议 `-mno-relax`）。
  运行库本体没问题，关掉测试即可：flake.nix 里用 `loongarchFixes` overlay 给 cpptrace 追加 `-DCPPTRACE_BUILD_TESTING=OFF`，
  同时作用于本 flake 自建的包和 NixOS 模块实例化的 pkgs，保证闭包里只有一份 cpptrace。（这个 overlay 是 2026-11-28 20:15:59
  出现在共享工作区里的——不是本卡执行者也不是主理人所改，最可能是 Human 直接编辑；内容核对正确后采纳，并去掉了原先在
  shell 包里单独 override 的重复写法。）
- **nix-ld 2.0.7**：自带的 nolibc 头文件用到只在部分架构声明的 `_auxv`，loongarch64 缺失，C 部分编译失败。它只是给非 Nix 二进制
  找动态库用的（x86 预编译二进制在龙芯本来就不能跑），v1 不启用 `programs.nix-ld`。
- **重型应用不能放 specialisation**：NixOS 会把每个 specialisation 的 toplevel 一起构建进主系统 toplevel，实测 `nix build .`
  直接开始下载 thunderbird 的 831 MB 源码。改成单独的 flake 输出 `nixosConfigurations.loongarch64-heavy` 和 `packages.heavy-apps`。

### 5.3 两个拖慢构建、值得记住的 Nix 行为（实测）

1. **源码下载（固定输出派生项）的代理来自 nix 客户端的环境，不是 nix-daemon 的**。我只给守护进程设了代理时，构建沙箱里
   `https_proxy` 等变量存在但**值为空**，curl 直连 github.com / media.xiph.org 只有 55–64 KB/s，一个 90 MB 的源码拖了 20 分钟；
   在跑 `nix build` 的那个 shell 里 `export` 代理后再启动，沙箱里的 curl 走 192.168.50.29:20171，10–27 MB/s。
   （NixOS 的 `/etc/systemd/system` 是只读链接，给 nix-daemon 加 drop-in 要么走声明式配置，要么用 `systemctl set-environment`。）
2. **这版 nixpkgs 的 `runCommand` 派生项不执行 `postBuild`**：`overrideAttrs (o: { postBuild = …; })` 静默无效（目标机用最小实验证实：
   同样的命令接到 `buildCommand` 后面才生效）。给 tuigreet 的 vendored 依赖打补丁时踩到，第一次改完 vendor 目录里文件纹丝不动。

## 6. v2rayA（总卡 #14 第 5 点；#21 按 Human 指令升到官方最新）

### 6.0 现状：v2raya 2.5.16 + 自带核心，从官方仓库源码构建

- **来源**：`github.com/v2rayA/v2rayA` 的 tag **v2.5.16**（2026-11-18 发布；2026-11-28 23:00 用 GitHub API 实取为当时最新 release：
  `GET /repos/v2rayA/v2rayA/releases/latest` → `tag_name: v2.5.16`，最近 5 个为 2.5.16 / 2.5.15 / 2.5.14 / 2.5.13 / 2.5.10）。
- **配方**：`packages/v2raya/default.nix`（结构沿用 nixpkgs 表达式，按 2.5.x 布局改），flake.nix 的 `upstreamV2raya` overlay 把
  `pkgs.v2raya` 指向它，`services.v2raya.package = pkgs.v2raya` 自动拿到；NixOS 模块的 `package.override { v2ray = cliPackage; }`
  在这个包里是兼容占位（参数被接受但不使用）。
- **2.5.x 的架构变化（决定打包方式）**：仓库拆成 `core/`（v2raya-core：合并编译的 xray-core + MultiObservatory，MPL-2.0，
  go 1.27，`./main`）、`service/`（v2rayA 守护进程，go 1.26）、`gui/`（yarn 前端）。2.5.x **只支持自带的 v2raya_core**，不再调用
  外部 v2ray/xray 二进制（`service/kernel/v2ray/where/where.go`："Since v2rayA now only supports v2raya_core"；README：
  "Core: `v2raya_core` of the same version as v2raya, next to it or in PATH"）。所以包同时产出 `bin/v2rayA` 与 `bin/v2raya_core`。
  上游 CI 对 loong64 用 CGO（zig 静态链接）；在 Nix 上用本地 gcc、buildGoModule 默认即可。
- **构建参数**（照上游 build.sh / `_build_binaries.yml`）：service `go build -trimpath -ldflags "-X github.com/v2rayA/v2rayA/conf.Version=2.5.16 -s -w"`；
  core `go build -trimpath ./main -ldflags "-X main.Version=2.5.16 -s -w"`，产物改名 `v2raya_core`，与 v2rayA 同目录。
- **资产目录**：2.5.x 的 service 读 `V2RAY_LOCATION_ASSET`（`service/kernel/v2ray/asset/asset.go` GetV2rayLocationAssetOverride），
  再作为 `XRAY_LOCATION_ASSET` 传给 core；不设的话 v2rayA 会在运行时目录里自己下载/链接 dat 文件（首次运行需要联网）。
  配方用 `runCommand` 合成一个目录（`geoip.dat` ← nixpkgs `v2ray-geoip` 2026-11，`geosite.dat` ← `v2ray-domain-list-community`），
  在 v2rayA 包装器里 `--set V2RAY_LOCATION_ASSET`，离线也能用。nixpkgs 旧包用的 `XDG_DATA_DIRS` 对 2.5.x 不适用。
- **哈希实算过程**（tmux `hashloop`，日志 `/root/hashloop.log`）：src NAR 哈希在目标机直接算（下载 tag 压缩包 → 去顶层目录 →
  执行 postFetch 的 npmmirror→yarnpkg sed → `nix hash path`）= `sha256-+nqGhb3cOH/gwdRl41FQ6nsYTiS4uia960MKDox3QaQ=`；
  core vendorHash `sha256-0jMl0unNB5Atau+yKO7n4bR/Y1qzOKSG16S0Cu4lDz8=`、yarn offlineCache `sha256-7HAmziWqrJ3uASgN/CCMdBHxBAOk6O30z3KJ3QCNMM8=`、
  service vendorHash `sha256-PE36aAmvazZVsFCmkYfEQe05/pWiE4CiEgtVnVBqqEs=` 由自动迭代脚本读 Nix 报的 `got:` 回填（占位用互不相同的
  假值以便定位；第一次占位末位不是合法 base64 尾字节导致 sed 没命中，改成 `…A=` 后 3 轮收敛）。
- **v2fly/v2ray-core**：上游最新 v5.53.0（2026-08-02），nixpkgs 5.49.0——对 2.5.16 已无关（2.5.x 不再用外部核心）。
- 没有占位、别名或「装个别的代替」。

### 6.1 来源与版本实证（Human 验收口径，目标机 `nix derivation show` 实取）

**#21 后（v2raya 2.5.16，闭包 i1smfjlw…）**：

```
$ P=/nix/store/i1smfjlwx0mpnabamalf0x3wyywgndss-nixos-system-loongarch64-27.05.20261127.6aa9dfb
$ grep ExecStart $P/etc/systemd/system/v2raya.service
   ExecStart=/nix/store/5bk4h54s…-v2raya-2.5.16/bin/v2rayA --log-disable-timestamp
$ ls …-v2raya-2.5.16/bin/          → v2rayA（包装器） .v2rayA-wrapped  v2raya_core → …-v2raya-core-2.5.16/bin/v2raya_core
$ …-v2raya-2.5.16/bin/v2rayA --version          → 2.5.16
$ …-v2raya-2.5.16/bin/v2raya_core version       → V2RAYA_CORE 2.5.16 (based on xray-core 26.10.31)
$ nix derivation show …v2raya-2.5.16.drv | grep src → /nix/store/k2d1v52v…-source
$ nix derivation show $(nix-store -q --deriver /nix/store/k2d1v52v…-source) | grep -o 'https://github.com/v2rayA/v2rayA/[^"]+'
   https://github.com/v2rayA/v2rayA/archive/refs/tags/v2.5.16.tar.gz      （"tag":"v2.5.16"）
$ …v2raya-2.5.16.drv   ldflags → -s -w -X github.com/v2rayA/v2rayA/conf.Version=2.5.16 -buildid=
$ …v2raya-core-2.5.16.drv ldflags → -s -w -X main.Version=2.5.16 -buildid=   subPackages → ./main
$ grep -o "export V2RAY_LOCATION_ASSET=[^ ]*" …/bin/v2rayA   → …-v2raya-assets（geoip.dat 23.9 MB / geosite.dat 2.4 MB）
$ 闭包逐名对比 #16 闭包：只有 assets/v2raya-2.2.7.5/v2ray-assets/v2ray-core-5.49.0 → v2raya-2.5.16/v2raya-assets/v2raya-core-2.5.16 变化
```

结论：闭包里的 v2rayA 与 v2raya_core 都由 **官方上游仓库 github.com/v2rayA/v2rayA 的 v2.5.16 tag 源码**经 `buildGoModule` 构建，
版本号与 API 实取的最新 release 一致，无中间源、无替代。

**#16 原版（v2raya 2.2.7.5，闭包 ws4jfvci…，已被 #21 替换，保留作历史）**：nixpkgs `v2raya-2.2.7.5.drv` 的 src 派生项 URL 为
`https://github.com/v2rayA/v2rayA/archive/refs/tags/v2.2.7.5.tar.gz`（owner/repo/rev = v2rayA/v2rayA/refs/tags/v2.2.7.5），
Go 链接标记 `github.com/v2rayA/v2rayA/conf.Version=2.2.7.5`；观澜与白砚独立实取一致。当时如实记录了「nixpkgs 为 2.2.7.5、
上游最新 release 为 v2.5.16」的版本差距，Human 据此下达 #21 升级指令。

## 7. 构建过程与问题

### 7.1 第一次整机构建失败：cpptrace 的单元测试链接溢出（20:14）

现象：`nix build .` 跑 3 分 42 秒后以 `BUILD_EXIT=1` 退出，第一个失败的是 `cpptrace-1.0.4`，
随后 quickshell → caelestia-shell → etc → 系统闭包全部连带失败：

```
cpptrace> ld.bfd: relocation truncated to fit: R_LARCH_PCREL20_S2 against `raw_trace_multi_1()'
cpptrace> ld.bfd: recompile with 'gcc -mno-relax' or 'as -mno-relax' or 'ld --no-relax'
error: Cannot build '/nix/store/6dsxz3pgrf5hg05r9nwabc4qslnkfp57-cpptrace-1.0.4.drv'.
```

原因：cpptrace 的 CMake 默认 `CPPTRACE_BUILD_TESTING=ON`，会把 `test/unittest` 一起编译。
这个测试二进制依赖 gtest，在 loongarch64 的链接松弛（relaxation）下出现 PCREL20_S2 重定位溢出。
库本体没有任何问题，坏的只是测试程序。nixpkgs 的 cpptrace 还传了 `BUILD_TESTING:BOOL=TRUE`，
所以 `doCheck = false` 没用——那只跳过 checkPhase，挡不住 buildPhase 里编译测试。

修补（`flake.nix` 的 `loongarchFixes` overlay）：给 cpptrace 的 cmakeFlags 追加
`-DCPPTRACE_BUILD_TESTING=OFF`；同时让系统实例（`nixpkgs.overlays`）与 flake 自建的 Caelestia
三包用**同一份** overlay，避免出现两个 cpptrace 变体。

验证：单独 realise 修补后的 cpptrace 通过——
`/nix/store/k0qpvjdav4cfq7knngv36mwccfkwkrm9-cpptrace-1.0.4`，test/unittest 不再参与编译。
整机构建于 20:16:52 重新开始（510 个派生项），结果见文末「构建结果」。

### 7.2 cpptrace 之后到成功之前的其余问题（全部实测、全部修掉）

| 时间 | 失败点 | 处理 |
|---|---|---|
| 20:01 | tuigreet 的 vendored 依赖 utmp-raw 没有 loongarch64 分支，`compile_error!` | §5.1 的 10 行补丁，经 cargoDeps 的 buildCommand 注入 |
| 20:01 | 补丁注入到 cargoDeps 的 `postBuild`，vendor 目录构建成功但文件没变 | `runCommand` 派生项不执行 postBuild（§5.3），改接 buildCommand |
| 20:17 | 源码下载不走代理（沙箱里 https_proxy 为空值，直连 55–64 KB/s）；specialisation 把 thunderbird 831 MB 源码拉进主闭包 | 在 nix 客户端环境 export 代理（§5.3）；重件拆成单独 flake 输出 |
| 20:40 | nix-ld 2.0.7 自带 nolibc 缺 `_auxv` 的 loongarch64 声明 | v1 不启用 nix-ld |
| 20:45 | eza：rustc 1.99.1 偶发 SIGSEGV；caelestia-cli：hatchling 拒绝 `0-unstable-…` 版本串；v2rayA 2.2.7.5 的 yarn 缓存用 Node 逐包拉、不读代理 | eza 重试即过；后端版本 `SETUPTOOLS_SCM_PRETEND_VERSION = "0.0.0"`；prefetch-yarn-deps 加 `NODE_USE_ENV_PROXY=1` |
| 22:39 | — | **BUILD_EXIT=0**（#16 闭包 ws4jfvci…） |

### 7.3 #21 增量重建：v2raya 2.2.7.5 → 2.5.16（23:03–23:25）

先用 `.#nixosConfigurations.loongarch64.config.services.v2raya.package` 单包烟雾构建（hashloop 3 轮，每轮 30 秒–4 分钟，含 yarn 1000+ 包
经代理拉取与两个 Go 模块 vendor），通过后 `nix build .` 增量：第一轮 18 个装配项（18 秒）→ 调整资产包装后第二轮 20 个（约 3 分钟，
含 v2raya service 重编译），得到 i1smfjlw…；`nix flake check` all checks passed。闭包与 #16 逐名对比只有 v2raya 相关 4 项变化，
验证了增量性。

## 8. 给上游的反馈素材（供 #18 使用）

1. **caelestia-dots/shell、cli、soramanew/m3shapes**：三个 flake 用 `systems.flakeExposed` 决定平台；说明只要 `inputs.nixpkgs.follows`
   指向龙芯分支即可导出 loongarch64-linux，并附上本仓库 vendor 的三处改动（quickshell 无 withModules 的等价写法、cli 去掉 dart-sass 硬依赖的补丁）。
2. **caelestia-dots/cli**：建议 `dart-sass` 改为可选依赖（或在无 sass 时跳过 Discord 主题）——它是 GTK 主题链里唯一不能在龙芯上构建的一环。
3. **crates.io utmp-raw**：一行 PR 加 `target_arch = "loongarch64"`（见 §5.1），tuigreet 直接受益。
4. **nix-ld**：自带的 nolibc 在 loongarch64 上 `getauxval` 用到未声明的 `_auxv`（nix-ld 2.0.7），需补 loongarch64 的 arch 头文件。
5. **loongson-community/nixpkgs**：a) `mpv` 包装的 `passthru.tests.mpv-scripts-should-not-collide` 会强制求值整个 `mpvScripts`，其中
   `mpv-playlistmanager` 依赖 deno、`autosub` 依赖 openjdk——在龙芯上 `pkgs.mpv` 连评估都过不了，建议把该测试改成惰性/过滤；
   b) `yt-dlp` 的 postPatch 依赖 deno，龙芯不可构建；c) dart-sass / deno / flutter / dart 等「预编译二进制 + platforms 不含 loongarch64」
   的包，是 LibreOffice（openjdk）、adw-gtk3、localsend、obsidian 等一连串包不可用的根因，值得在 loong-master 的 Hydra 任务里优先补齐；
   d) cpptrace 1.0.4 单测在 LoongArch 链接 R_LARCH_PCREL20_S2 溢出（建议打包时关 BUILD_TESTING 或加 -mno-relax）；
   e) `prefetch-yarn-deps` 用 Node 拉依赖但不读代理（Node ≥ 24 加 NODE_USE_ENV_PROXY=1 即可），建议包装器里默认带上；
   f) `runCommand` 派生项不执行 `postBuild`，`overrideAttrs { postBuild }` 静默无效——值得在手册里写明或修 builder。
6. **rustc 1.99.1（loongarch64）**：编译 eza 0.23.5 时在 `rustc_mir_transform::remove_zsts` 段错误（SIGSEGV），重试即过，属偶发 ICE；
   附 backtrace 片段（见 build16-attempt5.log）供 rust 项目参考。
7. **loongson-community/nixpkgs / 部署期发现（青岚，docs/08 §3.1）**：nixpkgs 的 ASLR 加固默认 `55-nixos-aslr-entropy.conf` 写
   `vm.mmap_rnd_bits=20`（x86 取值），龙芯 7.3.6 内核实测上限 18（19/20 → EINVAL），导致 systemd-sysctl 失败、switch-to-configuration
   退出码 4、无法切代。配方已加 `boot.kernel.sysctl."vm.mmap_rnd_bits" = 18`（modules/kernel.nix）。值得反馈 loong-master 按架构取值。
8. **v2rayA 2.5.x 打包经验（#21）**：仓库拆 core/service/gui、只支持自带 v2raya_core；yarn.lock 里 7 条 npmmirror URL、nixpkgs 惯例
   改回 yarnpkg；Go 两个模块（go 1.26 / 1.27）。可反馈上游：发布 tag 里把 yarn.lock 统一为官方 registry，省掉打包方的 sed。

## 9. 复现入口

在目标机上（root，tmux 里）：

```bash
# 代理：nix-daemon 走 host 的 v2rayA 拉 GitHub（flake 输入），龙芯缓存直连
systemctl set-environment http_proxy=http://192.168.50.29:20171 https_proxy=http://192.168.50.29:20171 \
  no_proxy=localhost,127.0.0.1,cache.nix4loong.cn,download.nix4loong.cn,hydra.nix4loong.cn,mirrors.nju.edu.cn,mirror.sysu.edu.cn,api.github.com
systemctl restart nix-daemon
# 配方同步到 /root/nixos 后
cd /root/nixos && nix eval --raw '.#nixosConfigurations.loongarch64.config.system.build.toplevel.drvPath'   # 只评估
SUBS="https://cache.nix4loong.cn https://mirrors.nju.edu.cn/nix4loong/store"
nix build . --out-link /root/result-desktop --print-build-logs --max-jobs 3 --cores 3 --option substituters "$SUBS"
nix flake check --option substituters "$SUBS"
```

## 10. 给部署卡（#17）的交接

- 闭包：**#21 后用 `/nix/store/i1smfjlwx0mpnabamalf0x3wyywgndss-nixos-system-loongarch64-27.05.20261127.6aa9dfb`**（`/root/result-desktop` 当前指向它；v2raya 2.5.16 自带核心）。#16 原版 ws4jfvci… 的 v2raya 是 2.2.7.5，不要再部署它。
- 部署顺序（保证随时可登录）：
  1. 记录当前代次：`nixos-rebuild list-generations | tail -1`；回滚命令：`sudo nixos-rebuild switch --rollback`。
  2. `sudo nixos-rebuild test --flake /root/nixos#loongarch64 --option substituters "$SUBS"` —— test 模式立即激活但不改默认启动项。
  3. 验证 SSH 仍可登录（本配方没有改网络栈：仍是 dhcpcd + 同一网段 DHCP，`networking.nix` 里有说明为什么没换 NetworkManager）。
  4. 重启前检查生成的 `/etc/greetd/config.toml`（Human 避坑 #47：command 必须单行）；重启 → tuigreet → `start-hyprland` → Caelestia。
  5. 确认桌面后 `sudo nixos-rebuild switch --flake …` 固化为默认代次。
- 内核从 6.18.65 换到 7.3.6：systemd-boot 菜单保留旧代次，启动失败可在菜单选回。
- 密码：按 Human 指定值，以哈希写在 `modules/users.nix`（`hashedPassword`，每次激活写回；日常 `passwd` 改的会在下次 rebuild 被覆盖）。
  root SSH 仍只允许密钥（`PermitRootLogin prohibit-password`，`PasswordAuthentication no`）——这是本卡的决定，理由：密码已用于控制台/sudo，SSH 再开密码登录没有必要。
- v2rayA 2.5.16：Web 界面 2017；`v2raya_core` 与 v2rayA 同目录，无需额外配置；资产目录已由包装器设好（V2RAY_LOCATION_ASSET），首次运行不联网下载 dat。本机首次部署 2.5.x，不涉及 2.4+ 的 BoltDB 迁移。
- 已知限制（部署后预期现象）：GTK 应用是默认 Adwaita 主题（adw-gtk3 不可构建）；没有 chromium/electron 应用；没有 nix-ld；
  Caelestia shell 的网络小组件不显示状态（没有 NetworkManager）；thunderbird/krita/telegram 需要单独构建 specialisation。

## 构建结果

```
$ tail /root/build16.log
building '/nix/store/wsjv8i0vyhwl5l22dwgvn3999lrjgfqv-nixos-system-loongarch64-27.05.20261127.6aa9dfb.drv'...
BUILD_EXIT=0
BUILD_END 2026-11-28T14:39:00Z
/nix/store/ws4jfvci6fsj7181hp7x8k8rwxccsa82-nixos-system-loongarch64-27.05.20261127.6aa9dfb

$ cd /root/nixos && nix flake check
checking derivation checks.loongarch64-linux.system...
running 0 flake checks...
all checks passed!

$ /root/result-desktop/sw/bin/nixos-version
27.05.20261127.6aa9dfb (Axolotl)
$ readlink -f /root/result-desktop/kernel   → /nix/store/…-linux-7.3.6/vmlinuz.efi
$ nix path-info -S <闭包>                    → 19922531560 字节；nix-store -qR | wc -l → 1795
$ ls sw/bin | grep -E '^(Hyprland|start-hyprland|hyprctl|uwsm|v2rayA)$'   → Hyprland hyprctl start-hyprland uwsm v2rayA
$ ls etc/systemd/system/graphical.target.wants/  → greetd.service
$ ls etc/systemd/system/multi-user.target.wants/  → sshd dhcpcd v2raya docker avahi-daemon home-manager-user …
$ cat /nix/store/w044cp9…-greetd.toml | grep ^command   → 单行 cage → foot → tuigreet --time --asterisks --cmd start-hyprland
$ grep -E '^(PasswordAuthentication|PermitRootLogin)' etc/ssh/sshd_config   → no / prohibit-password
$ md5sum flake.lock → 34db85bb094d8bcbff4321c3403f0833（已回填到工作区；nixpkgs 6aa9dfb5 / home-manager 5f5abf5e）
```

闭包里按名字核到的版本：hyprland-0.57.2、quickshell-0.3.2、caelestia-shell-1.0.0、caelestia-cli-0-unstable-2026-11-28、
caelestia-qml-plugin、m3shapes-1.0.0、qtengine-0.2.4、xdg-desktop-portal-hyprland-1.5.0、greetd-0.10.3、cage-0.3.1、foot-1.28.0、
tuigreet-0.11.2（`--help` 含 --time/--asterisks/--cmd/--background）、fcitx5-5.1.23、firefox-161.0、qtbase-6.12.0、
v2raya-2.2.7.5、v2ray-core-5.49.0（#21 后换成 v2raya-2.5.16、v2raya-core-2.5.16、v2raya-assets）、v2ray-geoip-2026-11、v2ray-domain-list-community-20261115005626、docker-29.9.3、
gcc-16.2.0、clang-21.1.8、go-1.27.4、rustc-1.99.1、linux-firmware-20261124、linux-7.3.6。

home-manager 世代：`home-files/.config/caelestia/{hypr-user.lua,hypr-vars.lua}` 托管链接，`activate` 含 `installCaelestiaDots`，
`home-path/bin` 含 caelestia、caelestia-shell、firefox、xrdb；dots 源目录（btop fastfetch fish foot hypr micro thunar starship.toml …）在闭包里。

工作区 `nixos/` 与目标机 `/root/nixos` 的 flake.nix / configuration.nix / hyprland.nix / caelestia-cli md5 一致——仓库里存的就是实际构建的那份。

### #21 增量重建结果（v2raya 2.5.16）

```
$ tail /root/build16.log            → BUILD_EXIT=0  BUILD_END 2026-11-28T15:25:32Z
                                      /nix/store/i1smfjlwx0mpnabamalf0x3wyywgndss-nixos-system-loongarch64-27.05.20261127.6aa9dfb
$ nix flake check                   → all checks passed!
$ nix path-info -S <闭包>            → 19919456848 字节；nix-store -qR | wc -l → 1794
$ …-v2raya-2.5.16/bin/v2rayA --version        → 2.5.16
$ …-v2raya-2.5.16/bin/v2raya_core version     → V2RAYA_CORE 2.5.16 (based on xray-core 26.10.31)
$ grep ExecStart <闭包>/etc/systemd/system/v2raya.service → …-v2raya-2.5.16/bin/v2rayA --log-disable-timestamp
$ grep -E "replace|V2RAYA_BUILD_OK" /root/hashloop.log
   replace sha256-BBBB…A= -> sha256-7HAmziWqrJ3uASgN/CCMdBHxBAOk6O30z3KJ3QCNMM8=     （yarn offlineCache）
   replace sha256-CCCC…A= -> sha256-PE36aAmvazZVsFCmkYfEQe05/pWiE4CiEgtVnVBqqEs=     （service vendorHash）
   V2RAYA_BUILD_OK
   （core vendorHash sha256-0jMl0unN… 在第一轮 hashloop 拿到）
工作区 flake.nix / flake.lock / packages/v2raya/default.nix / modules/services/v2raya.nix 与目标机构建源 md5 一致。
```
