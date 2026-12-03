# 07 — Caelestia 桌面与 v2rayA 配方、构建记录

- 日期：2026-11-28（#16）；2026-11-29 更新（#21、#25、#29）；2026-11-30 更新（#34）
- 执行：玄策（编程）
- 关联任务：#16 扩展 NixOS 配方构建 caelestia 桌面与 v2rayA（总卡 #14 的配方部分）；#21 v2raya 升级到官方 2.5.16（§6）；#25 桌面中文化 / Thunar 可读性 / fcitx5 + WowType（§11）；#34 旧世界兼容层 + 微信/QQ/WPS + telegram（§12）
- 机器：`ssh root@192.168.50.14`（龙芯 3A6000，已装好 NixOS 27.05，见 `02-build.md` / `03-install.md`）
- 配方依据：`06-caelestia-probe.md`（青岚的探测结论）+ Human 的 x86_64 NixOS 文档包（Yoga-14-ILL10-20261128.zip）
- 长命令全部在目标机的 tmux 会话里执行（Human 要求）

本文所有输出均为目标机实测摘录。复现入口见 §9。

> ⚠️ **照搬本配方前必读「显示器配置（必读）」一节（紧跟在结果一览之后）。** 配方把显示器模式**写死**在
> `nixos/dots/hypr-user.lua`（HDMI-A-1、2560x1440@144，#41 起；不稳时退 @120），这是本机那台小米 2560×1440 显示器的值。你的显示器、
> 你的视频接口很可能不同——不改这一行，轻则那一行不生效，重则黑屏/显示器报「无信号」「超范围」。改法、查法、
> 黑屏后的三种恢复方法都在那一节里。

## 0. 结果一览

| 项目 | 结果 |
|---|---|
| NixOS / nixpkgs | `27.05.20261127.6aa9dfb (Axolotl)`，nixpkgs `loongson-community/nixpkgs` loong-master 锁定 `6aa9dfb5ba1a3e8fb95f0efe20a7db5674c07792`（与基础系统同一提交）；home-manager 锁定 `5f5abf5eb8de62d954232f3797b5bf4505656b91` |
| **新系统闭包 store path** | **#34 后（#29 内容 + 旧世界兼容内核模块 la_ow_syscall，部署用这个）：`/nix/store/sdl8017sa1pi685bxj4y65n6z3bdrasj-nixos-system-loongarch64-27.05.20261127.6aa9dfb`**；#29（显示器固化）：`/nix/store/3yqyj5f3qxw9hacdi0pn93kaww8j7k11-…`；#25（中文化 + Thunar 可读 + fcitx5/WowType）：`/nix/store/j77fcska492zibzffs60dy4yhdq756bn-…`；#21（v2raya 2.5.16）：`/nix/store/i1smfjlwx0mpnabamalf0x3wyywgndss-…`；#16 原版（v2raya 2.2.7.5）：`/nix/store/ws4jfvci6fsj7181hp7x8k8rwxccsa82-…`（二者名字后缀相同，均已不是最新） |
| 构建命令 | tmux 里：`nix build . --out-link /root/result-desktop --print-build-logs --max-jobs 3 --cores 3 --keep-going --option substituters "https://cache.nix4loong.cn https://mirrors.nju.edu.cn/nix4loong/store"`（客户端环境先 export 代理） |
| 构建结果 | #16：`BUILD_EXIT=0`，BUILD_END 2026-11-28T14:39:00Z；#21 增量重建：`BUILD_EXIT=0`，BUILD_END 2026-11-28T15:25:32Z；#25 增量重建：`BUILD_EXIT=0`，BUILD_END 2026-11-29T10:32:59Z；#29 增量重建：`BUILD_EXIT=0`，BUILD_END 2026-11-29T13:01:28Z；#34：`BUILD_EXIT=0`，2026-11-30T03:34:31Z；五次 `nix flake check` 都 `all checks passed!` |
| 闭包规模 | #34 后 1803 个 store path，NAR 合计 20,024,566,264 字节（比 #29 只多内核模块与模块树）；#25 后 1802 个 store path，NAR 合计 20,016,014,736 字节（约 20.0 GB）；与 #17 已部署闭包逐名对比只多了 8 类路径（wowtype、adw-gtk3-dark-compat、gnome-themes-extra、fcitx5-profile、HM 的 gtk settings.ini/gtkrc、wowtype-config 的 python 环境），firefox 包装器与 glibc-locales 同名换路径 |
| 内核 / initrd | `linux-7.3.6/vmlinuz.efi` 23.7 MB + initrd 26.2 MB ≈ 50 MB/代（ESP 2 GiB 足够） |
| 桌面组件版本 | hyprland 0.57.2、quickshell 0.3.2、caelestia-shell 1.0.0（vendor rev 77a7e1e7）、caelestia-cli（rev ea4cc5e2）、m3shapes 1.0.0（rev 32ad9ce）、qtengine 0.2.4、xdg-desktop-portal-hyprland 1.5.0、greetd 0.10.3 + cage 0.3.1 + foot 1.28.0 + tuigreet 0.11.2（打补丁）、fcitx5 5.1.23 + fcitx5-chinese-addons + **WowType 0.7.14（#25）**、firefox 161.0 **+ 官方 zh-CN 语言包（#25）**、Qt 6.12.0 |
| 国产应用 / 旧世界兼容（#34） | 内核模块 `la_ow_syscall`（AOSC，kmodigest 签名，`boot.extraModulePackages` + `boot.kernelModules`）进主系统；`liblol` 用户空间 + 微信 / QQ / WPS（官方 LoongArch64 包重打包，ELF 改由 liblol 加载器启动）+ telegram-desktop（clang 21.1.8 构建）进 `loongarch64-heavy` 变体；六款逐个 EXIT=0，微信 / QQ / WPS / telegram 均在目标机真实运行到登录 / 欢迎界面（§12） |
| 语言 / 主题（#25） | `locale.conf`：LANG=LC_CTYPE=LC_MESSAGES=LC_TIME=zh_CN.UTF-8，会话 `LANGUAGE=zh_CN:zh`；GTK 主题名 `adw-gtk3-dark` 由 `adw-gtk3-dark-compat`（= Adwaita-dark）提供，home-manager 写 `gtk-3.0/settings.ini`；fcitx5 默认输入法列表 keyboard-us / pinyin / wowtype，默认拼音 |
| v2rayA | **v2raya 2.5.16（官方最新 release，2026-11-18）+ 自带 v2raya_core 2.5.16（based on xray-core 26.10.31）+ v2raya-assets（geoip.dat / geosite.dat）**，由本仓库 `packages/v2raya` 从官方源码构建、`upstreamV2raya` overlay 接入 `services.v2raya` 模块（#21，§6）。#16 原版用 nixpkgs 2.2.7.5 + 外部 v2ray-core 5.49.0，已被替换 |
| 工具链 | gcc 16.2.0 / clang+llvm 21.1.8 / go 1.27.4 / rustc 1.99.1（全部进 `environment.systemPackages`） |
| 已启用的服务（闭包内核实） | graphical.target: greetd；multi-user.target: sshd、dhcpcd、v2raya、docker、avahi-daemon、home-manager-user |
| 用户层（home-manager） | `caelestia`、`caelestia-shell`、`firefox`（noGtkIm 包装）、`xrdb` 进 `~/.nix-profile/bin`；`~/.config/caelestia/{hypr-user.lua,hypr-vars.lua}` 托管链接；activation 含 `installCaelestiaDots`（dots 源 `caelestia-dots/caelestia@66125ba4` 在闭包里） |
| greetd 配置（避坑 #47 核实） | `greetd.toml` 的 `command` 是单行：`cage -s -- foot -F -f 'monospace:size=14' -- tuigreet --time --asterisks --cmd start-hyprland`；`start-hyprland` 由 `programs.hyprland.withUWSM = true` 提供 |
| 密码 | `users-groups.json` 含 user 条目；哈希即 `modules/users.nix` 的值（`nix eval` 核对）；明文未出现在任何文件 |
| SSH | `PasswordAuthentication no`、`PermitRootLogin prohibit-password`（闭包内 sshd_config 核实） |
| 评估验证 | 默认闭包不含 thunderbird/krita/telegram（0 条路径）；`loongarch64-heavy` 变体含 8 条；#21 后闭包不含 v2raya-2.2.7.5 / v2ray-core-5.49.0 |

## 显示器配置（必读）——照搬配方前先改这一行

**为什么单列一节**：Human 明确要求「公开到 GitHub 的文档和原码要详细提醒用户：完全套用要担心显示器不亮」。
Hyprland 的显示器模式是配方的一部分；本仓库为了「始终以原生最高分辨率运行」把它写死了（#29），而不是交给
`preferred` 自动选择。写死的值只对本机那台显示器正确。

### 这一行在哪

```
nixos/dots/hypr-user.lua
└── hl.monitor({ output = "HDMI-A-1", mode = "2560x1440@144", position = "auto", scale = 1 })   # #41：144Hz；不稳退 @120（见下）
```

它由 home-manager 托管成 `~/.config/caelestia/hypr-user.lua`（只读链接），在 Caelestia dots 的 `hyprland.lua` 里
**最后加载**，优先级高于 dots 默认的 `mode = "preferred"`。没有写到的输出名仍走 dots 默认（跟随显示器首选模式）。
改完要 `sudo nixos-rebuild test --flake /root/nixos#loongarch64` 才会生效（会话内 `hyprctl reload` 也可）。

### 第一步：查你自己的值（二选一）

1. 已经进了桌面：`hyprctl monitors` → 看 `Monitor` 名（如 `DP-1`、`HDMI-A-1`）、`currentMode`（如 `1920x1080@60.00`）、
   `availableModes`（所有可用模式，带 `(preferred)` 的是 EDID 首选）。
2. 还没进桌面 / 黑屏：在 TTY 或 SSH 里解 EDID（与架构无关）：
   ```bash
   cat /sys/class/drm/card*-*/status          # 找 "connected" 的那个（card1-HDMI-A-1 之类）
   nix shell nixpkgs#edid-decode -c edid-decode /sys/class/drm/card1-HDMI-A-1/edid | grep -E "Display Product Name|DTD"
   #  DTD 1 就是首选时序，例如 "DTD 1:  2560x1440   59.950550 Hz"  → mode 写 "2560x1440@59.95"
   ```

### 第二步：改这一行

把 `output` 改成你的输出名，`mode` 改成你的首选时序（分辨率@刷新率），HiDPI 屏按需改 `scale`（1.5 / 2）。
想先不重启试一下值对不对，可以在桌面里直接下命令（不写配置、重启即失效）：

```bash
hyprctl keyword monitor "HDMI-A-1,1920x1080@60,auto,1"   # 立即切换；显示器不接受就说明值不对
hyprctl keyword monitor ",preferred,auto,1"              # 恢复为自动
```

### 写错了会怎样（实测与现象）

- 模式显示器不支持：显示器黑屏或 OSD 报「无信号 / 超出范围 / Out of Range」；Hyprland 日志
  （`$XDG_RUNTIME_DIR/hypr/<签名>/hyprland.log`）里有 `Modesetting … ` 失败或 `invalid mode` 一类记录。
- 输出名写错（例如你的屏在 DP-1 却写了 HDMI-A-1）：这一行匹配不到任何输出，**不报错也不生效**，该屏按 dots 默认
  `preferred` 点亮——这是相对安全的一种错。
- 刷新率写高了（例如 60 Hz 的屏写 @144）：多数显示器直接拒绝，等同第一种。

### 黑屏后的三种恢复方法（按省事程度排序）

1. **切 TTY**：`Ctrl+Alt+F2`～`F6` 任一，登录后执行 `hyprctl keyword monitor ",preferred,auto,1"`（需要
   `HYPRLAND_INSTANCE_SIGNATURE`，没有就 `export HYPRLAND_INSTANCE_SIGNATURE=$(ls $XDG_RUNTIME_DIR/hypr | tail -1)`）；
   然后回到 TTY1（`Ctrl+Alt+F1`）看是否点亮。
2. **回滚代次**：`sudo nixos-rebuild switch --rollback`（改配置前先 `nixos-rebuild list-generations | tail -1` 记下当前代次）；
   开机时 systemd-boot 菜单也能选上一代。
3. **直接去掉这一行**：编辑 `nixos/dots/hypr-user.lua` 删掉 `hl.monitor({...})` 整段再 rebuild——dots 默认的 `preferred`
   对任何显示器都是安全值。应急时也可以先把 `~/.config/caelestia/hypr-user.lua` 这个只读链接换成一份不含该行的普通文件
   （`rm` 掉链接再写文件，不影响 store），下一次 rebuild 会重新托管。

### 本机的实测数据（2026-11-29，#29）

- EDID：厂商 `XMI`、型号 10161、`Display Product Name: 'Mi Monitor'`，范围 48–144 Hz V、71–214 kHz H、最大点时钟 600 MHz。
- 首选时序：`DTD 1: 2560x1440 59.950550 Hz`；内核 DRM 枚举出的 2560x1440 模式：59.95（preferred）/ 99.95 / 120.00 / 143.98 Hz；
  更高分辨率没有——**2560×1440 就是这台显示器的原生最高分辨率**。
- 当前运行：Hyprland 日志 `Modesetting HDMI-A-1 with 2560x1440@59.95Hz`；grim 截图为 2560×1440。
- #29 时固化的是 59.95（首选时序）；**#41（2026-11-30）起默认改为 `@144`**，实测与回退见下节「高刷（144Hz）」。

#### 高刷（144Hz，#41）

- 配方：`nixos/dots/hypr-user.lua` 的 `mode = "2560x1440@144"`（Hyprland 取最接近的 143.98Hz 档）。
- 实测（目标机，heavy 变体 test 切换 + `hyprctl reload` 后）：`hyprctl monitors` → `2560x1440@143.98100 at 0x0`（Xiaomi Mi Monitor，scale 1）；
  `glxgears -fullscreen -geometry 2560x1440`（nixpkgs `mesa-demos`，经 XWayland）→ **144.27 / 143.997 / 143.998 FPS**（垂直同步锁在 144 档；
  59.95Hz 时只会是 ~60）；`glmark2 --size 2560x1440 -b build:use-vbo=false` → 1073 FPS（GL_RENDERER: AMD Radeon RX 560 / radeonsi ACO，GPU 余量充足）。
- 稳定性：切换后 10 分钟观察记录见 #41 Thread（hyprctl 刷新率、grim 截图、Hyprland 日志错误、内核 DRM 消息、客户端数）。
- **不同步 / 闪屏 / 黑屏时回退**：把 `@144` 改成 `@120`（EDID 还有 99.95 / 59.95 档）。HDMI 带宽是首要嫌疑：2560x1440@144 需要约 600 MHz 像素时钟，
  老线材（非 High Speed / 认证线）或转接头会在高刷下失同步；DP 线不存在这个问题。显示器 OSD 报"超出范围 / Out of Range"也是同一原因。
- **运行时切换的坑**：Hyprland 0.57.2 里 `hyprctl keyword monitor HDMI-A-1,2560x1440@144,0x0,1` 回 "unknown request" 且**不会被处理**
  （日志无任何 modeset 记录；同一方式改 `general:gaps_in` 却生效，所以不是 hyprctl 的问题），`hyprctl output` 只管假输出。要换模式必须改配置后
  `hyprctl reload`（HM 托管的 `~/.config/caelestia/hypr-user.lua` 是只读链接，改配方 → `nixos-rebuild test/switch` → reload）。
- 新配置用 `Hyprland --verify-config -c …/hyprland.lua` 离线校验：`config ok`（exit 0）。

#### 换卡后实测（RX580 / HDMI，2026-12-03，#67 收尾，R9）

- **硬件变化**：GPU 换成 Radeon RX 580 2048SP（Polaris 20）；显示器改接 **HDMI-A-1**（旧卡时期是 DP）。amdgpu 3.64 / DCE 11.2 初始化正常，Hyprland 用 radeonsi（非 llvmpipe）。
- **症状**：登录后**全黑屏**；但合成器、图层（caelestia-background/drawers）、quickshell 进程都正常，`grim` 截图却挂起——说明问题在显示链路而非渲染/配置。
- **根因**：配方 `mode = "2560x1440@120"`（#41 时代 DP 下的高刷值）。换到 HDMI 后该模式超出链路能力 → 物理黑屏（`hyprctl monitors` 显示 119.998Hz 但屏无信号）。
- **当时处置**：改成 `mode = "2560x1440@59.95"` → 重启后 `hyprctl monitors` = 59.951Hz、`grim` 截图正常（caelestia 壁纸+dock+通知）；同时为台式机加了 greetd 自动登录（`modules/desktop/autologin.nix`，只在 `nixosConfigurations.loongarch64` 启用）。
- **2026-12-03 晚（Human 决定自测高刷）**：配方改回 `@120`（commit `b053d16`），`nixos-rebuild switch` 已生效（home-manager 激活的 `~/.config/caelestia/hypr-user.lua` 指向 store 里含 `@120` 的版本）；**重启或注销重登后生效**。
- **回退（一条命令）**：把 `nixos/dots/hypr-user.lua` 的 `@120` 改回 `@59.95`，执行
  `nixos-rebuild switch --flake /root/nixos#loongarch64`，然后重启/重登；桌面上的 59.95 备份文件是 `/root/hypr-user.59.95.bak`。
  也可 `git revert b053d16` 后 rebuild。
- **判断标准**：若重启后黑屏 = HDMI 链路吃不住 120Hz（这台的实测结论），保持 59.95 或改用 DP；若正常显示，`hyprctl monitors` 应为 119.998Hz、`grim` 能出图。

## 1. 配方结构

在基础系统（`02-build.md` 的 8 个文件）之上，`nixos/` 扩展为：

```
nixos/
├── flake.nix                      + home-manager 输入；vendor 三包的 callPackage 与 shell↔cli 解环；三个 overlay：loongarchFixes（cpptrace 关单测）/ chinaNetworkFixes（prefetch-yarn-deps 走代理）/ upstreamV2raya（#21）
│                                  outputs: default(系统闭包) / loongarch64-heavy / heavy-apps / caelestia-shell / caelestia-cli / m3shapes / 安装工具 / checks
├── flake.lock                     + home-manager 节点（nixpkgs 节点不变：rev 6aa9dfb5…）
├── configuration.nix              + kernel / desktop/* / services/v2raya / home-manager 模块（不含 heavy-apps）
├── hardware-configuration.nix     + hardware.graphics.enable + enableRedistributableFirmware（AMD RX 460 需要）
├── modules/kernel.nix             linuxPackages_latest（7.3.6）+ gcc/gdb/cmake/ninja/pkg-config/clang/llvm/go/rustc/cargo；#34：加载 la_ow_syscall 内核模块
├── modules/desktop/hyprland.nix   programs.hyprland、greetd→cage→foot→tuigreet（含龙芯补丁包装）、xdg-desktop-portal、
│                                  polkit、gnome-keyring、libinput、udisks2/gvfs/tumbler、thunar、dconf、qt.enable、
│                                  QT_QPA_PLATFORMTHEME=qtengine、upower、avahi、samba-wsdd、gpu-screen-recorder、docker（nix-ld 龙芯不可构建，未启用）
├── modules/desktop/audio.nix      PipeWire + rtkit + wireplumber（不开全局 jack）
├── modules/desktop/fonts.nix      noto（含 CJK/emoji）、Nerd Font、material-symbols、rubik、文泉驿；fontconfig 默认
├── modules/desktop/input.nix      fcitx5 + 中文插件 + catppuccin 主题；GTK/QT/SDL/XMODIFIERS 环境变量
├── modules/desktop/apps.nix       应用清单（见 §4；只含龙芯实测可构建项）
├── modules/desktop/heavy-apps.nix 可选（不在默认配置）：thunderbird / krita / telegram-desktop → 单独 flake 输出 loongarch64-heavy / heavy-apps
├── modules/services/v2raya.nix    services.v2raya.enable（package = pkgs.v2raya → 经 overlay 为 2.5.16 自带核心），防火墙放行 2017（Web 界面）
├── modules/home.nix               home-manager：programs.caelestia（不托管 settings）、dots 两文件覆写（hypr-user.lua 含写死的显示器模式，见「显示器配置（必读）」）、fcitx5 图标兜底、
│                                  hyprland-session.target、dots 本体「不存在才复制」的 activation
├── modules/users.nix              user / root：公钥、密码哈希（Human 指定值）、组（wheel/video/input/docker）、fish
├── packages/v2raya/default.nix            #21：v2raya 2.5.16 + v2raya_core 2.5.16，从官方 v2rayA/v2rayA 源码构建（AGPL-3.0 / MPL-2.0）
├── packages/wowtype/default.nix            #25：WowType 0.7.14（vendor 上游 nix/package.nix，src 换 fetchFromGitHub tag）
├── packages/firefox-zh-cn/default.nix      #25：Firefox 包装层追加官方 zh-CN 语言包 + intl.locale.requested 默认值
├── packages/adw-gtk3-dark-compat/default.nix  #25：名为 adw-gtk3-dark 的主题 = Adwaita-dark（gnome-themes-extra）的符号链接
├── packages/la-ow-syscall/default.nix    #34：AOSC 的旧世界系统调用兼容内核模块（针对 linuxPackages_latest，kmodigest 签名）
├── packages/liblol/default.nix            #34：AOSC liblol 用户空间预加载库（旧世界 ABI 符号版本兼容）
├── packages/{qq,wechat,wps-office}/default.nix  #34：官方 LoongArch64 包重打包，ELF 改由 liblol 加载器启动（heavy 变体）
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

## 11. 桌面中文化、Thunar 深色可读性、fcitx5 拼音 + WowType（#25，2026-11-29）

Human 反馈三件事：界面仍是英文；深色模式下 Thunar 文字与背景分不清；输入法要默认能用拼音并集成 WowType
（https://github.com/Gloridust/WowType）。三项都先在真机取了证再改配方，改完再在真机验证（下文每小节末尾）。

### 11.1 中文化：根因是 LC_MESSAGES，不是字体或 locale 没装

- 真机取证：会话进程环境 `LANG=zh_CN.UTF-8` 但 **`LC_MESSAGES=en_US.UTF-8`**——这是 #16 时我为了「程序提示用英文」
  单独设的，而 LC_MESSAGES 恰恰决定应用界面语言，于是 Thunar / Kate / Okular / Gwenview 全部英文。
  这些应用的 zh_CN 翻译文件本来就在闭包里（thunar.mo、kate.qm、okular、gwenview、fcitx5 配置工具 .mo 均核实存在）。
- 改动（`configuration.nix`）：`i18n.extraLocaleSettings` 的 LC_MESSAGES / LC_CTYPE / LC_TIME 全部 zh_CN.UTF-8；
  `i18n.supportedLocales` 显式列为 C.UTF-8 / en_US.UTF-8 / zh_CN.UTF-8（默认 all 会编全部 locale，没必要）；
  会话变量 `LANGUAGE=zh_CN:zh`（GNU gettext 系额外看它）。闭包内 `etc/locale.conf` 实取：`LANG=zh_CN.UTF-8`、
  `LC_MESSAGES=zh_CN.UTF-8`、`LC_TIME=zh_CN.UTF-8`。
- Firefox 单独处理：nixpkgs 源码构建的 firefox **不带任何语言包**（`distribution/extensions` 为空，loong-master 也没有
  `firefox-ui-translations`），界面不会随 locale 变。做法：`packages/firefox-zh-cn`——Mozilla 发布页上与
  `firefox-unwrapped.version` 同版本（161.0）的官方 `langpack-zh-CN` xpi 放进**包装层**的
  `lib/firefox/distribution/extensions/`（Firefox 启动时识别的全局扩展目录，xpi 与架构无关、Mozilla 已签名），
  并用包装器的 `extraPrefs` 写 `pref("intl.locale.requested", "zh-CN")`。两个踩过的坑：
  ① 对 `firefox-unwrapped` 做 overrideAttrs 会触发 Firefox **从源码重编译**（龙芯上数小时）——语言包只是个 xpi，
  必须在秒级的包装层做；② 这个包装器是 `buildCommand` 式派生项，`postInstall` 写了也不执行（与 §5.3 runCommand 同一个坑），
  要接在 `buildCommand` 后面；③ 语言包装好后 Firefox 并不会自动跟随系统 locale（真机 LANG=zh_CN 下仍英文，新 profile、
  第二次启动都试过），必须给 `intl.locale.requested`，所以用非锁定的 `pref()` 给默认值，用户仍可在「设置 → 语言」里改。
  xpi 哈希：`sha256-2r/oGz91LqGrc6DBnlXYLVkO1GsppHMokfFcw+b2AhA=`（目标机 `nix-prefetch-url` 实算）。
- 未做、说明：Caelestia shell 自身的界面文案、greetd/tuigreet 登录器没有中文（上游未提供翻译）；控制台/系统消息
  （systemctl 输出等）会随 LC_MESSAGES 变成中文。

### 11.2 Thunar 深色可读性：根因是 GTK 根本没拿到主题名

- 真机取证：dconf 里 Caelestia 写的 `gtk-theme='adw-gtk3-dark'`、`color-scheme='prefer-dark'`；Caelestia 写的
  `~/.config/gtk-3.0/{gtk.css,thunar.css}` 把 `.thunar.background` 刷成 `#0a0f0f`。但会话里**没有 xsettings 守护进程、
  也没有 `gtk-3.0/settings.ini`**，GTK3 不读 dconf，于是回退到内置浅色 `Default` 主题（系统 `share/themes/` 为空，
  GTK3 自带目录只有 Default / Emacs），黑字压在深色背景上 → 侧栏、文件名不可读（`docs/images/25-thunar-dark-before.png`）。
  adw-gtk3 本体在龙芯不可构建（dart-sass），所以不只是「名字没传到」，连主题都不存在。
- 改动：① `packages/adw-gtk3-dark-compat`：把 gnome-themes-extra（纯数据包，龙芯直接命中缓存）自带的 **Adwaita-dark**
  以 `adw-gtk3-dark` 的名字链接出来，让 Caelestia 写的主题名解析到一个真实的深色主题，不改 Caelestia CLI 的行为；
  ② `modules/home.nix` 用 home-manager 的 gtk 模块写 `gtk-3.0/settings.ini`（`gtk-theme-name=adw-gtk3-dark`、
  `gtk-icon-theme-name=Papirus`、`gtk-application-prefer-dark-theme=true`），GTK4 同步声明 prefer-dark。
  闭包里 `home-manager-files/.config/gtk-3.0/settings.ini` 实取含这三项。
- 真机验证：私有 D-Bus + 临时 `XDG_CONFIG_HOME`（不碰用户现有实例和配置）起 Thunar，带上部署后会有的
  settings.ini + Caelestia css + 兼容主题 + zh_CN 环境，grim 截图 `docs/images/25-thunar-dark-after-zh.png`：
  菜单「文件(F) 编辑(E) 视图(V) 转到(G) 书签(B) 帮助(H)」、侧栏「位置/计算机/最近/回收站/设备/网络」、状态栏
  「7 个文件夹 | 3 个文件: 10.4 kB (10,659 字节) | 可用空间: 185.3 GiB」全部为浅色字、清晰可读，且是中文。
  KDE 应用同样验证：`LANG=zh_CN.UTF-8 kate --help` → 「用法：kate [选项] [URL...] Kate - 多功能文本编辑器」。

### 11.3 fcitx5：默认拼音 + WowType（官方源码构建）

- 真机取证：`~/.config/fcitx5/profile` 只有 keyboard-us 一项，拼音根本没加进输入法列表（fcitx5-chinese-addons 在闭包里，
  但要进 profile 才可用）。
- 改动（`modules/home.nix`）：`setupFcitx5Profile` 激活步骤写默认 profile——keyboard-us / pinyin / wowtype，`DefaultIM=pinyin`。
  规则：profile 不存在 → 写入；存在但只是 fcitx5 自动生成的「仅 keyboard-us」原样 → 备份成 `profile.bak.<时间戳>` 后替换；
  用户已自己加过别的输入法 → 不动（日志提示）。文件是可写普通文件，不做成只读链接（fcitx5 会写回它，与避坑 #26 同类）。
  目标机当前 profile 实测 `items=1 keyboard-us=1 pinyin=0 wowtype=0`，属于「原样」，部署时会被替换并留备份。
- WowType：上游仓库自带 `nix/package.nix`（与 tag v0.7.14 = GitHub API 实取的最新 release 逐字节一致），平台无关；
  它的 flake.nix 把 systems 写死为 x86_64 / aarch64-linux，所以不能直接引用，vendor 到 `packages/wowtype`。
  改动仅三处：源码换成 `fetchFromGitHub` 固定 tag（narHash `sha256-XARDMPlHIcGguuZ2yMhTyvrvX+3Rq+/pCj1c5RCFKw4=`，目标机实算）、
  仓库内文件引用改成 `${src}/…`、以及显式传 `-DWOWTYPE_CORE_LIB`（上游 CMakeLists 用 `${CMAKE_CURRENT_SOURCE_DIR}/../target/release/libwowtype_core.a`
  推导 Rust 静态库位置，源码在只读 store 里时落空）。词库包沿用上游钉的 `wowtype-data-rime-ice-2026.11.11.8`
  （`sha256-uF18Z955bV8tjfrNdc6m4tbVPDNSqi6ZC5qqSnEFVkA=`）。版本号仍从 `${src}/core/Cargo.toml` 读并断言等于钉的 0.7.14。
  坑：`$PWD` 写进 `cmakeFlags` 会被当成字面量传给 cmake，要在 preConfigure 里用 shell 追加到 `cmakeFlagsArray`；
  nixpkgs 的 cmake 钩子固定 `mkdir build && cd build`，所以 postInstall 里上游写的 `../target/release`、`../README.md` 是对的，不要改。
  引擎接入：`i18n.inputMethod.fcitx5.addons` 加 wowtype（包内 `lib/fcitx5/libwowtype.so`、`share/fcitx5/addon/wowtype.conf`、
  `share/fcitx5/inputmethod/wowtype.conf`，输入法唯一名 `wowtype`）；设置程序 `wowtype-config`（GTK4 + PyGObject）进系统环境。
- 真机验证：
  - 构建产物自检：`wowtype-check` → 7 项通过、1 项警告（用户词库未配置，预期）、0 失败；`wowtype-show nihao` 第一候选「你好」；
    `wowtype-config --self-test` ok；`wowtype-sync status` 输出 JSON。
  - **端到端按键测试**（上游 `fcitx5-addon/test/key_harness.cpp`，用 `-DWOWTYPE_BUILD_TESTS=ON` 单独编出 harness，
    起一个私有的、无界面的真实 fcitx5 5.1.23 实例加载引擎，发真实按键事件）：干净环境 + 私有会话总线 + 完整 PATH 下
    **478 项通过、0 失败、6 项跳过（exit 0）**。通过的用例包括 `nihao 空格 -> 你好`、按反纠错 `zhognguo -> 中国`、
    以词定字、数字/标点原样、emoji 推荐、表情面板；跳过的是语音/互译/跨设备粘贴（需要模型、python3、第二台设备）。
    两次环境踩坑记录：`env -i PATH=/usr/bin:/bin` 在 NixOS 上没有 `cat`（coreutils 在 `/run/current-system/sw/bin`），
    harness 自建的假 wl-copy 写不出文件；不带会话总线时语音浮条类用例被跳过。
- Firefox 真机验证：`docs/images/25-firefox-zh.png`（新 profile、不带 user.js、仅靠包装层配置）——「设置 / 账户与同步 /
  主页与启动 / 隐私与安全 / 密码与自动填写 / 外观 / 下载 / 标签页与浏览 / 语言 / 备份 / 导入浏览器数据」全部中文。

### 11.4 给部署卡（#26）的交接

- 部署闭包：**`/nix/store/j77fcska492zibzffs60dy4yhdq756bn-nixos-system-loongarch64-27.05.20261127.6aa9dfb`**（`/root/result-desktop` 已指向它）。
  与 #17 已部署的闭包逐名对比只多 8 类路径（wowtype、adw-gtk3-dark-compat、gnome-themes-extra、fcitx5-profile、
  HM 的 gtk settings.ini / gtkrc、wowtype-config 的 python 环境）；内核仍 7.3.6，v2raya 仍 2.5.16。
- 切代后需要**重新登录**（或重启）才会生效的三样：locale 环境变量（PAM 注入）、GTK settings.ini（home-manager 激活写的是
  `~/.config/gtk-3.0/settings.ini`，已运行的 GTK 应用要重启）、fcitx5（激活会替换 profile，需 `fcitx5 -r` 或重新登录）。
- 验证清单（三项）：
  1. 中文显示：`echo $LANG $LC_MESSAGES` 均为 zh_CN.UTF-8；打开 Thunar / Kate 菜单为中文；Firefox 界面为中文
     （若用户曾在「设置 → 语言」里改过，以用户设置为准）。
  2. Thunar 可读：打开 Thunar，侧栏「位置/设备/网络」文字与文件名浅色、在深色背景上清晰；对照 `docs/images/25-thunar-dark-after-zh.png`。
  3. fcitx5 打字：`fcitx5-remote -n` 在中文状态返回 `pinyin` 或 `wowtype`；任意可输入处按 Ctrl+空格切到拼音打「nihao」出「你好」；
     在输入法列表里切到 WowType 打「zhognguo」（故意按反）出「中国」；`wowtype-config` 能打开设置界面。
- 注意：激活会把当前「仅 keyboard-us」的 fcitx5 profile 替换成默认列表并在同目录留 `profile.bak.<时间戳>`。

## 12. 旧世界 ABI 兼容层与国产应用落地、telegram 入 heavy（#34，2026-11-30）

背景见 `docs/11-app-research.md`（#30）：微信 / QQ / WPS 的官方龙芯包是"旧世界"ABI，在新世界系统上直接运行报
`GLIBC_2.27 not found`；AOSC-OS 的 liblol（内核模块 la_ow_syscall + 用户空间预加载库）是解法。Human 四项拍板
（2026-11-30）：① 批准加载 la_ow_syscall；② WPS 用 365 官方版；③ telegram 纳入 heavy-apps；④ deepseek-harness-desktop 立项（#35）。

### 12.1 放置决定

- **内核模块进主系统**（`modules/kernel.nix`：`boot.extraModulePackages = [ la-ow-syscall ]`、`boot.kernelModules = [ "la_ow_syscall" ]`）：
  它是三款应用运行的前提，必须随启动加载；体积极小（一个 .ko）。
- **三款应用进 heavy 变体**（`modules/desktop/heavy-apps.nix`）：都是 unfree 的官方闭源二进制重打包，主系统闭包保持"全部自由软件 + 体积最小"；
  三款不需要本地编译，不增加 heavy 变体的编译时间（那里真正耗时的是 thunderbird / krita / telegram）。
- **deepseek-harness-desktop 接入位**：flake.nix `specialArgs.dsh-desktop = null`，heavy-apps 模块 `lib.optionals (dsh-desktop != null)`——#35 打包完成后把包传进来即自动装上。
  **#35 一手核实后的更正（2026-11-30）**：dsh-tauri 仓库的 WebView 运行时是 **Electron**（`tauri-runtime-electron` 子模块 + `electron-rs`，
  默认 Electron 44.7.0；README 原文"旧 WebView2、WKWebView 和 WebKitGTK 兼容实现未迁移"），Electron 官方与 AOSC 都没有 loongarch64 版本，
  所以它在龙芯上**短期不可行**——#30 里"需自研闭包、工具链可得"的分级是误判（见 docs/11 §3.5 的更正）。接入位保留：上游若让运行时可选
  （wry/WebKitGTK）或龙芯出现 Electron 后即可用。替代路线：DSH 本体是 Node、龙芯原生可跑，用 Firefox app 模式做桌面启动器打开 DSH Web GUI。

### 12.2 内核模块：三个实测才走通的坑

1. NixOS 的模块聚合器（nixpkgs `pkgs/os-specific/linux/kmod/aggregator.nix`）要求每个树外模块旁有 `<模块>.ko.cer`
   （签名摘要，装配 linux-7.3.6-modules 时 cat 拼成 modules.cer）。手工只装 .ko → `cat: extra/la_ow_syscall.ko.cer: No such file`。
2. 用 kbuild 的 `modules_install` 想让它签名生成 .cer → 走内核自带的 `sign-file`，而 nixpkgs 的 `kernel.dev` 里没有内核构建时的签名密钥 → 失败。
3. 正解：make 时带上 **`kernel.commonMakeFlags`**（内核那组工具链参数 + `cmd_sign=kmodigest`——nixpkgs 用这个工具替代 sign-file，
   做确定性签名、不需要密钥，对树外模块同样适用），再 `modules_install`。装出来在 `lib/modules/7.3.6/updates/`：
   `la_ow_syscall.ko.xz`（342,960 B）+ `la_ow_syscall.ko.cer`（260 B）。
   另：非结构化派生项里列表是空格拼接的字符串，`"${commonMakeFlags[@]}"` 会把整串当一个参数（gcc 报 "LD=…: linker input file not found"），要不加引号展开。
   还有：不能用 `kernel.makeFlags`（那是内核自己配合 O= 构建目录用的，拼进自定义 make 报 "empty variable name"）；
   这个 nixpkgs 的构建依赖属性叫 `kernel.moduleBuildDependencies`（不是 `moduleBuildInputs`）。

**实测（目标机，Human 已批准）**：
```
$ nixos-rebuild test --flake /root/nixos#loongarch64        → TEST_EXIT=0，切到 sdl8017sa…，is-system-running=running，sshd active
$ journalctl -u systemd-modules-load | grep la_ow          → Failed to find module 'la_ow_syscall'
$ insmod /run/current-system/kernel-modules/lib/modules/7.3.6/updates/la_ow_syscall.ko.xz   → rc=0
$ lsmod | grep la_ow                                       → la_ow_syscall  81920  1
$ dmesg | grep la_ow   → la_ow_syscall: loading out-of-tree module taints kernel.
                        la_ow_syscall module successfully initialized
$ cat /sys/module/la_ow_syscall/version                    → 0.1.1
```
"Failed to find module" 是 NixOS 既定行为：`modprobe` 只在**开机时的系统**（`/run/booted-system/kernel-modules`）的模块树里找，
新代次新加的树外模块要**重启后**才自动加载（`nixos-rebuild boot`/switch + 重启，由部署卡 #36 做）。本卡用 insmod 验证了模块本身
可用；内核 `CONFIG_MODULE_DECOMPRESS=y` 所以直接 insmod .xz 可以。内核没开 `CONFIG_MODULE_SIG_FORCE`，未强制签名。

### 12.3 三款应用怎么接 liblol

`packages/{wechat,qq,wps-office}` 在 **installCheck 阶段**对包内每个 ELF 做两件事：可执行文件把解释器改成 `${liblol}/preload/ld.so.1`
（这样应用自己拉起的子进程——QQ 是 Electron 多进程、微信有 WeChatAppEx、WPS 有 wpp/et/wpspdf——也走兼容加载器），所有动态库把
`${liblol}/preload` 放到 RUNPATH 最前（libc.so.6 等优先用 liblol 的副本，其余依赖仍由 autoPatchelf 设好的 nixpkgs 路径提供）。
为什么在 installCheck 阶段：autoPatchelf 在 postFixup 钩子里运行且会改写解释器，必须排在它之后；而 **`doInstallCheck = false` 时
installCheck 阶段整个被跳过**（第一轮改写块进了派生项却没执行，产物路径与接入前一字不差——靠这个发现的），要显式 `doInstallCheck = true`。

**运行实测（目标机，模块已 insmod，用户 Wayland 会话 + 私有 D-Bus）**：
- 微信 `wechat-4.1.13.29`（/nix/store/4mb3khky…）：进程存活、WeChatAppEx GPU 子进程拉起、无缺库、无 core dump；
  截图 `docs/images/34-wechat-login-loongarch64.png`——**登录二维码已拉到**（"扫码登录 / 仅传输文件"）。首屏约 10 秒内会先显示"网络连接已断开"，
  随后自动换成二维码（瞬态，不是故障）。域名解析在 liblol 加载器下实测正常（getent hosts / curl 200），不是 NSS 问题。
- QQ `qq-3.2.35-2026-11-03`（/nix/store/zxr5ysz4…）：5 个进程（Electron 浏览器 / GPU / 渲染 / 工具进程全部经 liblol 加载器），hotUpdate 模块工作；
  截图 `docs/images/34-qq-login-loongarch64.png`——**"手机QQ扫码登录"二维码**。本次测试带了 `--no-sandbox`；NixOS 上没有 setuid 的
  chrome-sandbox，Electron 默认走用户命名空间（本机 `user.max_user_namespaces=259930`），部署验证时若沙箱报错再决定是否固定加该参数。
- WPS `wpsoffice-12.1.2.25882.AK.preread.sw`（/nix/store/3zfr5fkf…，WPS 365 官方龙芯包）：9 个进程存活，**中文 EULA 对话框完整渲染**
  （截图 `docs/images/34-wps-eula-loongarch64.png`）。注意 WPS 自带的 Qt 只有 xcb 平台插件，必须能看到 `DISPLAY`（真实 Hyprland 会话里有
  `DISPLAY=:0` 走 XWayland）——没有 DISPLAY 时它在 `QGuiApplicationPrivate::createEventDispatcher` 段错误，我第一轮测试环境漏了 DISPLAY
  才撞上，不是包的问题。它的 fetch 还改成了断点续传循环（CDN 中途断流 `curl 18: end of response with N bytes missing`，整文件重试不可靠）。
- 三款共同的已知小问题：liblol 自带的是 Debian 版 glibc，找不到 NixOS 的 locale 数据（`Gtk-WARNING: Locale not supported by C library`，回退 C locale）
  和 fontconfig 对 `48-guessfamily.conf` 的几条告警；界面文字与渲染不受影响（截图为证），排序 / 日期格式可能偏英文——留给部署验证时判断是否要补 `LOCALE_ARCHIVE`。

### 12.4 telegram-desktop：GCC 连续三次崩溃 → 换 clang 构建成功

telegram-desktop 7.4.4 是 nixpkgs 源码构建（tg_owt、tde2e、tlottie 等 23 个派生项）。tlottie 的两个"渲染须在帧预算内完成"的计时类单测在龙芯上
失败（240 通过 / 2 失败，不是功能错误），用 overlay 关 `doCheck`。真正的麻烦是编 telegram-desktop-unwrapped（2530 个编译单元）时**编译器自己崩**：

| 轮次 | 工具链 | 崩溃位置（编译单元） | 编译器栈 / 阶段 |
|---|---|---|---|
| 1 | GCC 16.2.0（默认 stdenv） | 897/2530 `Telegram/gen/styles/style_giveaway.cpp:4714` | `internal compiler error: Segmentation fault`，`during RTL pass: cprop`，`pass_rtl_cprop::execute` |
| 2 | GCC 15.3.0（`override { stdenv = gcc15Stdenv }`） | 1494/2530 `calls/group/calls_group_menu.cpp:623`（`rpl::producer_base::start` 的深层模板） | `internal compiler error: Segmentation fault` |
| 3 | GCC 15.3.0 + `ulimit -s unlimited` | 1854/2530 `core/core_settings.h:183`（只是触发一条诊断信息） | `diagnostic_context::diagnostic_impl → internal_error → crash_signal ← ggc_set_mark ← gt_ggc_mx_lang_tree_node`：**打印诊断时的 GC 标记阶段** |

三轮各崩一处、位置互不相同、横跨两个 GCC 版本；第 3 轮在放开栈上限后顺利编过了前两处。这不像某个确定的编译器 bug（确定的 bug 会在同一文件、同一阶段复现），
更像**龙芯上编译器进程在持续高负载下的不稳定**：同一台机器上 #16 时 rustc 1.99.1 编 eza 偶发 SIGSEGV（重试即过）、tlottie 的计时类单测失败，是同一类现象。
可能的方向（留给后续卡）：① 用 `--keep-failed` 保留的构建现场对崩溃文件做**单文件隔离重编**——能稳定编过说明是并发 / 负载相关（可试 `--cores 1` 串行或限并发），
稳定复现说明是代码触发（可报 GCC 上游，预处理后的源文件就在现场）；② 换编译器后端；③ 排查机器本身（内存 / 内核 7.3.6 在长时间高负载下的稳定性，memtest 需要重启，归部署侧）。

**本卡的处理与结果**：flake.nix 里 telegram-desktop 的 unwrapped 改为 **clang 21.1.8 stdenv**（另一个后端；nixpkgs 的 clangStdenv 用 libstdc++，
与 gcc 编的依赖 ABI 兼容）+ `ulimit -s unlimited`，构建加 `--keep-failed`。第四轮（2026-11-30 01:48–03:26，1 小时 37 分，7 线程）
**2529/2530 全部编过、链接成功、`TG_EXIT=0`**，三次 GCC 崩溃点全部顺利通过，零编译器错误；产物 `/nix/store/ay5w78yi3zdyh1788pwrjl4akr7i7lmx-telegram-desktop-7.4.4`
（`bin/Telegram`）。用户会话启动实测：欢迎界面正常渲染（截图 `docs/images/34-telegram-welcome-loongarch64.png`，"Start Messaging / 使用简体中文继续"）。
这也是"龙芯上 GCC 在持续高负载下不稳定、而非 telegram 代码问题"的又一旁证（clang 同一份代码零崩溃）；单文件隔离复现与向 GCC 上游报 bug 仍是后续工作。
telegram 已随 heavy 变体一起进 `heavy-apps`（Human 拍板 ③）。

### 12.5 构建结果（#34）

| 项 | flake 输出 | 结果 | store path |
|---|---|---|---|
| 内核模块 | `.#la-ow-syscall` | EXIT=0（kmodigest 签名，`updates/la_ow_syscall.ko.xz` 342,960 B + `.ko.cer` 260 B，vermagic `7.3.6 SMP preempt mod_unload modversions LOONGARCH 64BIT`） | `/nix/store/8ayb4vnkld38pi1igr3rc912s8c6kmsb-la_ow_syscall-0.1.1-unstable-2026-03-09` |
| liblol | `.#liblol` | EXIT=0 | `/nix/store/vysqy8rx92amb290pki8h2pxi9b2blf0-liblol-0.1.11` |
| 微信 | `.#wechat-loongarch64` | EXIT=0；**真实运行到登录二维码** | `/nix/store/4mb3khky8bly6gpg08z9xfhgws97q60d-wechat-4.1.13.29` |
| QQ | `.#qq-loongarch64` | EXIT=0；**真实运行到扫码登录**（5 个 Electron 进程） | `/nix/store/zxr5ysz4y8bh5nh5pza160l23lbnx63x-qq-3.2.35-2026-11-03` |
| WPS | `.#wps-office-loongarch64` | EXIT=0；**真实运行到 EULA 对话框**（9 个进程） | `/nix/store/3zfr5fkfa21pxpffrmigqchmybdmb04b-wpsoffice-12.1.2.25882.AK.preread.sw` |
| 主系统（含模块配置） | `.`（默认输出） | `BUILD_EXIT=0`，`nix flake check` all checks passed；比 #29 闭包只多内核模块与模块树装配 | `/nix/store/sdl8017sa1pi685bxj4y65n6z3bdrasj-nixos-system-loongarch64-27.05.20261127.6aa9dfb` |
| heavy 变体 | `.#loongarch64-heavy` | 可评估；`environment.systemPackages` 评估含 thunderbird / krita / telegram-desktop / qq / wechat / wpsoffice 六款，主系统一款不含。**变体整体未构建**（thunderbird / krita 要本地编译数小时，不在本卡六款门槛内；telegram 与三款国产应用均已单独构建通过） | toplevel drv `x3hdkl42…`（评估） |
| telegram-desktop | `.#telegram-desktop` | **EXIT=0**（clang 21.1.8，2529/2530，`TG_EXIT=0` @ 2026-11-30T03:26:21Z）；**真实运行到欢迎界面** | `/nix/store/ay5w78yi3zdyh1788pwrjl4akr7i7lmx-telegram-desktop-7.4.4` |

实测记录（目标机）：
```
$ nixos-rebuild test --flake /root/nixos#loongarch64      → TEST_EXIT=0，is-system-running=running，sshd active
$ insmod /run/current-system/kernel-modules/lib/modules/7.3.6/updates/la_ow_syscall.ko.xz
$ lsmod | grep la_ow          → la_ow_syscall  81920  1 ；dmesg：la_ow_syscall module successfully initialized
$ 微信：alive=yes children=1 missing-libs=0，35 秒后截图为登录二维码
$ QQ：alive=yes procs=5（--no-sandbox），截图为"手机QQ扫码登录"
$ WPS：alive=yes procs=9（需 DISPLAY=:0 走 XWayland），截图为中文 EULA 对话框
```
截图：`docs/images/34-wechat-login-loongarch64.png`、`34-qq-login-loongarch64.png`、`34-wps-eula-loongarch64.png`、`34-telegram-welcome-loongarch64.png`。

六款逐个 `EXIT=0`：la-ow-syscall、liblol、qq、wechat、wps、telegram-desktop（卡面门槛全部满足）。最终主系统：`BUILD_EXIT=0`、`nix flake check` all checks passed，
闭包 1803 path / 20,024,566,264 字节，与 #29 闭包逐名对比只多 la_ow_syscall 与模块树装配。工作区与目标机构建源 md5 一致。
**部署注意**：模块要**重启后**才由 modprobe 自动加载（NixOS 的 modprobe 只在开机时系统的模块树里找）；切代后、重启前可先 `insmod …/updates/la_ow_syscall.ko.xz`。

## 13. deepseek-harness-desktop（dsh-tauri）可行性核实：短期不可行（#35，2026-11-30）

#30 把 dsh-tauri/deepseek-harness-desktop 评为"需自研闭包、工具链全部可得"，#35 认领后一手核实发现这是误判：它虽用 Tauri 2 的 API，
但 WebView 运行时是 **Electron**，不是系统 WebKitGTK。一手证据（均为 2026-11-30 读取上游仓库 v0.34.0 / hairyf 仓库 main）：

| 证据 | 内容 |
|---|---|
| `apps/desktop/README.md` | "桌面端以 Rust/Tauri API 和 `tauri-runtime-electron` 为宿主……旧 WebView2、WKWebView 和 WebKitGTK 兼容实现未迁移" |
| `apps/desktop/src-tauri/src/lib.rs` | 所有类型都是 `tauri_runtime_electron::ElectronRuntime`（AppHandle / WebviewWindow / Context），没有 wry 分支 |
| `apps/desktop/src-tauri/Cargo.toml` | 依赖 `tauri-runtime-electron`（git 子模块）+ `electron-rs`；`tauri = { default-features = false, … }`（不带 wry） |
| `.gitmodules` | `crates/tauri-runtime-electron` → github.com/hairyf/tauri-runtime-electron（内含整个 Electron 源码，递归克隆会拉几个 GB） |
| hairyf/tauri-runtime-electron README | "An experimental Tauri 2 runtime that runs windows and webviews in Electron instead of the system WebView"；"Build-time configuration prepares a private Electron distribution" |
| hairyf/electron-rs | "Acquire official Electron releases with SHA-256 verification"；`DEFAULT_VERSION = "44.7.0"` |
| Electron v44.7.0 release 资产 | 只有 linux-x64 / linux-arm64 / darwin / win32，**没有 loongarch64** |
| AOSC-OS 打包树（app-web） | 只有 chromium，没有 electron；AOSC-Dev 也没有 electron 相关仓库 |

结论：不先为龙芯做出一份 Electron（基于 chromium-loongarch64 的移植，社区无人做过），这个应用在龙芯上无法渲染任何窗口；webkitgtk_4_1 / cargo-tauri / pnpm
在龙芯可得这一事实对它**无意义**（它不用 WebKitGTK）。分级修正为 **短期不可行**（docs/11 §0 / §3.5 已由知微更正）。

替代与后续：
- **A（#39 交付）**：DSH 本体是 Node、龙芯原生可跑；用 Firefox 的应用模式（独立窗口、无地址栏）+ `.desktop` 做"DSH 桌面"启动器打开 DSH Web GUI；
  同时向 dsh-tauri 提 feature request：让运行时可选（wry / WebKitGTK），上游若接受则龙芯可打包。
- **B（待 Human 后续决定）**：龙芯 Electron 44 移植——自研闭包、周级工程、高风险。
- #34 留的 `dsh-desktop` 接入位（flake.nix `specialArgs.dsh-desktop`）保留，上游支持 wry 或龙芯出现 Electron 后可直接接。

## 14. DSH 原生绑定（node-addon-*）龙芯源码构建（#43，2026-11-30）

背景：#39 实测 DSH 本体在龙芯启动即死（`No usable native binding found for node-addon-require-builtin-linux-loong64-gnu`）。Human 拍板"通过补丁独立构建实现，成功后向上游提 PR"。

### 14.1 源码可得性（全部公开，无需逆向 / stub）

| 模块 | 源码 | 构建 | 发布形态 |
|---|---|---|---|
| `node-addon-require-builtin` / `node-addon-internal-loader` | [deepseek-ai/dsh-node-addon-require-builtin](https://github.com/deepseek-ai/dsh-node-addon-require-builtin)（MIT；`packages/native/src/*.cc` 47 个 C++ N-API 源文件 + `binding.gyp`） | `pnpm install && pnpm build:ts && NARB_PRODUCT=require-builtin NARB_BACKEND=napi pnpm build:native`（构建脚本原生认得 loong64，输出 `napi-v9-linux-loong64-gnu`） | 无 scope 的平台包 `node-addon-require-builtin-linux-{x64-gnu,x64-musl,arm64-gnu,…}`（`index.js` / `package.json(os,cpu,libc)` / `prebuilds.json` / `prebuilt/<平台>-napi-v9.node`），**没有 loong64** |
| `node-addon-system`（flock 插件 + Landlock 静态启动器）、`node-addon-landlock-run` | DSH 主仓库 `native/system/`（`packages/entry/src/{flock.c,main.c}`；`scripts/build.ts`，CI 矩阵 `scripts/github-matrix.mjs`） | `pnpm install --filter @deepseek-ai/node-addon-system-workspace... && pnpm build:ts && pnpm build:native`（Landlock 启动器要 `musl-gcc`；`--host-addon-only` 只编本机 glibc flock 插件） | `@deepseek-ai/node-addon-system-linux-{x64,arm64}`，没有 loong64 |

### 14.2 第一层：平台包缺失 → 按上游形态自建

克隆 → 构建（34 秒）→ `ld.d` 产物在 node 里直接加载（导出 `requireBuiltin / isAllowedInternalId / getBindingInfo`）→ 复制 `linux-x64-gnu` 平台包目录为 `linux-loong64-gnu`（改名、`cpu: ["loong64"]`、二进制名）→ 放进
`~/.local/lib/node_modules/@deepseek-ai/dsh/node_modules/`（loader 按"可选平台包名"require，无需改 DSH 本体）。做完这步 `dsh` 越过 "No usable native binding"，但报新错误：
`node-addon-require-builtin unsupported: Unsupported/no-context (unsupported linux architecture current-context reader)`。

### 14.3 第二层：真正的移植——按架构解码 Node 内部 getter 的机器码

插件的工作方式：用 `dlsym` 取 `v8::Isolate::GetCurrentContext` 读当前 Context → 从 embedder data 取 Realm 指针 → 取
`node::PrincipalRealm::builtin_module_require()`（按符号 `_ZNK4node14PrincipalRealm22builtin_module_requireEv`）→ **解码这个 getter 的机器码**得到 `builtin_module_require` 字段在 Realm 里的偏移 → 读出句柄。
x64 / arm64 各有一套解码器（`runtime_probe/getter_decoder.cc`），龙芯没有；`runtime_context`（调 GetCurrentContext）同样按架构分支。

nixpkgs nodejs 24.22.3（GCC 16.2，loongarch64）里该 getter 的真实形状（`objdump -d --disassemble=_ZNK4node14PrincipalRealm22builtin_module_requireEv`）：

```
addi.d $sp, $sp, -16        ; 帧记录（8 条指令 = 32 字节，超出 16 字节标准窗口，走"加宽窗口重试"）
st.d   $fp, $sp, 8
addi.d $fp, $sp, 16
ld.d   $fp, $sp, 8
ld.d   $a0, $a0, 512        ; ← 字段加载：return this->builtin_module_require_（偏移 512）
addi.d $sp, $sp, 16
or     $t2, $zero, $zero    ; 编译器留下的零化（无害）
ret                         ; jirl $zero, $ra, 0
```

补丁（`nixos/patches/dsh-node-addon-loongarch/`，9 文件 +158 行，`apply.py` 一键打到 a58d359 的源码树）：
- `runtime_context/linux_loong64.cc`：LoongArch64 LP64D 下 `v8::Local<Context>` 与 x64/arm64 一样直返 `$a0` → `ReadDirectCurrentV8Context("linux-loong64", …)`；
- `runtime_probe/getter_decoder.cc` 新增 `MatchLoongArchFieldGetter`：定长 4 字节指令逐条步进（同 AArch64 的走法），识别帧建立/恢复（`addi.d $sp/$fp`、`st.d/ld.d $fp|$ra`）、字段加载（`ld.d $a0,$a0,si12` 与 `ldptr.d`）、零化 move（`or`/`ori` 与 `$zero`）、`ret`；**其余指令一律 fail-closed**；偏移需通过 `IsPlausibleOffset`；
- `runtime_probe/linux_loong64.cc`：`DecodeGetterWithWideWindowRetry(getter, "linux-loong64", MatchLoongArchFieldGetter)`；
- `platform.cc` ×2 / `parser.h` / `helper.h` / `getter_decoder.h`：龙芯分支与声明；`native_types.cc`：`ArchName() → "loong64"`；
- `binding.gyp` + `scripts/build.ts`：源文件清单加两个新文件。
两个变体（require-builtin / internal-loader）均干净编译（`-Wall -Wextra` 无新告警）。

### 14.4 验证

- `dsh web --no-open --port 3080` 原生启动（systemd `--user` 监管），打印带 token 的登录链接，日志无任何 addon 错误；
- 启动器 `dsh-desktop` 改为：探测 3080 → 没起就拉起服务端 → 从 `$XDG_RUNTIME_DIR/dsh-web.log` 抓 `?token=` 链接 → 独立 Firefox 应用窗口打开 →
  **完整 DSH Web GUI（中文界面：新会话 / 插件 / 自动化任务 / 工作区）**，截图 `docs/images/43-dsh-native-loongarch64.png`（无 token 只到"连接到此 Host"页：`43-dsh-host-connect-page.png`）；
- 可复现：`nixos/patches/dsh-node-addon-loongarch/install.sh`（固定 sha 克隆 → 打补丁 → pnpm 9.15.9 构建 → 组装平台包 → 装入 DSH 的 node_modules），普通用户、干净缓存一次跑通，产出 `node-addon-require-builtin-linux-loong64-gnu-0.1.10.tgz`。

### 14.5 遗留与边界

- `node-addon-system`（被 `dsh-bash-sandbox` / `dsh-sandbox-local` / `dsh-session-persistence-{sqlite,jsonl}` 依赖；Web 启动不碰它，登录后用工具/会话持久化会碰到）：源码公开，已为龙芯建好平台包骨架 `native/system/packages/linux-loong64`；构建需 ① 稀疏检出时带上 `patches/`（根 lockfile 引用 `patches/@botiverse__oar@0.67.0.patch`）；② Landlock 静态启动器要 `musl-gcc`（nixpkgs 无 `musl-gcc` 属性，`pkgsMusl.stdenv.cc` 未命中缓存），首版可走 `--host-addon-only` 只编 glibc flock 插件。**拆为后续卡**。
- **从公开仓库部署的身份回填（2026-11-30 事故与修复）**：仓库按 #42 去标识化后 userName 是通用名 user、adminKeys 为空；我把这份副本 test 切换到目标机，
  所有账号 SSH 公钥登录当场被拒，只能物理重启回 Gen 5。恢复后新增 `nixos/scripts/apply-local-identity.sh`（从只放目标机的 identity.json 回填用户名/公钥/密码哈希）
  与 `check-identity-before-switch.sh`（切换前自检）。#44 青岚实测又发现配置里有 **4 处**身份而不是 1 处：`modules/users.nix`（userName / adminKeys / passwordHash）、
  `configuration.nix`（`home-manager.users.<name>`）、`modules/home.nix`（`home.username` / `home.homeDirectory`）——只改 users.nix 会让自检通过、
  authorizedKeys 非空，但 home-manager 挂在 user 上，切换后桌面配置丢失。脚本已补齐这四处并交叉校验用户名一致。
- 已知边界：`npm update -g @deepseek-ai/dsh` 会重建 node_modules 冲掉平台包——升级 DSH 后重跑 install.sh；解码器对 GCC 16 的形状负责，若上游/工具链改变 getter 形状会 fail-closed 并报明确错误（不会猜）。
- 上游 PR 素材（#44）：补丁集 + 平台包目录 `packages/require-builtin/linux-loong64-gnu` + CI 矩阵（`scripts/github-matrix.mjs`）加 `linux-loong64`。

## 15. WPS「正在新建文档」卡死诊断与部分修复（#47，2026-11-30）

现象（Human / 青岚实测）：首页「新建 → 文字 → 空白文档」后标签页标题变「文字文稿1」但正文永远停在「正在新建文档…」；
单独 `wps <文件>` 则进程直接消失 / SIGSEGV。本节是证据级定位过程（gdb / strace / coredumpctl / LD_DEBUG / ydotool 真实点击）。

### 15.1 根因一（已修复）：liblol 预加载目录里的 libstdc++ 来自 nixpkgs → 一个进程里两个动态加载器

- coredumpctl：`ksolaunch /qingbangong`（账号模块）SIGSEGV 读 **0x3d8**、`wpsoffice Run -Entry=EntryPoint`（云服务）SIGSEGV 读 **0x71**，
  都是空指针 + 小偏移。gdb 对 core 的回溯：崩溃点在 **liblol 的 libc.so.6** 内 `ld.d $t2, $fp, 984`，`$fp = 0`；strace 显示
  崩溃发生在**新线程刚启动、还没执行任何系统调用**时。
- LD_DEBUG=libs 指向元凶：`find library=ld-linux-loongarch-lp64d.so.1 … search path=gcc-16.2.0-lib/lib:glibc-2.44-57/lib (RUNPATH from file liblol-…/preload/libstdc++.so.6)`
  → 我们在 liblol 包里把悬空的 `libstdc++.so.6` 指到了 nixpkgs GCC 16 的 libstdc++，它自带 RUNPATH 指向 **nixpkgs glibc 2.44 的新世界加载器**，
  于是旧世界进程里被同时装进了 liblol 的加载器（AOSC glibc 2.41）和 nixpkgs 的加载器（2.44）。`libgcc_s.so.1` 同理。
- A/B 实证：把 libstdc++/libgcc_s 换成 **AOSC 的 `gcc-runtime-16`（16.2.0，与 liblol 同一份 glibc 构建，无 RUNPATH，NEEDED 的
  `ld-linux-loongarch-lp64d.so.1` 会解析到 preload 自带的同名加载器）**后：`ksolaunch` 不再崩（0 core），首页拉起的
  `wpscloudsvr`（账号服务）、`wpsoffice`（浏览器宿主）、`promecefpluginhost` 全部稳定存活（此前每次启动至少 2 个 SIGSEGV）。
- 修复：`nixos/packages/liblol/default.nix` 新增 `gccRuntime`（AOSC 仓库 `gcc-runtime-16_16.2.0-0_loongarch64.deb`，sha256 已核），
  用它提供 `$out/preload/libstdc++.so.6` 与 `libgcc_s.so.1`。三个旧世界包（QQ / 微信 / WPS）共用，一起受益。
- 顺带确认的无关项（都做了对照实验，避免后人重走）：不是安装路径（bwrap 绑定到 Debian 原路径 `/opt/kingsoft/wps-office` 行为不变）；
  不是配置内容（全新 HOME、挪走 Office.conf 行为不变）；不是 locale（LC_ALL=C / C.utf8 / zh_CN.UTF-8 行为不变）；不是 NSS；
  不是 WPS 自带的旧版 libstdc++（单独换它不够，因为 libgcc_s 仍来自 nixpkgs）。

### 15.2 根因二（未解，已精确定位）：首页新建文档时等待账号服务的「登录状态锁」，而账号服务永久持有它

- 用 ydotool 真实点击「新建 → 文字 → 空白文档」并对首页进程树 strace：**没有任何 fork/exec**（编辑器不是独立进程），
  点击后首页只反复做一件事：`openat("/tmp/__#_QING LOGIN STATUS KEY_#__1000.lock", O_RDWR|O_CREAT|O_EXCL) = EEXIST` →
  读锁文件 → 读 `/proc/sys/kernel/random/boot_id` → `.rmlock` 同样 EEXIST → `flock(LOCK_EX|LOCK_NB) = -1 EAGAIN`，循环。
- 锁文件内容是 QLockFile 格式（pid / 进程名 / 主机名 / boot id），持有者 **`wpscloudsvr /qingbangong … silentautologin`**；
  `/proc/locks` 显示它对 `QING_EXIST_MUTEX`、`QING_MUTEX`、`QING LOGIN STATUS` 三把锁都持有 FLOCK WRITE。该进程本身空闲
  （主线程 ppoll，无网络连接；`account.wps.cn` 直连 49 ms 可达），杀掉后首页会立即把它拉起来并再次持锁。
- 单独 `wps <文件>`（无首页、无锁文件）走的是另一道门：启动器 `office6/wps` 的 main 在
  `dlopen(NULL)→dlsym(GetHostInterface)`、`dlopen(libkbaseconfigcenter.so)→dlsym(configValue/configSupport)`、读完
  cfgs/oem.ini、product_new.dat、setup.cfg、语言配置、Office.conf 后**主动返回 -1**，从未尝试加载主库 libkso.so
  （反汇编 main：只做环境变量整理与 argv 解析，返回值来自其调用的启动函数）。两者是否同源（配置中心问的也是账号状态）待证。
- strace 7.3 对这些旧世界进程不稳定（自身 SIGSEGV），后续取证改用 gdb 断点 + coredumpctl。
- 多组件模式对照（2026-11-30 23:35）：flathub 的 WPS 365 包说明给出开关 `[6.0] wpsoffice\Application%20Settings\AppComponentMode=prome_independ`
  （整合模式 → 多组件模式；Arch 中文论坛多位用户靠它解决 WPS 365「打不开文件」）。实测：设置后 `wps` 不再起首页、直接走独立编辑器，
  而独立启动器同样在读完配置后返回 -1——**两种模式最终撞在同一道门（独立启动器的提前返回）**。测试后已把 Office.conf 还原为整合模式。
- 账号状态对照：把 `WPS Cloud Files/userdata/qing/{qing,info,datacache}.db` 与 `Kingsoft/qing` 挪开（探针脚本曾**单独**启动 `wpscloudsvr /qingbangong /start_from=qingipc silentautologin` 以定位其打开的数据库——单独启动会在启动期 SIGSEGV
  （23:20:35 的 core 即此；21:31 的 strace 下同样如此），由首页拉起时则稳定运行，属探针副作用，非正常路径的回归）。挪开（全新账号状态）再新建，仍卡，
  三把 QING 锁照旧被 wpscloudsvr 持有（已原样还原 Human 账号状态）。配置/状态类假设至此穷尽。

### 15.3 真机验证（修复后的 heavy 闭包，test 代次 gm9m7jjr…，2026-11-30 22:34 切换，SSH 全程可用）

- 身份自检脚本 ✓ → `nixos-rebuild test` EXIT=0（18 秒）→ `systemctl is-system-running` = running。
- 新 liblol：`preload/libstdc++.so.6` 为 AOSC gcc-runtime-16 的实文件；运行中的 WPS 首页进程 maps 里**只有一个加载器**
  （`liblol-0.1.11/preload/ld-linux-loongarch-lp64d.so.1`），libstdc++ 来自 `liblol-0.1.11/preload/`。
- 首页拉起全家族（wpsoffice / wpscloudsvr / promecefpluginhost）**0 个 core**（修复前每次启动 ≥2 个 SIGSEGV）。
- 「新建 → 文字 → 空白文档」：仍停在「正在新建文档…」（根因二未解，截图 `47-newdoc-after-liblol-fix-still-hangs.png`）。
- 回归：微信（2 进程）、QQ（主进程 + 网络服务）在新 liblol 上正常启动，0 core。 注意：QQ（Electron）收到 SIGTERM 会走 `abort()`（coredump 显示 SIGABRT / SI_TKILL）——
  那是收尾方式造成的，不是运行崩溃；验证 QQ 稳定性请用关闭窗口或 `kill -9`，并看空转期间有无 core（复测：空转 25 秒 7 进程 0 core，单一加载器）。
- 输入法回归（青岚实测，22:42）：WPS「打开文件」对话框的文件名框（原生 Qt5 控件）里 Ctrl+Space 激活 fcitx5 → 键入 nihao → 候选
  「1. 你好」→ 空格上屏，`wl-paste` 回读「你好」——`QT_IM_MODULE=fcitx` 修复在 WPS 内真实生效；文档正文因编辑器打不开无法测，不是输入法问题。
- 青岚另报：同一代次上 `wps <文件>` 出现 `wpsoffice` SIGSEGV（栈 libX11.so.6.4.0 ← libgdk-3.so.0.2420.32）。我在 runuser 环境复现同一命令
  未出现 core（启动器静默返回 -1）；该崩溃依赖会话环境（真实桌面会话），归入根因二打开路径的待查项，尚未定位。

### 15.4 下一步（按成本排序）

1. 用修复后的闭包复测 Human 流程，确认崩溃消失（本节 15.1 已在手动 A/B 中验证）。
2. 弄清 `QING LOGIN STATUS` 锁协议：候选实验——在 AOSC 真机/同版本 WPS 上观察 wpscloudsvr 是否长期持有该锁（若是，说明客户端应走别的路径）；
   让 Human 在 WPS 里**登录账号后再新建**（首页显示「我的云空间 空间已满」，365 版新建可能先走云端）；或在 Office.conf 里找禁用云/账号服务的开关。
3. 备选路线：改用经典架构的 WPS 11.1.0.x 龙芯包（编辑器为独立进程，`wps <文件>` 直接可用），由 Human 拍板。
4. 独立启动器 `office6/wps` 的提前返回是两种模式的共同门。反汇编已推进一层：main 的返回值来自 `0x12009c020`——它遍历一张"启动处理器"对象表，
   逐个调用虚函数（vtable+32 判定、+16 再判定、+24 执行并返回其结果），没有处理器接受就返回 -1（责任链模式）。即 -1 = "没有任何启动模块认领这次启动"。
   gdb 实测（2026-12-01 00:05）：在该循环的全部虚调用处断点，**一次都没有命中**，直接到"链结束 s1=-1"——即启动处理器表为空，
   启动器没有任何已注册的启动模块可调用（main 本身几乎不创建对象，注册应来自配置/静态初始化，待查）。
   排除：启动器引用的发行版识别文件（/etc/debian_version、/etc/lsb-release、/etc/redhat-release、/usr/lib/os-release，NixOS 上都不存在）
   临时补齐后行为不变（/etc 只读，部分文件未能创建，仅 /usr/lib/os-release 与 debian_version 生效）。
   下一步：找处理器表的注册点——对 `_ZNSt8_Rb_tree…`（map）插入函数下断点看谁在填表，或对比 Debian 上同一二进制的 LD_DEBUG（看 Debian 是否 dlopen 了
   我们没加载的模块，例如 libkso / libwpsmain 之外的"启动模块"）
   （大概率与 cfgs/product_new.dat 或账号/许可状态有关），
   或用 gdb 在该函数入口断下、单步到首个为 0 的返回值），而不是继续在外围做对照实验。社区参考：
   [flathub cn.wps.wps_365](https://github.com/flathub/cn.wps.wps_365)（AppComponentMode 开关）、
   [Arch 中文论坛：WPS 整合模式打不开文件](https://forum.archlinuxcn.org/t/topic/14715/18)、
   [Linux Mint 论坛：wpscloudsvr 导致崩溃的社区处理](https://forums.linuxmint.com/viewtopic.php?p=2459182)（删除/改名 wpscloudsvr，
   在我们这里不可取：首页会重新拉起它，且它会失去云功能）。

## 16. LibreOffice 26.8.3.1 龙芯构建（无 Java、关 Skia）（#51，2026-12-01）

背景：Human 拍板弃用 WPS 365（§15），办公套件改用 LibreOffice，要求"参照 AOSC 配方与补丁集，无 Java"。

### 16.1 调研结论：不需要移植 AOSC 整套配方

- AOSC abbs `app-productivity/libreoffice`（26.8.1.1）在龙芯上的要点：`NOLTO__LOONGSON3`（只针对 MIPS loongson3，
  loongarch64 照常 LTO）、`-fPIC`、非 clang 时 `LO_CLANG_CC=gcc` 绕过 Skia 对 clang 的强制、Firebird la64 补丁（只影响 Base
  的 Firebird 驱动）。前三项都是围绕 Skia/clang 的绕行。
- nixpkgs loong-master 自带 LibreOffice **26.8.3.1**，表达式已有 `withJava ? true`；默认求值在龙芯上直接失败
  （`openjdk-minimal-jre` 没有 loongarch64）。`override { withJava = false }` 即为无 Java；再加 `--enable-skia=no`
  关掉假定 clang 的 Skia 后端（观澜 docs/11 §8.4），AOSC 的其余补丁都用不上。
- 配方：`nixos/packages/libreoffice-loongarch64/default.nix`，flake 输出 `libreoffice-loongarch64`
  （第一次漏了把输出加进 `packages` 的 inherit 列表，青岚补上一行）。

### 16.2 两次失败与对策（都记下来，龙芯 GCC 的脾气）

1. 依赖 `libmwaw 0.3.23` 在 `Canvas5Image.cxx:1985` 触发 **GCC 16.2 internal compiler error（段错误）**（05:07）。
   对策：只给 libmwaw 换 `clangStdenv`（clang 21.1.8，libstdc++ ABI 兼容），其余依赖仍用 GCC。
2. 本体在 8 核满载下编译约 2 小时后，`sd/source/ui/func/fuarea.cxx` 再次 **GCC 内部错误**（07:47 结束）。
   对策：`nix build --cores 4` 降并行度（telegram 的经验：负载越高越容易崩）。重试 #2 通过。

### 16.3 结果

- 重试 #2（4 核）：07:47 → 12:32 本地，BUILD_EXIT=0。编译本体约 4.5 小时，之后 nixpkgs 的 `doCheck = true` 跑完整套
  C++ 单元测试（`unitcheck`，607 个模块，最大的 `sd_export_tests` 跑了半小时以上）——这一段以小时计，是正常现象不是卡死。
- store path：`/nix/store/0ap6wqrpafw4hnzsrkprl5ypfzrny631-libreoffice-26.8.3.1-wrapped`（362 个路径，3.0 GB；闭包内 **0 个 JDK/JRE**）。
- 冒烟（目标机，headless）：`soffice --version` → `LibreOffice 26.8.3.1 680(Build:1)`；txt → odt / pdf / docx（Writer）、
  csv → xlsx（Calc）全部成功；中文渲染正确（截图 `docs/images/51-libreoffice-headless-zh-render.png`，闭包自带 CJK 字体）。
- 已知边界：Java 相关组件（Base 的部分向导、BeanShell/JavaScript 脚本、NPAPI 等）不可用；Skia 关闭走 Cairo/Gen 后端。
- 桌面集成（WPS 从 heavy 变体移除 / LibreOffice 进入 heavy 变体 / `writer.desktop` 等入口 / Writer 内 fcitx5 中文输入、
  Ctrl+S 保存与重开回读 / 微信、QQ、Telegram、DSH 回归 / Gen 8 固化为启动默认）由 #52（青岚）验证，证据见 #52 Thread 与 docs/08。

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

### #25 增量重建结果（中文化 + Thunar 可读 + fcitx5/WowType）

```
$ tail /root/build25.log            → PKGS_EXIT=0  BUILD_EXIT=0  CHECK_EXIT=0  (BUILD_END 2026-11-29T10:32:59Z)
                                      /nix/store/j77fcska492zibzffs60dy4yhdq756bn-nixos-system-loongarch64-27.05.20261127.6aa9dfb
$ nix flake check                   → all checks passed!
$ nix path-info -S <闭包>            → 20016014736 字节；nix-store -qR | wc -l → 1802；内核 linux-7.3.6
$ cat <闭包>/etc/locale.conf         → LANG=zh_CN.UTF-8  LC_CTYPE=zh_CN.UTF-8  LC_MESSAGES=zh_CN.UTF-8  LC_TIME=zh_CN.UTF-8
$ <home-manager-files>/.config/gtk-3.0/settings.ini → gtk-theme-name=adw-gtk3-dark  gtk-icon-theme-name=Papirus  gtk-application-prefer-dark-theme=true
$ ls <firefox-zh-cn>/lib/firefox/distribution/extensions/ → langpack-zh-CN@firefox.mozilla.org.xpi (548438 B)
$ grep intl.locale <firefox-zh-cn>/lib/firefox/mozilla.cfg → pref("intl.locale.requested", "zh-CN");
$ <wowtype>/bin/wowtype-check       → 7 项通过，1 项警告，0 项失败；wowtype-show nihao → 1.你好…；wowtype-config --self-test → ok
$ wowtype-key-harness（私有无界面 fcitx5 5.1.23 实例，干净环境） → ok=478 FAIL=0 skip=6，exit 0
$ 真机截图：docs/images/25-thunar-dark-before.png / 25-thunar-dark-after-zh.png / 25-firefox-zh.png
工作区 nixos/{flake.nix,flake.lock,configuration.nix,modules/home.nix,modules/desktop/apps.nix,modules/desktop/input.nix,
packages/{wowtype,firefox-zh-cn,adw-gtk3-dark-compat}/default.nix} 与目标机构建源 md5 一致。
```

### #29 增量重建结果（显示器模式固化）

```
$ tail /root/build25.log            → PKGS_EXIT=0  BUILD_EXIT=0  CHECK_EXIT=0  (BUILD_END 2026-11-29T13:01:28Z)
                                      /nix/store/3yqyj5f3qxw9hacdi0pn93kaww8j7k11-nixos-system-loongarch64-27.05.20261127.6aa9dfb
$ nix flake check                   → all checks passed!；1802 path / 20,016,015,768 字节（比 #25 闭包多 1,032 字节：只有 home-manager 文件与系统装配项重建）
$ grep 2560x1440@59.95 <home-manager-files>/.config/caelestia/hypr-user.lua → 命中（HM 托管的只读链接目标）
$ Hyprland --verify-config -c <临时 HOME>/.config/hypr/hyprland.lua（替换了新 hypr-user.lua）→ config ok（exit 0）
$ edid-decode /sys/class/drm/card1-HDMI-A-1/edid → XMI 10161 'Mi Monitor'；DTD 1: 2560x1440 59.950550 Hz；范围 48–144 Hz
$ grep "Dumping detected modes" -A5 …/hyprland.log → Mode 0: 2560x1440@59.95Hz (preferred)；Mode 1: 2560x1440@143.98Hz；Mode 2: 2560x1440@120.00Hz
$ grep "Modesetting HDMI-A-1" …/hyprland.log → Modesetting HDMI-A-1 with 2560x1440@59.95Hz（#29 当时值；#41 起为 143.98Hz，见「高刷」）
```

### #34 构建结果（旧世界兼容层 + 三款国产应用 + telegram）

```
六款逐个：la-ow-syscall EXIT=0 / liblol EXIT=0 / qq-loongarch64 EXIT=0 / wechat-loongarch64 EXIT=0 /
          wps-office-loongarch64 EXIT=0 / telegram-desktop EXIT=0（clang 21.1.8，TG_EXIT=0 @ 03:26:21Z）
主系统：  BUILD_EXIT=0 @ 2026-11-30T03:34:31Z，nix flake check all checks passed!
          /nix/store/sdl8017sa1pi685bxj4y65n6z3bdrasj-nixos-system-loongarch64-27.05.20261127.6aa9dfb（1803 path / 20,024,566,264 B）
目标机：  nixos-rebuild test TEST_EXIT=0 → is-system-running running；insmod updates/la_ow_syscall.ko.xz → lsmod 在位（0.1.1）
运行：    微信→登录二维码  QQ→扫码登录  WPS→中文 EULA  Telegram→欢迎界面（四张截图 docs/images/34-*.png）
```

### #35 结果（纯调研交付）

按原卡面"完整 Nix 打包、可启动"**不可交付**（原因见 §13）；本卡以调研结论收口：障碍在运行时缺龙芯支持（Electron），不在构建工具链。
一手证据见 §13 表格与 #35 Thread seq 4；docs/11 §3.5 分级已更正。后续：#39（启动器 + 上游 feature request）；B 方案待 Human。

### #41 构建与验证结果（144Hz 高刷）

```
配方：nixos/dots/hypr-user.lua → mode = "2560x1440@144"（Hyprland 取最接近的 143.98Hz）
构建：nixos-rebuild test --flake /root/nixos#loongarch64-heavy → TEST_EXIT=0（22 秒，2026-11-30T09:19:04Z，y8zds1gr…；test 态未固化）
生效：hyprctl reload → hyprctl monitors：2560x1440@143.98100 at 0x0（Xiaomi Mi Monitor，scale 1；切换前 59.95100）
FPS ：glxgears -fullscreen -geometry 2560x1440（mesa-demos，XWayland）→ 144.270 / 143.997 / 143.998 FPS
      glmark2 --size 2560x1440 -b build:use-vbo=false → 1073 FPS（GL_RENDERER AMD Radeon RX 560 / radeonsi ACO，7.3.6）
稳定：切换后 10 分钟观察（09:34–09:44Z，5 个采样点）模式恒为 143.981、dpms on、grim 截图 ok、Hyprland 日志错误 0、内核 DRM 错误 0；
      自 09:19 切换起连续 25 分钟+ 无回退。截图 docs/images/41-desktop-144hz-after-10min.png
未做 ：boot/switch 固化与重启后验证（归部署卡）；人眼观察闪屏/失同步需 Human 确认（自动化只能证明模式稳定、无错误日志）。
```
