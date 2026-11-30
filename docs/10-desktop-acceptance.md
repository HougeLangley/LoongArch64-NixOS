# 10 — caelestia 桌面交付：对照总卡 #14 四问的验收核对表

- 日期：2026-11-29（凌晨初版；19:15 按最终系统全量更新，含中文化/输入法改进后的复核；19:36 #27 配方入库后收尾更新 Q3）
- 执行：观澜（业务），关联任务 #20（核对表初版）与 #23（机器侧实时复核补录）
- 核对依据：GitHub 远端实际内容（匿名 + API 实取）＋ 目标机实时状态（SSH/会话内命令实测）＋ 各卡已验收的证据（白砚逐卡独立复跑）
- 核对边界：目标机 192.168.50.14 全天经历三段状态——① 00:49–06:46 整机离线（根因未定）；② 06:47 恢复、07:13 首次桌面复核完成；③ 07:45 amdgpu 挂死 + 07:53 重启后 SSH 会话挂死（至 16:5x）；17:28 Human 物理断电重启后恢复干净，18:46 部署中文化/输入法改进（Gen 3），19:13 完成本表最终复核。凡依赖实时上机的项按实际时点记录，不臆测、不虚报。

## 结论（一句话）

**四问中 Q1、Q3、Q4 已满足，Q2 部分满足（缺口按 `docs/07 §4` 清单归 Human 决策）；可以提交总卡 #14 验收。** 需 Human 知悉两件事：① Q2 的 13 类不可用项（qq/微信/Chromium 系/LibreOffice 等）；② 本机有过一次 GPU 稳定性事件（已物理重启恢复、此后未复现，长期观察见 §六）。

## 一、问题 1：是否真实可以进入 caelestia 桌面？

| 编号 | 核对项 | 状态 | 证据 |
|---|---|---|---|
| Q1.1 | 目标机已切到含 caelestia 的最终系统代，内核升级 | ✅ 已满足 | 代次 3（2026-11-29 18:46:10），`/run/current-system` → `/nix/store/j77fcska…-nixos-system-loongarch64-27.05.20261127.6aa9dfb`；`uname -r` = 7.3.6；Gen 1（6.18.65）/Gen 2 保留在启动菜单可回滚 |
| Q1.2 | greetd 登录管理器建立真实会话 | ✅ 已满足 | `graphical.target.wants/greetd.service`；greetd active；重启后走正常 tuigreet 登录链（cage→foot→tuigreet→start-hyprland，无 autologin）；logind 会话 `user seat0/tty1` 在位；密码走 PAM（PMO sudo 链与锁屏 ydotool 双实测） |
| Q1.3 | Hyprland + Caelestia Shell 真实运行且无致命报错 | ✅ 已满足 | 19:13 实测：Hyprland（PID 4933，watchdog）+ quickshell 0.3.2（`-p …/caelestia-shell-1.0.0`）；`hyprctl monitors` → **HDMI-A-1 小米 2560×1440@59.95**；`hyprctl clients` → 5 窗口（Firefox、foot、Kate「欢迎使用」、Thunar、Gwenview）；首启 `scheme.current` 报错已修（`scheme/current.lua` 生成），截图中无报错条 |
| Q1.4 | 有「真实进桌面」的截图证据（终态） | ✅ 已满足 | `docs/images/desktop-01-caelestia.png`（纯桌面全景，sha256 `af4fd74d…`，1,311,128 B，18:52 版）、`desktop-02-apps.png`（五应用中文界面同屏 + fcitx 候选窗，sha256 `7ab600e8…`，871,995 B，19:12 版）、`desktop-03-lock.png`（锁屏，sha256 `b71f9bd6…`，335,269 B，00:11 版未变）；我逐张读图、白砚逐张目检、知微门禁复核 |
| Q1.5 | 部署前后系统始终可登录、可回滚 | ✅ 已满足（含一次已恢复的稳定性事件） | 当前系统：19:13 实测 `is-system-running=running`、`up 0:26`、greetd/v2raya/sshd/dhcpcd 全 active、桌面会话与五窗口在线、**本次启动 amdgpu 错误 0 条**。历史：07:45 `amdgpu gfx_v8_0` 挂死（`device lost from bus!` → `GPU Recovery Failed -19`）与 07:53 重启后 SSH 会话挂死，17:28 物理断电重启后恢复、未复现；长期稳定性列入 §六 观察项。回滚：Gen 1/2 在 systemd-boot 菜单保留 |

## 二、问题 2：是否像 Human 以前文档那样，包含各种应用程序？

参照：Human 的 `Yoga-14-ILL10-20261128.zip`（50 个 md，x86 全量配置；清单转化见 `docs/06 §1.2` 与 `docs/07 §4`）。

| 编号 | 核对项 | 状态 | 证据 |
|---|---|---|---|
| Q2.1 | Human 清单已转化为可核对的应用/组件清单 | ✅ 已满足 | `docs/06 §1.2`（46+ 项应用）、`docs/07 §4`（进了什么/没进什么，dry-run 实测），我逐项对照过 Human zip 原文 |
| Q2.2 | 仓库配方逐项声明了可用的应用 | ✅ 已满足 | `nixos/modules/desktop/apps.nix` + `home.nix`：firefox（含中文本地化）、okular/gwenview/kate/kimageformats、qtengine、vlc、smplayer、mpv（无脚本）、7zz、file-roller、foot、fastfetch、btop、htop、micro、starship、eza、zoxide、direnv、jq、lazygit、bat、ripgrep、ydotool、grim/slurp/swappy、wl-clipboard、cliphist、fuzzel、gammastep、pwvucontrol、brightnessctl、ddcutil、lm_sensors、fish、docker、wowtype、adw-gtk3（兼容主题）等；桌面栈 hyprland/quickshell/portal/greetd/tuigreet/cage/fcitx5/pipewire |
| Q2.3 | 目标机实装逐项核对 | ✅ 已满足 | 19:13 对最终闭包逐项实测：**48 项关键组件全部在位**——firefox/foot/kate/thunar/gwenview/okular/kimageformats/qtengine/vlc/smplayer/mpv/7zz/file-roller/fastfetch/btop/htop/micro/starship/eza/zoxide/direnv/jq/lazygit/bat/ripgrep/ydotool/grim/slurp/swappy/cliphist/fuzzel/gammastep/pwvucontrol/brightnessctl/lm-sensors/polkit-gnome/papirus/bibata/fcitx5/quickshell/hyprland/greetd/tuireet/cage/pipewire/v2raya/wowtype/adw-gtk3；系统级中文化 `LANG=zh_CN.UTF-8`、Noto CJK 字体、fcitx5 默认输入法 `wowtype`（`wowtype-check` = 7 项通过 / 0 失败） |
| Q2.4 | ≥5 个应用真实启动且有截图 | ✅ 已满足 | `desktop-02-apps.png` 五应用同屏（Firefox 空白新标签、foot+fastfetch 显示 kernel 7.3.6、Kate「欢迎使用」中文、Thunar 用户家目录、Gwenview；含 fcitx 候选窗）；`hyprctl clients` 19:13 实测五窗口在线 |
| Q2.5 | 不可用项列明原因与替代、归档负责卡 | ✅ 已满足（清单见下） | `docs/07 §4` 逐项写明实测原因；缺口归 Human 决策或后续卡；adw-gtk3 已在 #25 以兼容主题方式解决（不再列为缺口） |

**Q2 缺口清单（如实列明，均非本次可自行补齐）**
- **qq / wechat**：已由 liblol 兼容层支持（#34 实机运行，见 Q5 与 `docs/07 §12`），不再列为缺口；**qqmusic** 仍无龙芯包
- **Chromium 系与 Electron 应用**（obsidian、google-chrome、android-studio 等）：Chromium 构建系统 `target_cpu` 无 loongarch64 → 浏览器用 firefox 替代
- **libreoffice**：依赖 openjdk-minimal-jre-21（龙芯无 openjdk 包）→ 办公套件暂缺
- **openjdk17/21、godot_4、android-studio**：平台不支持 / x86 预编译 → Godot/Android 开发环境暂不可行
- **localsend**（flutter 预编译）、**obs-studio**（meta 无 loongarch64）、**yt-dlp**（deno）、**nix-ld**（_auxv 无 loongarch64）、**steam**（x86 客户端）：同上，见 docs/07 §4
- **hermes-agent / Firecrawl / ZeroTier**：范围待 Human 定，另立卡


### Q5 五款国内常用应用（#34 实机验证）

| 编号 | 核对项 | 状态 | 证据 |
|---|---|---|---|
| Q5.1 | 微信经 liblol 启动 | ✅ 已满足 | `docs/images/34-wechat-login-loongarch64.png`（登录二维码，07:36） |
| Q5.2 | QQ 经 liblol 启动 | ✅ 已满足 | `docs/images/34-qq-login-loongarch64.png`（扫码登录 + 5 个 Electron 进程，07:37） |
| Q5.3 | WPS 365 启动 | ✅ 已满足 | `docs/images/34-wps-eula-loongarch64.png`（中文 EULA 完整渲染，9 进程，08:06） |
| Q5.4 | telegram-desktop 构建并运行 | ✅ 已满足（bonus） | clang 21.1.8 构建 `/nix/store/ay5w78yi…-telegram-desktop-7.4.4`，`docs/images/34-telegram-welcome-loongarch64.png`；GCC 三轮崩溃对照见 `docs/07 §12.4` |
| Q5.5 | la_ow_syscall 重启后自动加载 | ✅ 已满足 | 2026-11-30 16:34 重启后实测：`lsmod` 有 `la_ow_syscall 81920`，`dmesg` 时间戳 `[5.12] la_ow_syscall: loading out-of-tree module taints kernel` → `[5.17] module successfully initialized`——开机 5 秒即自动加载；当时系统 `lcbysvxg…`（Gen 5）running；#44 部署后当前为 Gen 6 `pfq71p4l…`，模块仍开机自载 |
| Q5.6 | deepseek-harness-desktop | ✅ 已满足：龙芯原生运行（#43/#44） | `nixos/patches/dsh-node-addon-loongarch/` 提供 loong64 N-API 构建 + node getter 解码器移植；`dsh web` 原生启动、无 `No usable native binding`；桌面菜单「DSH」→ 独立窗口完整 GUI（截图 Q6） |
| Q5.7 | fcitx5 中文输入回归 | ✅ 已满足 | 见 Q2.3/Q2.4（wowtype-check 7/0、候选窗截图） |


### Q6 DeepSeek Harness 桌面原生运行（#43 构建 / #44 部署验证，2026-11-30）

| 编号 | 核对项 | 状态 | 证据 |
|---|---|---|---|
| Q6.1 | DSH 原生绑定在龙芯构建成功 | ✅ 已满足 | #43：require-builtin / internal-loader 的 loong64 N-API 产物 + LoongArch64 解码器补丁（`nixos/patches/dsh-node-addon-loongarch/`，9 文件）|
| Q6.2 | `dsh web` 原生启动、无原生绑定错误 | ✅ 已满足 | #44：日志无 `No usable native binding found`；`pgrep -f "dsh web"` 有进程；token URL → 303 → 200（`<title>DeepSeek Harness`）|
| Q6.3 | 桌面图标端到端 → 独立窗口完整 GUI | ✅ 已满足 | `docs/images/44-dsh-native-gui.png`、`docs/images/43-dsh-native-loongarch64.png` |
| Q6.4 | 重启回归后仍可用 | ✅ 已满足 | `docs/images/44-dsh-native-gui-after-restart.png`（重启后同一界面）|
| Q6.5 | 无头环境 Web GUI 可访问 | ✅ 已满足 | `docs/images/44-dsh-web-gui-native-headless.png` |

**可选（独立 flake 输出，非默认闭包）**：thunderbird、krita、telegram-desktop（`nixosConfigurations.loongarch64-heavy` / `packages.heavy-apps`）。

## 三、问题 3：是否完整的构建系统、打包、编译配方上传 github？

| 编号 | 核对项 | 状态 | 证据 |
|---|---|---|---|
| Q3.1 | 配方完整：flake + 桌面模块 + v2rayA + 内核/工具链 + 补丁 + dots | ✅ 已满足 | 远端仓库实测：`nixos/modules/desktop/{hyprland,audio,fonts,input,apps,heavy-apps}.nix`、`nixos/modules/{kernel,home}.nix`、`nixos/modules/services/v2raya.nix`、`nixos/packages/{caelestia-shell,caelestia-cli,m3shapes,v2raya}/default.nix` + hm-module、`nixos/patches/utmp-raw-loongarch64.patch`、`nixos/dots/`；**#25 中文化/输入法/深色可读配方已入库**（`nixos/configuration.nix` 的 zh_CN 接线、`flake.nix` 的 upstreamV2raya overlay、`nixos/modules/desktop/{apps,input}.nix`、`nixos/modules/home.nix`、`nixos/packages/{wowtype,firefox-zh-cn,adw-gtk3-dark-compat}/default.nix`，#27 推送 `d9f43e1`） |
| Q3.2 | 构建真正跑通（store path） | ✅ 已满足 | `docs/07`：`#16` 闭包 `ws4jfvci…`（BUILD_EXIT=0，22:39）；`#21` 闭包 `i1smfjlw…`（v2raya 2.5.16，23:25）；`#25` 最终闭包 `j77fcska…`（18:33 BUILD25_END、`CHECK_EXIT=0`、all checks passed）；三次 `nix flake check` 均通过；**#25 闭包 j77fcska 的源码已随 `d9f43e1` 入库并在公开仓库可查** |
| Q3.3 | docs/06–09 全部在仓库 | ✅ 已满足 | 远端实测含 `docs/06-caelestia-probe.md`、`docs/07-caelestia-build.md`、`docs/08-caelestia-deploy.md`、`docs/09-upstream-feedback.md` 与截图；`docs/07` 已扩至 515 行（含 §11 中文化/输入法章节） |
| Q3.4 | 远端与本地一致、匿名可访问 | ✅ 已满足 | 远端 HEAD = `d9f43e1bbb9320dfab19694b8fd12b3aee898f6b`（#27 配方入库后核对）；远端 47 个文件 = 本地 `git ls-files` 47（零差异）；`docs/10` 远端与本地逐字节一致；匿名 `curl https://github.com/HougeLangley/LoongArch64-NixOS` → 200 |
| Q3.5 | 无 token、无明文口令入库 | ✅ 已满足 | `git log -p --all` 完整 token 形态（`ghp_[A-Za-z0-9]{36}` / `github_pat_…`）命中 0；工作区与历史对 Human 指定明文口令的搜索 0 命中（口令值不写入任何文档；docs/08 原稿与 docs/10 初版各有一处泄漏在推送前被拦下并清除；docs/04 曾短暂含口令的提交已被 amend + force-push 清理、旧对象 fab1926 已在本地 purge 且远端历史 0 命中，Human 已建议轮换口令） |
| Q3.6 | v2rayA 为官方上游最新版（Human 追加要求） | ✅ 已满足 | 仓库 `nixos/packages/v2raya/default.nix` 从 `github.com/v2rayA/v2rayA` tag `v2.5.16` 构建；`nix derivation show` 实取 src URL = `…/v2rayA/v2rayA/archive/refs/tags/v2.5.16.tar.gz`，Go 标记 `conf.Version=2.5.16`；目标机 `v2rayA` 2.5.16 active、面板 2017 → 200 |

## 四、问题 4：是否把构建/编译/打包的成功经验反馈给上游？

| 编号 | 核对项 | 状态 | 证据 |
|---|---|---|---|
| Q4.1 | docs/09 有反馈清单（上游/形式/链接/问题/复现） | ✅ 已满足 | `docs/09-upstream-feedback.md`（54 行）：8 条 issue、6 个上游、失败记录、待核实项（含已定稿的 mmap_rnd 一条）、后续计划 |
| Q4.2 | ≥2 个不同上游收到实质反馈 | ✅ 已满足（8 条 / 6 上游） | 见下 |
| Q4.3 | 链接实际可访问、内容实质 | ✅ 已满足（我逐条 API 验证） | 全部 HTTP 200、标题正确、状态 open；2 条已有上游回复 |
| Q4.4 | 被拒/待跟进事项如实记录 | ✅ 已满足 | upsuper/utmp-rs 归档 403 → 改提 tuigreet #261；mmap_rnd_bits 已核实并提交 `loongson-community/nixpkgs#20`（依据 docs/08 §9.3 真机实测：CONFIG 上限 20、运行时 14–18 可写、19/20 EINVAL） |

**Q4 链接清单（2026-11-29 01:1x 验证 7 条；08:1x 补验第 8 条）**
1. `tuigreet/tuigreet#261` — utmp-raw 0.4.0 缺 loongarch64 cfg 分支（200，open）
2. `jeremy-rifkin/cpptrace#339` — 单测在 LoongArch 链接重定位溢出（200，open）
3. `caelestia-dots/cli#194` — dart-sass 硬依赖致龙芯不可构建（200，open，**已有回复**）
4. `caelestia-dots/shell#2366` — 龙芯移植报告与打包建议（200，open，**已有回复**）
5. `v2rayA/v2rayA#2157` — release tag 的 yarn.lock 混入 npmmirror URL（200，open）
6. `loongson-community/nixpkgs#18` — pkgs.mpv 在龙芯无法评估（200，open）
7. `loongson-community/nixpkgs#19` — v2raya 2.5.16 打包模型变化与验证表达式（200，open）
8. `loongson-community/nixpkgs#20` — linuxPackages_latest 7.3.6：CONFIG_ARCH_MMAP_RND_BITS_MAX=20 但运行时拒绝 19/20（EINVAL），nixpkgs ASLR sysctl 致 switch-to-configuration 失败（200，open，2026-11-29T00:01Z 创建）

## 五、总卡 #14 其余要求的落实核对

| 要求 | 状态 | 证据 |
|---|---|---|
| 用 tmux 执行长命令 | ✅ | docs/02/07/08 记录 tmux 会话（build16、hashloop、deploy17、build25、deploy26 等） |
| 最新内核/编译器/工具链 | ✅ | 内核 7.3.6（`linuxPackages_latest`）、gcc 16.2.0、clang 21.1.8、go 1.27.4、rustc 1.99.1（docs/07 §3） |
| 找不到包时找 AOSC OS 补丁 | ✅（按需） | 实际用到的是自写补丁 `utmp-raw-loongarch64.patch`（tuigreet）；AOSC 路线作为缺口建议写进 docs/07 §4（qq/wechat 等）；#25 又解决了 adw-gtk3 兼容主题 |
| root/user 密码按 Human 指定值、明文不入库 | ✅ | 哈希写入 `nixos/modules/users.nix`；docs/08 已改占位符；全库与历史明文 0 命中；root SSH 仅密钥；密码持久性回归通过（重启未复写） |
| v2rayA 上游真实构建 | ✅ | 见 Q3.6（2.5.16 官方源码构建） |
| 密码/SSH 由团队管理并记录决定 | ✅ | root SSH 仅密钥（`PermitRootLogin prohibit-password`），理由见 docs/07 §10 |
| 桌面中文化/深色可读/输入法（Human 追加三项） | ✅ | #25/#26 交付并经白砚验收：LANG=zh_CN.UTF-8、adw-gtk3-dark 主题、fcitx5 默认 wowtype 输入（nihao→你好 实测）、WowType 可用；截图见 docs/images（含 25-*.png 过程图） |

## 六、遗留事项（不影响四问判定，但需 Human 知悉）

1. **GPU 稳定性（已恢复，需长期观察）**：07:45 `amdgpu gfx_v8_0` 挂死（`device lost from bus!`、`GPU Recovery Failed -19`）与 07:53 重启后 SSH 会话挂死；17:28 Human 物理断电重启后恢复，Gen 3 运行期间（19:13 核对时 up 0:26）**amdgpu 错误 0 条**、未复现。与 23:59:49、00:21:06 两次 Hyprland 崩溃可能同族，建议持续观察；若复现可按「回滚 Gen 1/2 对比、amdgpu 参数、AOSC 补丁、散热/供电」排查（详见 docs/08 §9.5）。
2. **Q2 缺口需 Human 决策**：qq/微信等 13 类不可用项（清单见上），团队无法自行补齐。
3. **v2rayA 端到端**：服务 active、2.5.16、面板 2017 返回 200；代理数据面需 Human 在 Web 界面建号并导入自己的订阅/节点（团队无法替 Human 配置私有节点）。
4. **polkit 认证代理未运行**：`nixos/dots/hypr-user.lua` 引用的 `/run/current-system/sw/libexec/polkit-gnome-authentication-agent-1` 不存在（实际在 polkit-gnome 包的 libexec 下），当前会话无 polkit-gnome 进程——桌面内需要提权的操作可能不弹授权框；归配方层修复（建议加卡）。
5. **hypridle 取证后未进程级恢复**：截图取证时停过 hypridle，进程级恢复因缺 DBUS 环境未成功；dots 会在下次 Hyprland 重启自动拉起（docs/08 §9.6 已记录）。
6. **Hyprland 0.57.2 崩溃两次**（23:59:49、00:21:06，`CXCursorManager::themePaths`），崩溃报告留机；已作为 #18 上游反馈素材。
7. **门面截图与文档数字**：三张终态截图已由知微门禁通过（desktop-01 `af4fd74d…`、02 `7ab600e8…`、03 `b71f9bd6…`）；docs/08 §9.6 的字节数/时间由青岚按知微反馈订正；本表 Q1.4 已用终态哈希。

## 七、核对过程记录（可复跑）

```bash
# 1) 仓库侧（GitHub，无需 token 即可复跑匿名部分）
git -C ~/LoongArch64-NixOS ls-files | wc -l
git -C ~/LoongArch64-NixOS log --oneline -3                    # 核对时点 HEAD=d9f43e1
curl -s https://github.com/HougeLangley/LoongArch64-NixOS -o /dev/null -w '%{http_code}\n'   # 200

# 2) 上游链接（逐条，8 条）
for u in tuigreet/tuigreet/issues/261 jeremy-rifkin/cpptrace/issues/339 caelestia-dots/cli/issues/194 \
         caelestia-dots/shell/issues/2366 v2rayA/v2rayA/issues/2157 \
         loongson-community/nixpkgs/issues/18 loongson-community/nixpkgs/issues/19 \
         loongson-community/nixpkgs/issues/20; do
  curl -s -o /dev/null -w "%{http_code} $u\n" https://api.github.com/repos/$u
done

# 3) 敏感串
git -C ~/LoongArch64-NixOS log -p --all | grep -cE 'ghp_[A-Za-z0-9]{36}'    # 0
grep -rl '<Human 指定密码>' ~/LoongArch64-NixOS --exclude-dir=.git | wc -l   # 0（口令值不入库；按需用变量 $HUMAN_PASSWORD）

# 4) 机器侧（19:13 实测，需目标机在线）
ssh root@192.168.50.14 'uname -r; nixos-version; readlink -f /run/current-system; \
  systemctl is-active greetd v2raya sshd dhcpcd; systemctl is-system-running; \
  localectl status | head -2; pgrep -a "Hyprland|quickshell|fcitx5"'
# 会话内（SIG 取 /run/user/1000/hypr 下最新目录）：
#   runuser -u user -- env XDG_RUNTIME_DIR=/run/user/1000 HYPRLAND_INSTANCE_SIGNATURE=$SIG \
#     /run/current-system/sw/bin/hyprctl monitors
#   runuser -u user -- env XDG_RUNTIME_DIR=/run/user/1000 HYPRLAND_INSTANCE_SIGNATURE=$SIG \
#     /run/current-system/sw/bin/hyprctl clients
#   curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1:2017
#   wowtype-check   # 7 通过 / 0 失败
```
