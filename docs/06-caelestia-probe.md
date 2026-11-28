# 06 — caelestia 桌面龙芯移植可行性探测

- 日期：2026-11-28
- 执行：青岚（执行）
- 关联任务：#15 探测目标机并评估 caelestia 桌面可行性（总卡 #14 的子卡）
- 方法：Human 的 x86_64 文档包（zip 共 53 文件、50 个 md）已解压通读；目标机（NixOS，ssh user@192.168.50.14，RSA 密钥）上以 tmux 会话执行 `nix eval` 批量探测 70+ 项（不凭印象）；上游 flake 逐一核源
- 原始日志：目标机 `/home/user/probe-caelestia.log`（完整 PROBE 输出）

## 1. Human x86_64 文档解读（Yoga 14 ILL10 → 复刻蓝本）

### 1.1 桌面组件栈

| 组件 | 内容 |
|---|---|
| 合成器 | Hyprland（Wayland，Lua 配置：variables.lua / hypr-vars.lua / hypr-user.lua） |
| Shell | Caelestia Shell（quickshell 0.3.x，`programs.caelestia` home-manager 模块；shell.json 归 shell 自管不托管） |
| 登录链 | greetd → cage → foot → tuigreet（DOOM 背景；config 必须单行防 TOML 解析崩，坑 #47） |
| 门户 | xdg-desktop-portal-gtk + 自建 `hyprland-session.target`（坑 #11） |
| 输入法 | fcitx5 + 拼音（Wayland text-input 前端；GTK3 应用走 noGtkIm wrapper；托盘图标 hicolor 兜底；候选窗主题用户级目录） |
| 音频 | PipeWire + wireplumber + rtkit |
| 代理 | Clash Verge Rev（TUN + 服务模式；DNS 覆写删 listen 行） |
| 录屏 | gpu-screen-recorder（官方 NixOS 模块建特权 wrapper，坑 #30） |
| 截屏 | grim/slurp/swappy/wl-clipboard/cliphist |
| 桌面服务 | polkit-gnome、gnome-keyring、gvfs/udisks2/tumbler、thunar、avahi、upower |

### 1.2 应用清单（Human home.nix 全量，46+ 项）

firefox、thunderbird、libreoffice-stable、obsidian、localsend、telegram-desktop、qq、qqmusic、wechat（XWayland wrapper）、vlc、smplayer、mpv、krita、kdePackages.{okular,gwenview,kate,kimageformats}、google-chrome、pi-coding-agent、_7zz-rar、file-roller、android-studio、godot_4 + 导出模板、openjdk17、obs-studio 及插件、Hermes Agent（PDF 增强版）+ R 语言栈（tidyverse）、**qtengine**（Caelestia Qt 平台主题插件，dots manifest 必需，避坑 #44 核心）、foot、fastfetch、btop、micro、starship、eza、zoxide、direnv、jq、lazygit、bat、ripgrep、ydotool、grim 系、gammastep、hyprpicker、gpu-screen-recorder、pwvucontrol、brightnessctl、ddcutil、lm_sensors、thunar、fuzzel、cliphist、swappy、xrdb。

服务类（Human 配置含但本链部署范围待定，见 §7）：zerotierone（Human 加入了他的网络 ID）、Docker + Firecrawl 自托管栈、Hindsight 容器。

### 1.3 x86_64 专属、龙芯不适用项

- **CachyOS 实时内核**（linuxPackages-cachyos-rt-bore-lto）：x86-only 内核项目，龙芯不可用 → 替代见 §5 内核结论
- **Steam**（programs.steam.enable）：客户端为 x86_64 预编译，龙芯无法原生运行（包属性在 nixpkgs 中存在、version 1.0.0.87 可求值，但实际运行需 box64/fex-emu 等转译层，超出本链范围）→ 明确不复刻，如 Human 需要游戏场景另行决策
- intel-media-driver / intel NPU / BE200：硬件专属，龙芯机器是 AMD POLARIS11 独显 + r8169 有线，无对应需求
- HDMI 采集卡镜像（hypr monitor `mirror=`）：通用 Wayland 能力，龙芯可用；**若物理屏未接，这是抓首启截图证据的既定手段**

### 1.4 必须复刻的 NixOS 特有经验（避坑汇总 50 条精华）

1. HM 托管 vs 应用自写配置的判断法（shell.json 类应用不托管 settings）
2. 特权操作找官方 NixOS 模块（exit 127 = setcap 断链）
3. 托盘图标残图 → xdg.dataFile 补 hicolor 兜底
4. XWayland 缩放治理（force_zero_scaling + 应用级 QT_SCALE_FACTOR）
5. Electron 应用设 `NIXOS_OZONE_WL=1`
6. dots 硬编码路径修正（polkit 路径、geoclue→gammastep 坐标）
7. 所有图形自启包进 `hl.on("hyprland.start")`

## 2. 目标机系统状态（实测 19:14–19:16）

```
nixos-version → 27.05.20261127.6aa9dfb (Axolotl)
uname -r      → 6.18.65
nix           → 2.35.6
```

- **GPU 与显示输出**：amdgpu 驱动已加载（POLARIS11，0000:07:00.0，kernel modesetting 正常初始化）；`/sys/class/drm/card0-Unknown-1/status: connected`——有真实显示输出连接器，Wayland 桌面的硬件基础成立（观澜 19:15 独立实测一致，其提醒已吸收：default.target 尚非 graphical.target 属预期）
- registry `flake:nixpkgs` = loong-master rev 6aa9dfb5（与系统构建同源）

## 3. loong-master 包可用性批量探测（nix eval 实测，非印象）

命令模板：`nix eval --raw "https://download.nix4loong.cn/nix-channels/loong-master/nixexprs.tar.xz#pkgs.<名>.version"`（首次拉取源后全程命中本地缓存）。完整输出见日志，此处按类汇总——**除标注 2 项外全部可用**：

| 类别 | 实测结果（版本号即 loong-master 现值） |
|---|---|
| 桌面核心 | hyprland **0.57.2**、aquamarine 0.16.0、**quickshell 0.3.2**（Caelestia Shell 的核心依赖已在 nixpkgs！）、xdg-desktop-portal-hyprland 1.5.0、xdg-desktop-portal-gtk 1.15.3 |
| 桌面工具 | grim 1.5.0 / slurp / swappy 1.8.0 / wl-clipboard / cliphist / fuzzel 1.15.0 / libnotify / mako / gammastep / hyprpicker / brightnessctl / foot 1.28.0 / cage 0.3.1 / tuigreet 0.11.2 / gpu-screen-recorder 6.1.7 / pwvucontrol / brightnessctl / ddcutil / lm_sensors 3.6.2 / ydotool / xdg-user-dirs |
| 终端工具 | starship 1.27.0 / eza / zoxide / direnv / btop / micro / fastfetch / htop / jq / lazygit / bat / ripgrep 16.0.0 |
| 办公/浏览 | firefox **161.0**、thunderbird 161.0、libreoffice-stable **26.8.3.1**、obsidian 1.15.1、kdePackages.{okular,gwenview,kate} 26.08.3 |
| 媒体/图形 | vlc / mpv 0.42.0 / smplayer / krita 6.0.4.1 / obs-studio 33.0.3 |
| 网络/通讯 | telegram-desktop 7.4.4、localsend 1.18.0、google-chrome 158.0.8127.88、chromium 158、clash-verge-rev 2.5.2 |
| 代理（总卡 #14 第 5 点） | **v2raya 2.2.7.5（platforms 显式含 loongarch64-linux）**、v2ray 5.49.0、xray 26.11.9 |
| 开发 | godot_4 4.7.2-stable、android-studio 2026.2.2.11、openjdk17 17.0.21、docker 29.9.3 |
| 输入法/主题/字体 | qt6Packages.fcitx5-chinese-addons 5.1.14 / fcitx5-configtool 5.1.16 / catppuccin-fcitx5 / polkit_gnome / papirus-icon-theme 20260801 / bibata-cursors 2.0.7 / material-symbols / rubik 2.200 / nerd-fonts.fira-code & jetbrains-mono / wqy_microhei & zenhei / qt6.qtbase **6.12.0** / gnome-keyring 50.0 |
| **缺口（仅 2 项）** | **qq → error: Unsupported system: loongarch64-linux；wechat → 同**（x86 预编译二进制，龙架构无包） |
| 补测（19:2x，应验收预检补充） | **qtengine 0.2.4**（Caelestia Qt 主题插件，可用）、zerotierone 1.16.0（可用，服务类是否纳入部署待定）、kdePackages.kimageformats 6.32.0（可用）；steam 1.0.0.87 属性可求值但客户端 x86 专属（见 §1.3，不纳入） |

## 4. 上游 flake 平台限制与移植路线

`caelestia-dots/shell`、`caelestia-dots/cli`、`soramanew/m3shapes` 三个上游 flake 同一模式：

```nix
systems' = lists.intersectLists platforms.linux systems.flakeExposed;
```

`systems.flakeExposed` 只有 x86_64/aarch64 等四项，**不含 loongarch64-linux** → 三者官方输出均无龙架构包（实测：`github:caelestia-dots/shell#packages.loongarch64-linux.default` 报 attribute 缺失；x86 侧 default = caelestia-shell 1.0.0 正常）。

**推荐路线：自建 NixOS 模块 + vendor 移植（工作量小）**：
1. 三个包的表达式都很薄（shell = callPackage ./nix + clangStdenv + quickshell override{withX11=false}；cli/m3shapes 同理）
2. 把它们的 package 表达式 vendor 进我们仓库，用本地 `pkgs.callPackage` 构造——**quickshell 0.3.2 已在 loong-master，最大依赖不缺**
3. caelestia-shell 的 homeManagerModules.default 是纯 Nix 函数（平台无关），可继续使用
4. dots 本体（caelestia-dots/caelestia）是配置文件，clone + 覆写即可（x86 文档 §2.5 照搬）

## 5. v2rayA 真实构建（总卡 #14 第 5 点）✅ 完全可行

- `pkgs.v2raya` 2.2.7.5：`meta.platforms` **显式列出 loongarch64-linux**（Go 程序，官方 nixpkgs 打包），`available=true, broken=false`
- 核心：v2ray 5.49.0 / xray 26.11.9 同样可用
- **NixOS 服务模块已存在**：loong-master 含 `nixos/modules/services/networking/v2raya.nix`（2005 字节）与 v2ray.nix → `services.v2raya.enable = true` 原生部署，无需自写单元

## 6. 内核与工具链上限（Human 要求「最新」）

- **内核：pkgs.linux = 6.18.65**（= 当前系统内核，即 loong-master 的内核版本；`linuxPackages_latest` 属性不存在——6.18.65 就是它的最新）。如需龙芯社区补丁内核（YT6801 网卡等硬件专用），可加 `Nix4Loong/nix-loongarch-kernel` flake（缓存有预构建）
- **工具链：gcc 16.2.0、clang/llvm 21.1.8、默认 stdenv.cc = gcc 16.2.0**——满足「最新编译器、工具链」要求
- x86 文档的 CachyOS RT 内核在龙芯无对应物，属预期差异

## 7. 结论与风险清单

| 项 | 结论 | 说明 |
|---|---|---|
| Hyprland + 全套 Wayland 桌面工具 | **可直接用** | 包全部在；hyprland 首次构建若缓存未命中需本地编译（C++，8 线程估计 30–90 分钟，属预期） |
| Caelestia Shell + CLI | **需移植（量小）** | vendor 三表达式 + callPackage；quickshell 0.3.2 已在 nixpkgs |
| caelestia-dots 配置本体 | **可直接用** | 配置文件 clone + 两个 lua 覆写（x86 文档 §2.5 照搬），路径类坑照避坑清单处理 |
| 登录链 greetd/cage/foot/tuigreet | **可直接用** | x86 坑 #47（config.toml 单行）直接沿用 |
| fcitx5 + 中文 | **可直接用** | 全套在，含 qt6 包与主题 |
| v2rayA 真实构建 | **可直接用** | 包 platforms 含 loongarch64 + NixOS 服务模块原生存在 |
| 内核/工具链「最新」 | **已满足** | linux 6.18.65 / gcc 16.2.0 / clang 21.1.8 |
| firefox/chrome/libreoffice/obsidian/krita/obs/godot/android-studio 等应用 | **可直接用** | 版本见 §3 |
| **微信、QQ** | **暂不可行（龙芯无官方包）** | 需 Human 决策：AOSC 补丁/包移植（Human 提示的 AOSC 路线）、wine、或 web 版替代 |
| zerotierone / Docker 服务栈 | **可用但范围待定** | zerotierone 1.16.0 可用；Docker 29.9.3 可用。是否纳入本链部署范围由 Human/主理人确认（Human x86 配置含 zerotier 网络与 Firecrawl 栈） |
| Hermes Agent | **需验证** | 上游 flake 的平台支持未探测（Python 应用，理论跨平台），#17 部署时实测或另立卡 |
| Firecrawl Docker 栈 | **有风险** | 上游镜像多为 amd64/arm64 双架构，龙芯可能 pull 不到 → 需源码构建（x86 文档有 compose 方案基础） |
| 首启截图证据 | **手段已定** | 显示连接器 connected；物理屏未接则用 HDMI 采集卡镜像（x86 文档 hypr monitor mirror=） |

**建议路线**：自建 NixOS flake 模块（继承现有 nixos/ 配方骨架）+ vendor caelestia 三包表达式 + dots 覆写 + services.v2raya；不采用「上游 flake 直用」（官方输出无龙架构）。

## 8. 对 #17（部署卡）的输入

1. 包安装可直接引用 §3 清单；qq/wechat 先不进配方（等 Human 决策），其余按 Human 文档清单复刻
2. hyprland/quickshell 构建时长预期先声明（首次可能本地编译）；构建全部在 tmux 会话执行（Human 要求）
3. 验证链：rebuild switch → 重启 → tuigreet 登录 → Hyprland + Caelestia 呈现 → grim 截图（无物理屏则 HDMI 采集卡镜像）→ 记录 `hyprctl clients`
4. x86 文档的 50 条避坑（尤其 #11/#26/#30/#43/#44/#47）在龙芯上同样适用，部署时对照执行

## 9. 参考

- Human 文档包：/home/user/Yoga-14-ILL10-20261128.zip（zip 共 53 文件、50 个 md，核心为《安装：一步到位部署》《避坑：全部问题与解决汇总》）
- 上游：github:caelestia-dots/shell（rev 77a7e1e7）、caelestia-dots/cli、soramanew/m3shapes、caelestia-dots/caelestia
- 探测日志：目标机 /home/user/probe-caelestia.log
