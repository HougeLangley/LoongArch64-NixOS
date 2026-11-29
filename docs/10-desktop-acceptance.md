# 10 — caelestia 桌面交付：对照总卡 #14 四问的验收核对表

- 日期：2026-11-29（凌晨）
- 执行：观澜（业务），关联任务 #20（验收核对表）
- 核对依据：GitHub 远端实际内容（匿名 + API 实取）＋ 目标机实时状态（能连时实测）＋ #17 部署卡已验收的证据（白砚 00:36 双证据复核）
- 核对边界：目标机 192.168.50.14 经历三段状态——① 00:49 起整机离线（至 06:46，原因未定）；② 06:47 恢复并可正常登录桌面（07:13 我完成实时复核）；③ 07:45 发生 amdgpu GPU 挂死、07:53 计划内重启后 SSH 会话建立挂死（至本表更新时 09:5x 仍未恢复，需 Human 物理断电重上电）。凡依赖实时上机的项按实际时点记录，不臆测、不虚报。

## 结论（一句话）

**四问中 Q3、Q4 已满足；Q1 部分满足（能真实进入桌面 ✅，但持续可用存在 GPU 稳定性缺陷 ⚠️）；Q2 部分满足（应用覆盖按 `docs/07 §4` 缺口表如实列明，缺口归 Human 决策；实装逐项核对已完成）。**

建议：机器恢复后补做 Q1「持续可用」与 Q2「实装逐项」两条实时复核，即可提交总卡 #14 验收；Q2 的缺口清单建议 Human 过目（qq/微信等需 AOSC/wine/web 方案）。

## 一、问题 1：是否真实可以进入 caelestia 桌面？

| 编号 | 核对项 | 状态 | 证据 |
|---|---|---|---|
| Q1.1 | 目标机已切到含 caelestia 的新系统代，内核升级 | ✅ 已满足 | 系统代次 2（2026-11-28 23:56:48），`/run/current-system` → `/nix/store/q1hhg5l1…-nixos-system-loongarch64-27.05.20261127.6aa9dfb`；`uname -r` = 7.3.6（原 6.18.65，Gen 1 保留可回滚） |
| Q1.2 | greetd 登录管理器建立真实会话 | ✅ 已满足 | `graphical.target.wants/greetd.service`；greetd active；user 的 logind 会话在 seat0/tty1；登录链 greetd → cage → foot → tuigreet → start-hyprland（`/etc/greetd/autologin.toml` 为临时取证配置，重启回 tuigreet） |
| Q1.3 | Hyprland + Caelestia Shell 真实运行且无致命报错 | ✅ 已满足 | 进程实测：`Hyprland`（+watchdog）、`quickshell 0.3.2 -p …/caelestia-shell-1.0.0/share/caelestia-shell`；`hyprctl monitors` → HDMI-A-1 小米 2560x1440@59.95 focused；首启 `scheme.current` 红字报错已修（`scheme/current.lua` 链接生成），新截图中无报错条 |
| Q1.4 | 有「真实进桌面」的截图证据 | ✅ 已满足 | `docs/images/desktop-01-caelestia.png`（桌面全景，ab510eef…）、`desktop-02-apps.png`（五应用同屏，bc647f28…）、`desktop-03-lock.png`（锁屏，b71f9bd…），均 2560×1440；我逐张读图核对，白砚 00:36 也逐张过目 |
| Q1.5 | 部署前后系统始终可登录、可回滚 | ⚠️ 部分满足（稳定性缺陷） | ✅ 可登录：06:47 开机 → 06:53:57 greetd 为 user 建立 seat0/tty1 会话（pam_unix + keyring）→ Hyprland + quickshell(caelestia-shell) 运行，`hyprctl monitors` HDMI-A-1 小米 2560×1440、clients 五窗口；Gen 1（6.18.65）保留可回滚。⚠️ 不稳定：07:45:16–23 `amdgpu gfx_v8_0` 挂死（`ring gfx test failed -110` → **`device lost from bus!`** → `GPU Recovery Failed -19` → `crtc hw_done/flip_done timed out`），随后五窗口全部消失；07:53 计划内重启后 **SSH 会话初始化挂死**（sshd 在听、公钥认证通过、命令不执行，root/user 同症），至 09:5x 仍需 Human 物理断电重上电。稳定性结论与后续排查建议见 §六 |

## 二、问题 2：是否像 Human 以前文档那样，包含各种应用程序？

参照：Human 的 `Yoga-14-ILL10-20261128.zip`（50 个 md，x86 全量配置；清单转化见 `docs/06 §1.2` 与 `docs/07 §4`）。

| 编号 | 核对项 | 状态 | 证据 |
|---|---|---|---|
| Q2.1 | Human 清单已转化为可核对的应用/组件清单 | ✅ 已满足 | `docs/06 §1.2`（46+ 项应用）、`docs/07 §4`（进了什么/没进什么，全部 dry-run 实测），我逐项对照过 Human zip 原文 |
| Q2.2 | 仓库配方逐项声明了可用的应用 | ✅ 已满足 | `nixos/modules/desktop/apps.nix` + `nixos/modules/home.nix`：firefox 161、okular/gwenview/kate/kimageformats、qtengine、vlc、smplayer、mpv（无脚本）、7zz、file-roller、foot、fastfetch、btop、htop、micro、starship、eza、zoxide、direnv、jq、lazygit、bat、ripgrep、ydotool、grim/slurp/swappy、wl-clipboard、cliphist、fuzzel、gammastep、pwvucontrol、brightnessctl、ddcutil、lm_sensors、fish、docker 等；桌面栈 hyprland/quickshell/portal/greetd/tuigreet/cage/fcitx5/pipewire |
| Q2.3 | 目标机实装逐项核对 | ✅ 已满足 | 07:13 实时核对：闭包内 43 项关键组件全部在位（firefox/foot/kate/thunar/gwenview/okular/kimageformats/qtengine/vlc/smplayer/mpv/7zz/file-roller/fastfetch/btop/htop/micro/starship/eza/zoxide/direnv/jq/lazygit/bat/ripgrep/ydotool/grim/slurp/swappy/cliphist/fuzzel/gammastep/pwvucontrol/brightnessctl/lm-sensors/polkit-gnome/papirus/bibata/fcitx5/quickshell/hyprland/greetd/tuireet/cage/pipewire/v2raya）；#17 验收时 5 应用窗口实测在线（白砚 00:36 实时复核） |
| Q2.4 | ≥5 个应用真实启动且有截图 | ✅ 已满足 | `desktop-02-apps.png` 五应用同屏；`hyprctl clients` 实时 5 窗口（白砚 00:36 复核时仍在运行）；thunar 打开用户家目录（HOME 修复后） |
| Q2.5 | 不可用项列明原因与替代、归档负责卡 | ✅ 已满足（清单见下） | `docs/07 §4` 逐项写明实测原因；缺口归 Human 决策或后续卡 |

**Q2 缺口清单（如实列明，均非本次可自行补齐）**
- **qq / wechat / qqmusic**：nixpkgs 为 x86_64 预编译二进制，龙芯无包 → 需 Human 决策（AOSC 移植 / wine / web 版）
- **Chromium 系与 Electron 应用**（obsidian、google-chrome、android-studio 等）：Chromium 构建系统 `target_cpu` 无 loongarch64 → 浏览器用 firefox 替代
- **libreoffice**：依赖 openjdk-minimal-jre-21（龙芯无 openjdk 包）→ 办公套件暂缺
- **openjdk17/21、godot_4、android-studio**：平台不支持 / x86 预编译 → Godot/Android 开发环境暂不可行
- **localsend**（flutter 预编译）、**obs-studio**（meta 无 loongarch64）、**adw-gtk3**（dart-sass 预编译）、**yt-dlp**（deno）、**nix-ld**（_auxv 无 loongarch64）、**steam**（x86 客户端）：同上，见 docs/07 §4
- **hermes-agent / Firecrawl / ZeroTier**：范围待 Human 定，另立卡

**可选（已提供独立 flake 输出，非默认闭包）**：thunderbird、krita、telegram-desktop（`nixosConfigurations.loongarch64-heavy` / `packages.heavy-apps`；3A6000 上本地重编译数小时）。

## 三、问题 3：是否完整的构建系统、打包、编译配方上传 github？

| 编号 | 核对项 | 状态 | 证据 |
|---|---|---|---|
| Q3.1 | 配方完整：flake + 桌面模块 + v2rayA + 内核/工具链 + 补丁 + dots | ✅ 已满足 | 远端仓库实测：`nixos/modules/desktop/{hyprland,audio,fonts,input,apps,heavy-apps}.nix`、`nixos/modules/{kernel,home}.nix`、`nixos/modules/services/v2raya.nix`、`nixos/packages/{caelestia-shell,caelestia-cli,m3shapes,v2raya}/default.nix` + hm-module、`nixos/patches/utmp-raw-loongarch64.patch`、`nixos/dots/` |
| Q3.2 | 构建真正跑通（store path） | ✅ 已满足 | `docs/07`：`#16` 闭包 `/nix/store/ws4jfvci…`（BUILD_EXIT=0，22:39）；`#21` 增量重建 `/nix/store/i1smfjlw…`（BUILD_EXIT=0，23:25，v2raya 2.5.16）；两次 `nix flake check` 均 all checks passed；部署闭包 q1hhg5l1 = #21 闭包 + `mmap_rnd_bits=18` 一行修正（龙芯内核上限，已双侧同步） |
| Q3.3 | docs/06–09 全部在仓库 | ✅ 已满足 | 远端实测含 `docs/06-caelestia-probe.md`、`docs/07-caelestia-build.md`、`docs/08-caelestia-deploy.md`、`docs/09-upstream-feedback.md` 与三张截图 |
| Q3.4 | 远端与本地一致、匿名可访问 | ✅ 已满足 | 远端 HEAD = `098661219f24fff582bf98eaf3d4bf4fb6d60cd3`；远端 40 个文件 = 本地 `git ls-files` 40 个（零差异）；匿名 `curl https://github.com/HougeLangley/LoongArch64-NixOS` → 200 |
| Q3.5 | 无 token、无明文口令入库 | ✅ 已满足 | `git log -p --all` 完整 token 形态（`ghp_[A-Za-z0-9]{36}` / `github_pat_…`）命中 0；工作区对 Human 指定明文口令的搜索 0 命中（口令值不写入任何文档）、全历史 0 命中（docs/08 原稿曾有明文一行，知微预检后改为占位符） |
| Q3.6 | v2rayA 为官方上游最新版（Human 22:58 追加要求） | ✅ 已满足 | 仓库 `nixos/packages/v2raya/default.nix` 从 `github.com/v2rayA/v2rayA` tag `v2.5.16` 构建（2026-11-18 上游最新 release）；我在目标机用 `nix derivation show` 实取：drv 的 src URL = `…/v2rayA/v2rayA/archive/refs/tags/v2.5.16.tar.gz`，Go 标记 `conf.Version=2.5.16`；部署闭包内 `v2raya.service` → `v2raya-2.5.16/bin/v2rayA` |

## 四、问题 4：是否把构建/编译/打包的成功经验反馈给上游？

| 编号 | 核对项 | 状态 | 证据 |
|---|---|---|---|
| Q4.1 | docs/09 有反馈清单（上游/形式/链接/问题/复现） | ✅ 已满足 | `docs/09-upstream-feedback.md`（54 行）：8 条 issue、6 个上游、失败记录、待核实项（含已定稿的 mmap_rnd 一条）、后续计划 |
| Q4.2 | ≥2 个不同上游收到实质反馈 | ✅ 已满足（8 条 / 6 上游） | 见下 |
| Q4.3 | 链接实际可访问、内容实质 | ✅ 已满足（我逐条 API 验证） | 全部 HTTP 200、标题正确、状态 open；2 条已有上游回复 |
| Q4.4 | 被拒/待跟进事项如实记录 | ✅ 已满足 | upsuper/utmp-rs 归档 403 → 改提 tuigreet #261；mmap_rnd_bits 待机器恢复核实后定稿 |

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
| 用 tmux 执行长命令 | ✅ | docs/02/07/08 均记录 tmux 会话（build16、hashloop、deploy17、ezaretry） |
| 最新内核/编译器/工具链 | ✅ | 内核 7.3.6（`linuxPackages_latest`）、gcc 16.2.0、clang 21.1.8、go 1.27.4、rustc 1.99.1（docs/07 §3） |
| 找不到包时找 AOSC OS 补丁 | ✅（按需） | 实际用到的是自写补丁 `utmp-raw-loongarch64.patch`（tuigreet）；AOSC 路线作为缺口建议写进 docs/07 §4（qq/wechat 等） |
| root/user 密码按 Human 指定值、明文不入库 | ✅ | 哈希写入 `nixos/modules/users.nix`；docs/08 已改占位符；全库与历史明文 0 命中；root SSH 仍仅密钥 |
| v2rayA 上游真实构建 | ✅ | 见 Q3.6（2.5.16 官方源码构建） |
| 密码/SSH 由团队管理并记录决定 | ✅ | root SSH 仅密钥（`PermitRootLogin prohibit-password`），理由见 docs/07 §10 |

## 六、遗留事项（不影响 Q3/Q4 判定，但影响完整验收）

1. **目标机稳定性（当前最大遗留）**：三段状态已入档——① 00:49–06:46 整机离线（原因未定，Human 夜间关机为候选之一）；② 06:47 恢复，07:13 我完成桌面实时复核（Q1.5/Q2.3 证据来源）；③ **07:45:16 amdgpu gfx_v8_0 挂死**（`device lost from bus!`、`GPU Recovery Failed -19`、`crtc hw_done/flip_done timed out`，五窗口随之消失），07:53 计划内重启后 **SSH 会话建立挂死**（sshd 在听、公钥认证通过、命令不执行，root/user 同症），至 09:5x 未恢复、需 Human 物理断电重上电。与 23:59:49、00:21:06 两次 Hyprland 崩溃可能同族。**排查建议**：回滚 Gen 1（6.18.65）对比、观察 amdgpu 参数（如 `gpu_recovery`/`dc=0`）、查 AOSC 龙芯补丁与内核 7.3.6 amdgpu 回归、检查散热/供电；恢复后补记 docs/08 并以补记为准。
2. **Q2 缺口需 Human 决策**：qq/微信等 13 类不可用项（清单见上），团队无法自行补齐。
3. **v2rayA 端到端**：服务 active、2.5.16、Web 2017 返回 200；代理数据面需 Human 首启时在 Web 界面建号并导入自己的订阅/节点（团队无法替 Human 配置私有节点）。
4. **Hyprland 0.57.2 崩溃两次**（23:59:49、00:21:06，`CXCursorManager::themePaths`），崩溃报告留机；已作为 #18 上游反馈素材，稳定运行待持续观察。
5. **首启提示**：scheme 初始化需 `caelestia scheme set`（docs/08 §3.5 已写），建议后续做进 HM activation（归配方层）。
6. **README 门面截图**：现用 `desktop-03-lock.png` 作首图，`desktop-01/02` 放正文；知微对 01/02 的弹窗仍有更高要求，机器恢复后可重拍替换。

## 七、核对过程记录（可复跑）

```bash
# 1) 仓库侧（GitHub，无需 token 即可复跑匿名部分）
git -C ~/LoongArch64-NixOS ls-files | wc -l                     # 40
git -C ~/LoongArch64-NixOS log --oneline -3                     # 0986612 → 5fc2a67 → 435e111
curl -s https://github.com/HougeLangley/LoongArch64-NixOS -o /dev/null -w '%{http_code}\n'   # 200
curl -s https://api.github.com/repos/HougeLangley/LoongArch64-NixOS/git/trees/0986612?recursive=1 \
  | python3 -c 'import json,sys; print(len([t for t in json.load(sys.stdin)["tree"] if t["type"]=="blob"]))'  # 40

# 2) 上游链接（逐条）
for u in tuigreet/tuigreet/issues/261 jeremy-rifkin/cpptrace/issues/339 caelestia-dots/cli/issues/194 \
         caelestia-dots/shell/issues/2366 v2rayA/v2rayA/issues/2157 \
         loongson-community/nixpkgs/issues/18 loongson-community/nixpkgs/issues/19; do
  curl -s -o /dev/null -w "%{http_code} $u\n" https://api.github.com/repos/$u
done

# 3) 敏感串
git -C ~/LoongArch64-NixOS log -p --all | grep -cE 'ghp_[A-Za-z0-9]{36}'    # 0
grep -rl '<Human 指定密码>' ~/LoongArch64-NixOS --exclude-dir=.git | wc -l   # 0（口令值不入库；按需用变量 $HUMAN_PASSWORD）

# 4) 机器侧（需目标机在线）
ssh root@192.168.50.14 'uname -r; systemctl is-active greetd v2raya sshd; nix-env --list-generations -p /nix/var/nix/profiles/system | tail -2'
# 会话内：
#   hyprctl monitors / hyprctl clients
#   XDG_RUNTIME_DIR=/run/user/1000 HYPRLAND_INSTANCE_SIGNATURE=... hyprctl clients
```
