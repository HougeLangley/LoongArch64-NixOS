# 04 — GitHub 仓库与推送记录

- 日期：2026-11-28
- 执行：观澜（业务），关联任务 #11（死锁替身卡，替代原链 #5）
- 仓库：<https://github.com/HougeLangley/LoongArch64-NixOS>

## 1. 仓库信息

| 项 | 值 |
|---|---|
| 仓库 URL | <https://github.com/HougeLangley/LoongArch64-NixOS> |
| 可见性 | 公开（`private=false`，`visibility=public`） |
| 默认分支 | `main` |
| 创建时间 | 2026-11-28T09:40:31Z（北京时间 17:40:31） |
| 创建方式 | GitHub API `POST /user/repos`，使用总卡 #1 中 Human 提供的 token |
| 仓库描述 | 在龙芯（LoongArch64）机器上从零构建并安装 NixOS 的可复用配方与实测记录 |
| 是否 auto_init | 否（仓库先建成空仓库，内容由首次推送带入） |

## 2. 推送结果

首次推送的提交与输出（摘录）：

```
$ git init -b main
$ git add -A
$ git commit -m "初始化仓库：LoongArch64 NixOS 配方、构建与安装实测记录、使用文档"
[main 9ce018a] 初始化仓库：LoongArch64 NixOS 配方、构建与安装实测记录、使用文档
 13 files changed, 1807 insertions(+)

$ git push https://x-access-token:***@github.com/HougeLangley/LoongArch64-NixOS.git main
 * [new branch]      main -> main
PUSH_EXIT=0
```

| 项 | 值 |
|---|---|
| 首次提交 | `9ce018a57b7ddc08744afb976b1f67c4d2bb2b2b`（短号 9ce018a） |
| 提交时间 | 2026-11-28 17:41:32 +0800 |
| 改动规模 | 13 个文件，+1807 行 |
| 远端 main 头 | `GET /repos/HougeLangley/LoongArch64-NixOS/git/refs/heads/main` → sha `9ce018a57b7ddc08744afb976b1f67c4d2bb2b2b` |

第二次提交（本文件 `docs/04-github.md` 入库）在首次推送之后完成，提交信息为「docs: 记录 GitHub 仓库与推送结果」。

之后的**收尾提交**在第二次推送基础上追加，共两批：

| 批次 | 提交 | 内容 |
|---|---|---|
| 第一批 | `03ab7db`（03ab7db23a7a0709ea6dfbdf07c503d2021f6cb5） | 本文件 §5 敏感信息审计改用完整 token 形态并补口令轮换说明；`docs/05-acceptance.md` 验收核对表入库；`nixos/README.md` 补 ESP 每代占用口径（白砚 #10/#11 验收备忘 b/d） |
| 第二批 | `97adcee`（97adcee…，见下） | `README.md` 目录树补 `docs/04-github.md`、`docs/05-acceptance.md`、`nixos/README.md` 三行；README 与 `docs/00-overview.md` 的 ESP 口径统一为「实测每代约 49 MB，按 100 MB 保守估算」（白砚 #10 验收备忘 a/b） |

两次收尾提交的推送输出分别为 `d452bc0..03ab7db  main -> main` 与 `03ab7db..97adcee  main -> main`（PUSH_EXIT=0）。

### 2026-11-30 补推：#38/#39/#41 已验收产物入库（四件套部署 / DSH 启动器 / 144Hz）

| 项 | 值 |
|---|---|
| 提交 | `74be484`，2026-11-30 17:5x +0800 |
| 内容 | `docs/08` §13 四件套部署与验证（355 行）、`docs/07` §13 DSH 可行性 + 「高刷（144Hz）」小节（787 行）、`docs/09` §7/§8（94 行）、`docs/11` §3.5（143 行）、`nixos/dots/hypr-user.lua` 改 `2560x1440@144`（#41 实测 143.981）、`nixos/README` 同步、`nixos/packages/dsh-launcher` 与 flake/apps/heavy-apps 接线、三张实机截图（38-four-apps / 39-dsh-launcher / 41-desktop-144hz） |
| 推送输出 | `1418756..74be484  main -> main`，PUSH_EXIT=0 |
| 验证 | 匿名 clone：HEAD=74be484、**63 文件 = 本地 git ls-files 63**；docs/07/08/09/11、hypr-user.lua、dsh-launcher 与本地逐字节一致（hypr-user.lua 实测 `mode = "2560x1440@144"`，与根 README 警告一致）；全历史口令 0、token 0；仓库页 200 |

说明：本轮把 #38（四件套部署）、#39（DSH 启动器）、#41（144Hz）三张已验收卡的产物一次入库，同时消除了「README 写 @144 而配方仍 @59.95」的不一致窗口。

### 2026-12-02 项目进展全面同步（#65）

| 项 | 值 |
|---|---|
| 提交 | `ce6b531`（nixos 配方与补丁）+ `6547049`（README/docs/图片） |
| 推送 | `bca31eb..6547049  main -> main`，PUSH_EXIT=0 |
| 内容 | cache-node/harmonia 与定时器、gpu-amd DPM、内核 7.3.7、laptop 打包机配置、nix/home/desktop 更新、LibreOffice 与 linux-kernel-org 包、DSH 补丁规范化（作者行占位）；docs/12–14 新增，docs/07/08/09/11 更新，README 全面更新；11 张新截图 |
| 验证 | 匿名 clone：HEAD=6547049、**107 文件 = 本地 ls-files 107**；README/12/13/14/kernel.nix/cache-node.nix/补丁逐字节一致；全历史五口径 0（用户名/口令/token/私钥/公钥实体）；仓库页 200；docs/images 39 张 |
| 备注 | 提交前把 dsh 补丁 `From:` 作者行改为占位（`LoongArch64-NixOS contributors`），避免用户名出现在公开仓库 |

### 2026-12-01 40-* 脱敏图入库（#50 收尾）

| 项 | 值 |
|---|---|
| 提交 | `17b9c9d`，2026-12-01 01:5x +0800 |
| 内容 | `docs/images/40-*.png` 六张（青岚 #50 脱敏版：Kate 面包屑与 Thunar 侧栏书签用底色融合框遮盖）；`docs/08` §15.3 的「图像待补」改回实际引用 |
| 推送输出 | `6ccbb8f..17b9c9d  main -> main`，PUSH_EXIT=0 |
| 验证 | 匿名 clone：HEAD=17b9c9d、**85 文件**；六张图 md5 与 #50 报告逐一一致；全历史五口径 0；仓库页 200 |
| 门禁 | 逐张裁图放大复验：Kate 面包屑行全覆盖、Thunar「计算机/最近/回收站/设备」保留但 home 书签已遮；foot 无提示符残留 |

### 2026-12-01 收尾批次：#46 上游第二轮 + #40 输入法 + #47 WPS 诊断（#49）

| 项 | 值 |
|---|---|
| 提交 | `295b3b8`，2026-12-01 00:4x +0800 |
| 内容 | `docs/09` 125 行版（tuigreet#261 关闭事实与三条沟通教训、#1653 维护者往来与 Human 拍板待定、9 条状态表、§9 第二轮记录）；`docs/07` WPS 新建文档 hang 诊断（根因一已修 / 根因二未解）；`docs/08` §15 输入法修复验证 + 40-* 截图标注「图像待补」；`nixos/packages/liblol` 补 AOSC gcc-runtime-16（避免 nixpkgs libstdc++ 双加载器导致 WPS 多线程崩溃）；`docs/images/47-newdoc-after-liblol-fix-still-hangs.png` |
| 推送输出 | `186edfd..295b3b8  main -> main`，PUSH_EXIT=0 |
| 验证 | 匿名 clone：HEAD=295b3b8、**79 文件 = 本地 git ls-files 79**；docs/07/08/09 与 liblol 逐字节一致；**五口径全历史 0**（用户名/口令/token/私钥/公钥实体）；仓库页 200 |
| 图像 gate | `docs/images/40-*.png` 六张**不入库**（含目标机用户名，入库前被 gate 拦截，待重截脱敏后补）；`47-*` 三张入库，逐张核验无用户名/密钥 |

### 2026-11-30 DSH 原生运行成果同步与最终推送（#45）

| 项 | 值 |
|---|---|
| 提交 | `ffe541e`，2026-11-30 21:4x +0800 |
| 内容 | README / overview / docs/10 的 DSH 原生运行说明与 Q6 五项核对；docs/07 §14、docs/08 §14/§15、docs/11 §3.5、docs/09 §8 的 #43/#44 记录与上游 PR 待提状态；`nixos/patches/dsh-node-addon-loongarch`（9 文件）+ `nixos/scripts/{apply-local-identity,check-identity-before-switch}.sh` + dsh-launcher token 逻辑 + input/users 接线；docs/images 新增 43-*/44-* 五张实机截图 |
| 推送输出 | `75aa602..ffe541e  main -> main`，PUSH_EXIT=0 |
| 验证 | 匿名 clone：HEAD=ffe541e、**76 文件 = 本地 git ls-files 76**；README/overview/docs/07/08/09/10/11 与补丁脚本均与本地逐字节一致；**文本五口径全历史 0 命中**（用户名/口令/token/私钥/公钥实体）；仓库页 200 |
| 图像脱敏 | 19 张截图逐张人工复核：5 张含用户名的旧图（desktop-02/03、39-dsh、25-thunar-before/after）已用底色融合框遮盖「完整用户名 + 截断前缀 + 路径栏 + 提示符」；其余 14 张确认干净 |


**返工记录（同日晚）**：白砚验收指出两处图像残留——`desktop-02` 右下 Dolphin「位置」侧栏 home 书签 `hough…`（上轮只遮了 Thunar 侧栏）、`39-dsh` 终端提示符行（经像素统计确认该区域已是纯遮盖色，为一次性消灭争议改为整窗覆盖）。补救提交 `3b04920`：desktop-02 补遮 Dolphin 书签、39 整窗覆盖终端、25-thunar 两张侧栏框扩宽；自检清单固化为四项（提示符行/侧栏书签/路径栏/窗口标题），公钥正则补 `AAAA...` 三点变体。

**历史图片说明**：早期提交里仍有未脱敏的旧截图（图片像素无法被文本扫描或 `git filter-repo` 的文本路径识别）；本仓库当前版本已全部脱敏。若需连历史一并清除，需单独的「含图片的历史重写」动作（会改变全部提交哈希、所有协作者需重新 clone），由 Human/主理人决定。

### 2026-11-30 五款应用文档同步（#37 首版）

| 项 | 值 |
|---|---|
| 提交 | `b11c317`，2026-11-30 14:5x +0800 |
| 改动 | `README.md`（新增「五款国内常用应用」小节 + 缺口清单移除已支持的 QQ/微信）、`docs/00-overview.md`（新增 §8.6 liblol 兼容层、§8.7 已知限制更新、排错索引补 3 条）、`docs/10-desktop-acceptance.md`（新增 Q5 五款应用核对表 Q5.1–Q5.7，证据为 #34 实机截图与 lsmod） |
| 推送输出 | `7e90fe0..b11c317  main -> main`，PUSH_EXIT=0 |
| 验证 | 匿名 clone：HEAD=b11c317、58 文件、三份文档与本地逐字节一致；全历史口令 0、token 0；仓库页 200 |

说明：Q5.5（la_ow_syscall 重启后自动加载）标注「test 激活已验证、重启自加载待 #36 部署确认」；#36 交付后再做一次微更新。

### 2026-11-30 补推：#30/#31/#32/#34 已验收产物入库

| 项 | 值 |
|---|---|
| 提交 | `c97b6d2`，2026-11-30 13:4x +0800 |
| 内容 | `docs/11-app-research.md`（五款应用调研，含 packages/ 路径更正与 deepseek 短期不可行结论）、`docs/07`（§12 五款配方：liblol/la_ow_syscall 模块签名/telegram clang 构建）、`docs/08`（§11 显示器固化部署验证）、`docs/09`（§6 上游 8 条跟进）、`nixos/packages/{wechat,qq,wps-office,la-ow-syscall,liblol}`（五个新包）+ `nixos/modules/kernel.nix` 模块加载 + `heavy-apps` 接线 + flake 六包输出、`docs/images/`（32-* 显示器实拍、34-* 微信/QQ/WPS/telegram 实机截图） |
| 推送输出 | `e431c74..c97b6d2  main -> main`，PUSH_EXIT=0 |
| 验证 | 匿名 clone：HEAD=c97b6d2、58 文件 = 本地 git ls-files 58；docs/07/08/09/11、nixos/flake.nix、kernel.nix、packages/wechat 均逐字节 SAME；全历史口令 0、token 0；仓库页与 docs/07、docs/11 raw 均 200 |

说明：本提交为「已验收内容追平」——#30/#31/#32/#34 均已由白砚验收，内容零改动入库；#36（部署验证）与 #37（五款文档同步与最终推送）的增量留待其交付后再推。

### 2026-11-29 显示器配置警告推送（#29 内容 + README 必读）

| 项 | 值 |
|---|---|
| 提交 | `7f817d9`，2026-11-29 21:2x +0800 |
| 提交信息 | `配方：显示器模式写死提示（#29）+ README 必读警告` |
| 改动 | 4 文件：`docs/07-caelestia-build.md`（新增「显示器配置（必读）」章节 + 构建结果，599 行）、`nixos/dots/hypr-user.lua`（`hl.monitor` 写死说明注释）、`nixos/README.md`（顶部警告）、`README.md`（开头 4 行必读警告，含锚点链接） |
| 推送输出 | `8b9437b..7f817d9  main -> main`，PUSH_EXIT=0 |
| 验证 | 匿名 clone：HEAD=7f817d9、47 文件、4 文件与本地逐字节一致；GitHub 渲染后锚点 id 实测存在（`user-content-显示器配置必读照搬配方前先改这一行`）；全历史口令 0、token 0；仓库页 200 |

说明：本提交只含 #29 的显示器提示内容与 README 警告；`docs/09`（#30 上游跟进）未包含，留待 #30 推送。

### 2026-11-29 docs/10 终版入库（#28，总卡 #14 终验前最后一次）

| 项 | 值 |
|---|---|
| 提交 | `17086ad`，2026-11-29 19:5x +0800 |
| 提交信息 | `docs/10 终版：全量核对 + 配方入库收尾` |
| 改动 | `docs/10-desktop-acceptance.md`（127 行）：Q3.1/Q3.2 补「#25 配方已随 d9f43e1 入库、j77fcska 源码公开可查」；Q3.4 更新为远端 HEAD d9f43e1、47 文件 = 本地 ls-files；Q3.5 记录 fab1926 已 purge 且未回到任何 ref；核对命令时点更新 |
| 推送输出 | `d9f43e1..17086ad  main -> main`，PUSH_EXIT=0 |
| 验证 | 匿名 clone：HEAD=17086ad、47 文件、docs/10 与本地逐字节一致；全历史口令 0、token 形态 0；仓库页与 docs/10 raw 均 200 |

### 2026-11-29 收尾推送（#24：全量核对表 + 门面截图 + 运行事件补记）

| 项 | 值 |
|---|---|
| 提交 | `c72ba85`，2026-11-29 19:2x +0800 |
| 提交信息 | `docs: 收尾——全量核对表 + 门面截图 + 运行事件补记` |
| 改动 | 9 个文件，+126 / −50：`docs/10-desktop-acceptance.md`（全量版 127 行/20 项，Q1.4 终态哈希、Q1.5 代次 3 实测、Q2.3 扩到 48 项、Q4 8 条）、`docs/08-caelestia-deploy.md`（§9 事件补记 + §9.6 截图终态数字，269 行）、`README.md` / `docs/00-overview.md`（门面图改为 desktop-01 主图 + desktop-02 五应用）、`docs/images/desktop-01/02` 替换为门禁通过版、新增 `docs/images/25-*.png` 三张 #25 过程图 |
| 推送输出 | `b975c92..c72ba85  main -> main`，PUSH_EXIT=0 |
| 验证 | 独立 clone：HEAD=c72ba85、44 文件、README/overview/docs/08/10 与三张门面图均与本地逐字节一致；全历史 token/口令 0 命中；仓库页与 raw 截图/文档均 200 |

截图终态（门禁通过，README 引用）：

| 文件 | md5 | 大小 |
|---|---|---|
| `desktop-01-caelestia.png` | `50baa539beca70377a9ce45b340c5baa` | 1,311,128 B |
| `desktop-02-apps.png` | `1863a17627acbdb181042d14df7f9969` | 871,995 B |
| `desktop-03-lock.png` | `075228238b31a62a1c55bdbad72cc0b9` | 335,269 B |

### 2026-11-29 验收核对表更新（#24 第二次推送）

| 项 | 值 |
|---|---|
| 提交 | `4dffbe2`，2026-11-29 09:5x +0800 |
| 提交信息 | `docs: 验收核对表更新——Q1.5 如实标为部分满足（GPU 稳定性缺陷）、Q2.3 实装核对完成` |
| 改动 | `docs/10-desktop-acceptance.md`（122 行）：Q1.5 改为「⚠️ 部分满足」并记录 07:13 可登录 / 07:45 amdgpu 挂死 / 07:53 起 SSH 会话挂死的时间线；Q2.3 改为「✅ 已满足」（07:13 闭包内 43 项逐项在位）；Q4 同步 8 条；遗留事项补机器稳定性三段状态与排查建议 |
| 推送输出 | `f4c86ef..4dffbe2  main -> main`，PUSH_EXIT=0 |

说明：本轮不替换门面截图（desktop-01/02 重拍依赖目标机恢复与 #22），截图相关项已在 docs/10 如实标注。

### 2026-11-29 收尾推送（#24 首版：验收核对表 + 运行事件补记）

| 项 | 值 |
|---|---|
| 提交 | `479d997`，2026-11-29 09:2x +0800 |
| 提交信息 | `docs: 收尾——验收核对表入库、运行事件补记、上游反馈 8 条` |
| 改动 | 5 个文件：`docs/10-desktop-acceptance.md`（新增，122 行）、`docs/08-caelestia-deploy.md`（§9 运行事件补记）、`docs/09-upstream-feedback.md`（8 条 issue）、`README.md` / `docs/00-overview.md`（上游条数 7→8） |
| 推送输出 | `0986612..479d997  main -> main`，PUSH_EXIT=0 |
| 验证 | 独立 clone：HEAD=479d997、41 文件、五个文件与本地逐字节一致；全历史 token 形态与明文口令 0 命中；仓库页与 `docs/10` raw 均 200 |

说明：门面截图 `desktop-01/02` 的重拍与 `docs/10` 中 Q1.5/Q2.3 的机器侧实测仍待目标机恢复后完成（属 #22/#23，另做一次小提交），本次不换图、不虚报。

### 2026-11-29 桌面成果推送（#19）

在收尾提交之后，把 caelestia 桌面相关成果一次性推送：

| 项 | 值 |
|---|---|
| 提交 | `5fc2a67`（短号，完整见 `git log`），2026-11-29 01:15:42 +0800 |
| 提交信息 | `docs: 补充 caelestia 桌面成果与配方（docs/06-09、真机截图、桌面模块）` |
| 改动规模 | 34 个文件，+2458 / −130；仓库文件数 15 → 40 |
| 新增文档 | `docs/06-caelestia-probe.md`、`docs/07-caelestia-build.md`、`docs/08-caelestia-deploy.md`、`docs/09-upstream-feedback.md`、`docs/images/`（3 张 2560×1440 真机截图） |
| 配方变更 | `nixos/modules/kernel.nix`（7.3.6）、`nixos/modules/desktop/*`、`nixos/modules/services/v2raya.nix`、`nixos/modules/home.nix`、`nixos/packages/*`（vendor caelestia 三包 + v2raya 2.5.16）、`nixos/patches/utmp-raw-loongarch64.patch`、`nixos/dots/*`、`configuration.nix` / `flake.nix` / `flake.lock` / `hardware-configuration.nix` |
| 文档更新 | `README.md` 新增「caelestia 桌面（已真实运行）」节与桌面 FAQ；`docs/00-overview.md` 新增 §8 桌面构建/部署/首次使用/排错；本文件补记本次推送 |
| 推送输出 | `435e111..5fc2a67  main -> main`，PUSH_EXIT=0 |

推送后验证（`git clone --depth 3` 独立拉取）：

- 远端 `HEAD` = `5fc2a67`，文件数 40；`docs/` 含 00–09 与 `images/`（3 张 PNG）；
- `README.md`、`docs/00-overview.md` 与本地工作区逐字节一致；
- 全历史与工作区扫描 `ghp_[A-Za-z0-9]{36}`、`github_pat_`、明文口令：0 命中；
- 仓库匿名访问 200（公开）。

## 3. 仓库目录清单（API 实测）

`GET /repos/HougeLangley/LoongArch64-NixOS/git/trees/9ce018a...?recursive=1` 返回 13 个文件、3 个目录节点（目录节点不计入文件数）：

```
README.md
docs/00-overview.md
docs/01-environment.md
docs/02-build.md
docs/03-install.md
nixos/README.md
nixos/configuration.nix
nixos/flake.lock
nixos/flake.nix
nixos/hardware-configuration.nix
nixos/modules/networking.nix
nixos/modules/nix.nix
nixos/modules/users.nix
```

目录节点：`docs/`、`nixos/`、`nixos/modules/`。

与本地 `git ls-files`（13 个文件）逐一对上，无遗漏、无多余。

## 4. 公开可访问验证

不携带任何凭据（匿名）实测：

```
$ curl -s -o /dev/null -w "%{http_code}" https://github.com/HougeLangley/LoongArch64-NixOS
200

$ curl -s https://api.github.com/repos/HougeLangley/LoongArch64-NixOS | grep -E 'visibility|default_branch'
"visibility": "public",
"default_branch": "main",
```

直连与经 host 的 v2rayA 代理（`http://127.0.0.1:20171`）均为 200。

## 5. token 与口令安全

- token 仅用于建仓与推送，**未写入任何文件**：推送时通过一次性 URL 传入，`.git/config` 里的 remote 保留不带凭据的地址 `https://github.com/HougeLangley/LoongArch64-NixOS.git`。
- 扫描按「完整 token 形态」做，避免把审计说明里的前缀字样误判成命中。正则：`ghp_[A-Za-z0-9]{36}` 或 `github_pat_[A-Za-z0-9_]{22,}`：
  - `git log -p --all | grep -cE '<上述正则>'` = **0 行**（全历史无 token）；
  - 工作区（排除 `.git`）`grep -rlE '<上述正则>'` 命中文件数 = **0**。
- 说明：本文与 `docs/05-acceptance.md` 的审计段落里会出现 `ghp_` 字样，那只是描述扫描方法用的模式串，不是凭据；按完整形态扫描已排除。
- `nixos/modules/users.nix` 中的 `initialHashedPassword` 是 SHA-512（`$6$`）哈希，属配方正常内容；初始明文密码从未写入仓库，设备上已于首启后修改（见 `docs/03-install.md` §6），并在 2026-11-28 因一次证据文本意外暴露而再次轮换（新值未写入任何文档）。
- 文档与配方中出现的 `user` 是登录用户名，不是口令。

## 6. 后续更新方式

- 仓库内容以本地工作区为准，本地目录 `/home/user/LoongArch64-NixOS` 就是仓库根目录。
- 更新流程：改文件 → `git add` → `git commit -m "说明改了什么"` → `git push origin main`（推送凭据由 Human 保管，不写入仓库）。
- 本仓库为公开仓库，任何人不需登录即可浏览与克隆。

## 6A. 隐私安全整改：历史重写与强制推送（#42，2026-11-30）

Human 指令：公开仓库中不得出现其真实用户名，且必须彻查并禁止私钥/公钥材料暴露。处置与验证：

| 步骤 | 内容 |
|---|---|
| 备份 | 重写前 `git clone --mirror` 做镜像备份（host 侧，不在仓库内） |
| 扫描（前） | HEAD：真实用户名 51 处 / 13 文件；公钥实体 2 行（`users.nix` 的 ed25519 + rsa，注释里另含邮箱与人名@主机名）；私钥全格式 0；`ghp_` token 0。全历史：用户名涉及 7 个提交，两把公钥各 1 个提交 |
| 重写 | `git filter-branch --tree-filter` 对全部提交的文本文件做 7 条替换（两把公钥整串→占位、邮箱→`user@example.com`、用户名→`user`、另一个人名/主机名→通用值），再 `reflog expire` + `gc --prune=now` |
| 工作树 | `users.nix`：`userName = "user"`、`adminKeys = [ ]` 并给出"在此填入你自己的公钥"指引（示例用省略写法，避免被公钥扫描误报） |
| 构建验证 | 目标机独立目录 `nix flake check` → all checks passed（以 `user` 为用户名的闭包成功构建）；toplevel 可评估 |
| 推送 | `git push --force` ×2（第二次清除示例注释里的截断假串）→ 远端 main `425d041`，29 个提交 |
| 终验（新 clone） | 全历史：用户名 0 / 公钥实体 0（含"任何 ssh-*-AAAA…"严格口径）/ 私钥全格式 0 / token 0 / 邮箱、人名 0；HEAD grep 0；匿名 200；本地 == 远端 |

边界与遗留：
- 公开仓库的用户名现为通用名 `user`，公钥为空；**已部署机器的本地副本不受影响**（仍用原用户名与原公钥）。以后若从公开仓库重建，须先回填自己的用户名与公钥，否则会创建新用户且无法 SSH 登录。
- GitHub 对已不可达的旧提交在一段时间内仍可能通过旧 SHA 直接访问（缓存）；如需彻底清除可联系 GitHub Support 执行 GC。
- 范围外发现（已上报 Human，未处置）：`users.nix` 中的密码 sha512-crypt 哈希属可离线爆破的凭据材料；docs 中的局域网 IP 与仓库 URL 中的账号名。

## 7. 复现（在新机器上重建本仓库）

```bash
git init -b main
git add -A
git commit -m "初始化仓库：LoongArch64 NixOS 配方、构建与安装实测记录、使用文档"
git remote add origin https://github.com/<你的账号>/<仓库名>.git
git push -u origin main
```

推送时按 GitHub 的提示输入 token 或使用 SSH 密钥；不要把 token 写进任何被提交的文件。
