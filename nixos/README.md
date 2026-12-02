# nixos/ — LoongArch64（龙芯）NixOS 配方：基础系统 + Caelestia 桌面 + v2rayA

> ⚠️ **照搬本配方前必读：显示器模式是写死的。** `dots/hypr-user.lua` 里有一行
> `hl.monitor({ output = "HDMI-A-1", mode = "2560x1440@144", ... })`（#41 起用 144Hz 高刷；不稳退 `@120`），这是本机那台小米 2560×1440 显示器的值。**高刷不是所有屏/线材都吃得住**——换机器除了分辨率，刷新率也要按你的显示器能力改这一行。
> 你的显示器 / 视频接口不同就要先改它：用 `hyprctl monitors` 查自己的输出名和模式（或解 EDID），改完再 rebuild。
> 不改的后果：轻则这行不生效，重则黑屏 / 显示器报「无信号、超范围」。查法、改法、黑屏后的三种恢复方法见
> [`../docs/07-caelestia-build.md` 的「显示器配置（必读）」](../docs/07-caelestia-build.md#显示器配置必读照搬配方前先改这一行)。


这是整套系统的「配方」：用 NixOS 官方的声明式写法描述一台龙芯机器应该长什么样，
`nix build` 一下就得到一个完整的系统闭包（可以装进硬盘启动）。在基础系统之上，这一版加了
Caelestia 桌面（Hyprland + quickshell shell）、v2rayA、最新内核与工具链。

## 目录

| 文件 / 目录 | 作用 | 改它的时机 |
|---|---|---|
| `flake.nix` | 入口：nixpkgs（龙芯社区分支）+ home-manager 两个输入；输出整机配置、vendor 的三个 Caelestia 包、安装工具 | 换 nixpkgs / home-manager 版本 |
| `flake.lock` | 锁定两个输入的精确提交（自动生成，务必一起提交） | `nix flake update` 时会变 |
| `configuration.nix` | 主配置：拼装硬件配置 + 各模块；主机名、时区；可选的 `heavy-apps` 特化 | 加模块 |
| `hardware-configuration.nix` | 磁盘分区、引导加载器、显卡（AMD RX 460 + 固件）、内核模块 | 换机器 / 改分区 |
| `modules/nix.nix` | Nix 设置 + Nix4Loong 龙架构二进制缓存 | 基本不用动 |
| `modules/networking.nix` | DHCP、防火墙、SSH（仅密钥） | 改固定 IP / 开端口 |
| `modules/users.nix` | 用户 `user` 与 root：SSH 公钥、密码**哈希**、所属组、fish | **换成你自己的用户名、公钥和密码哈希**（`scripts/apply-local-identity.sh`） |
| `modules/kernel.nix` | 最新内核（`linuxPackages_latest`）+ 最新 gcc/clang/go/rustc 工具链 | 换内核 |
| `modules/desktop/hyprland.nix` | Hyprland、greetd→cage→foot→tuigreet 登录链、门户、polkit、keyring、Thunar、Docker；内含 tuigreet 的龙芯补丁包装 | 改登录器 |
| `modules/desktop/audio.nix` | PipeWire | — |
| `modules/desktop/fonts.nix` | 中英文字体、Nerd Font、图标字体、fontconfig 默认 | 加字体 |
| `modules/desktop/input.nix` | fcitx5 中文输入法 + 环境变量 | — |
| `modules/desktop/apps.nix` | 应用清单（只含龙芯上实测能构建的；文件头列了排除项和原因） | 加应用 |
| `modules/desktop/heavy-apps.nix` | 可选：thunderbird / krita / telegram-desktop（本地编译数小时）；不在默认配置，走单独输出 `loongarch64-heavy` / `heavy-apps` | 按需 |
| `modules/services/v2raya.nix` | v2rayA：官方最新 release 的本地打包（经 `packages/v2raya` + overlay）+ NixOS 服务模块 | 升级 v2rayA 时改 `packages/v2raya` 的版本与哈希 |
| `packages/v2raya/default.nix` | v2raya 2.5.16 + 自带 v2raya_core 2.5.16，从官方 v2rayA/v2rayA 源码构建（2.5.x 不再用外部核心） | 同上 |
| `packages/wowtype/default.nix` | WowType 0.7.14：fcitx5 拼音输入法引擎 + 设置程序（vendor 上游 nix/package.nix，官方 tag 源码构建） | 升级时改 tag 与 narHash |
| `packages/firefox-zh-cn/default.nix` | Firefox + 官方 zh-CN 界面语言包（在包装层追加，不重编 Firefox） | 升级 firefox 时语言包 URL 自动跟随，哈希重算 |
| `packages/adw-gtk3-dark-compat/default.nix` | 名为 adw-gtk3-dark 的 GTK 主题 = Adwaita-dark（龙芯无 adw-gtk3） | — |
| `modules/home.nix` | home-manager 用户层：Caelestia shell、dots 安装与覆写、fcitx5 图标兜底 | 改用户级配置 |
| `packages/` | 从上游 vendor 的 `caelestia-shell` / `caelestia-cli` / `m3shapes` 表达式与 home-manager 模块（文件头写了来源 rev 与改动） | 跟进上游版本 |
| `patches/` | 龙芯移植补丁（目前：`utmp-raw` 加 loongarch64） | 上游合并后可删 |
| `dots/` | Caelestia dots 的两个 Lua 覆写 + fcitx5 键盘图标 | 改 Hyprland 个人配置 |

## 技术路线（为什么这样选）

- **nixpkgs**：`github:loongson-community/nixpkgs` 的 `loong-master` 分支（龙芯社区 / Nix4Loong 项目），
  官方 nixpkgs 对 `loongarch64-linux` 只是 Tier 3。锁定的提交见 `flake.lock`。
- **二进制缓存**：`cache.nix4loong.cn`（+ 南京大学镜像），公钥 `cache.nix4loong.cn-2`。再加上**本项目自己的缓存** `https://loongarch64nix.homebrewloongarch64.site/cache`
  （龙芯笔记本 3A6000 打包机持续构建并签名，经分发服务器 HTTPS 提供；公钥 `loongarch64nix-cache-1:dyh4+oDJs84HY7t3oK6erXfg1BSZtdQORzBTeFDgs5I=`）。
  `nixos/modules/nix.nix` 已配好两者；站点与接入说明见 https://loongarch64nix.homebrewloongarch64.site ，细节见 `docs/13-binary-cache.md`。
  构建/安装时建议 `--option substituters "https://cache.nix4loong.cn https://mirrors.nju.edu.cn/nix4loong/store https://loongarch64nix.homebrewloongarch64.site/cache"
  --option trusted-public-keys "cache.nix4loong.cn-2:ezZrinY0iBgG5wY+KJOATVPjtNQnQI3skCWrur4rnPk= loongarch64nix-cache-1:dyh4+oDJs84HY7t3oK6erXfg1BSZtdQORzBTeFDgs5I="`：
  官方 cache.nixos.org 没有龙架构包，而且在某些网络下高并发会超时拖慢构建。
- **Caelestia 三包走 vendor 而不是上游 flake**：上游 flake 用 `systems.flakeExposed` 决定输出平台，
  在它自己锁定的官方 nixpkgs 下没有 loongarch64-linux；把表达式拿进来用本地 `pkgs.callPackage` 构建，
  不受它的 nixpkgs 输入限制，也省掉 git.outfoxxed.me 等额外输入的拉取。改动点见各文件头。
- **quickshell / hyprland 用 nixpkgs 自带包**（0.3.2 / 0.57.2，都命中龙芯缓存）。
- **内核 7.3.6（`linuxPackages_latest`）**，工具链 gcc 16.2.0 / clang 21.1.8 / go 1.27.4 / rustc 1.99.1——都是 loong-master 现值。
- **v2rayA**：`packages/v2raya` 从官方仓库 v2rayA/v2rayA 的最新 release（v2.5.16，2026-11-18）源码构建，同时产出主程序和 2.5.x 自带的
  `v2raya_core`（基于 xray-core），overlay 让 `services.v2raya` 模块直接用它；nixpkgs 自带的 2.2.7.5 + 外部 v2ray 核心模型已被替换。

## 构建（在龙芯机器上，长命令放 tmux）

```bash
cd nixos
tmux new -s build
nix build . --out-link /root/result-desktop --print-build-logs \
  --option substituters "https://cache.nix4loong.cn https://mirrors.nju.edu.cn/nix4loong/store https://loongarch64nix.homebrewloongarch64.site/cache"
  --option trusted-public-keys "cache.nix4loong.cn-2:ezZrinY0iBgG5wY+KJOATVPjtNQnQI3skCWrur4rnPk= loongarch64nix-cache-1:dyh4+oDJs84HY7t3oK6erXfg1BSZtdQORzBTeFDgs5I="
readlink -f /root/result-desktop      # 系统闭包的 store path
nix flake check
```

首次构建会在本地编译 Hyprland 栈、v2ray/v2raya、quickshell、Caelestia 三包等（3A6000 上实测约 2.5 小时含排障，
纯编译约 1.5 小时）；之后再构建基本只做系统装配，几分钟。可选重件：`nix build .#heavy-apps`（数小时）。
实测闭包（#25 后）：1802 个路径 / 20.0 GB，内核 7.3.6，v2raya 2.5.16，WowType 0.7.14；详见 `../docs/07-caelestia-build.md`。

显示器模式：固定为 HDMI-A-1 2560x1440@144（#41 起；原生最高分辨率 + 高刷，不稳退 @120；换机器必改，见上方警告与 docs/07「显示器配置（必读）」）。
旧世界 ABI 兼容层与国产应用（#30 调研 → #34 落地；调研报告见 `../docs/11-app-research.md`，配置说明见 `../docs/07-caelestia-build.md` §12）：
- `packages/la-ow-syscall`（AOSC 的内核模块，给新世界内核补旧世界系统调用）**进主系统**，由 `modules/kernel.nix` 配置随启动加载（Human 2026-11-30 批准）；
- `packages/liblol`（AOSC 的用户空间预加载库）；`packages/{qq,wechat,wps-office}`（腾讯 / 金山官方 LoongArch64 .deb 重打包，可执行文件改由 liblol 的加载器启动）**进 heavy 变体**（`modules/desktop/heavy-apps.nix`，与 telegram-desktop 一起；thunderbird / krita 暂缓——前者龙芯需数小时本地编译且被 rustc 偶发 SIGBUS 打断，后者依赖 mlt 在龙芯 configure 失败——见该文件注释）；
- `telegram-desktop`（`flake.nix`：nixpkgs 源码构建，**clang 21.1.8 stdenv**——GCC 16.2 / 15.3 在龙芯上编它各崩过一次（位置互不相同，像持续高负载下编译器不稳定），换 clang 后一次编过；并关掉 tlottie 的计时类单测）。
官方龙芯包都是「旧世界」ABI，新世界系统上直接运行会报 `GLIBC_2.27 not found`——没有这个内核模块 + liblol 就跑不起来。
构建单个：`nix build .#wechat-loongarch64` / `.#qq-loongarch64` / `.#wps-office-loongarch64` / `.#la-ow-syscall` / `.#liblol` / `.#telegram-desktop`。
- `patches/dsh-node-addon-loongarch/`（#43）：让 DeepSeek Harness 在龙芯原生运行的补丁与安装脚本——LoongArch64 版 getter 机器码解码器
  （`apply.py` 打到 dsh-node-addon-require-builtin a58d359）+ `install.sh`（源码构建 → 组装 `node-addon-require-builtin-linux-loong64-gnu` 平台包 → 装进 DSH 的
  node_modules）。DSH 本体用 `npm install -g @deepseek-ai/dsh --prefix ~/.local` 装（node ≥ 24.22.3），桌面入口是 `dsh-launcher`（「DSH」图标，独立 Firefox 应用窗口）。

界面语言：系统与应用（Thunar / Kate / Okular / Gwenview / fcitx5 配置工具）为简体中文；Firefox 通过官方 zh-CN 语言包中文化。
输入法：fcitx5 默认输入法列表 键盘 / 拼音 / WowType，开箱即用；GTK 深色主题为 Adwaita-dark（以 adw-gtk3-dark 之名提供），Thunar 深色模式可读。

## 部署（已装好 NixOS 的机器上）

```bash
# 先在 test 模式验证（立即生效但不设为默认启动项），确认能登录再固化
sudo nixos-rebuild test --flake /root/nixos#loongarch64 \
  --option substituters "https://cache.nix4loong.cn https://mirrors.nju.edu.cn/nix4loong/store https://loongarch64nix.homebrewloongarch64.site/cache"
  --option trusted-public-keys "cache.nix4loong.cn-2:ezZrinY0iBgG5wY+KJOATVPjtNQnQI3skCWrur4rnPk= loongarch64nix-cache-1:dyh4+oDJs84HY7t3oK6erXfg1BSZtdQORzBTeFDgs5I="
sudo nixos-rebuild switch --flake /root/nixos#loongarch64    # 固化为默认
sudo nixos-rebuild switch --rollback                          # 回滚到上一代
```

全新安装（分区挂到 /mnt 后）：`nix run .#nixos-install -- --root /mnt --flake .#loongarch64 --no-root-passwd`。
完整记录见 `../docs/02-build.md`（基础系统）、`../docs/03-install.md`（安装）、`../docs/07-caelestia-build.md`（桌面）。

## 换成你自己的

1. `modules/users.nix`：改 `userName`、`adminKeys`（你的公钥）、`passwordHash`（`openssl passwd -6` 生成）。
   推荐用脚本：在目标机本地准备身份文件（`{"userName": "...", "authorizedKeys": ["ssh-ed25519 AAAA... 你@主机"], "passwordHash": "$6$..."}`），
   `bash scripts/apply-local-identity.sh <部署副本> <identity.json>` 一键套上，再 `bash scripts/check-identity-before-switch.sh <部署副本>` 自检。
   **不要拿默认配置直接 nixos-rebuild**：默认用户名是 `user`、公钥为空，远程部署会创建新用户且 SSH 当场无法登录（我们在 2026-11-30 踩过，只能物理重启回滚）。
2. `dots/hypr-user.lua` / `hypr-vars.lua`：你的 Hyprland 个人配置（显示器、输入法、自启程序）。
3. `modules/desktop/apps.nix`：加你需要的应用（注意文件头列出的龙芯不可用项）。
4. `configuration.nix`：改 `networking.hostName`。
