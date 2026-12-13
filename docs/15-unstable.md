# 15. NixOS-Unstable 跟进：第一阶段可行性与规划（2026-12-02）

> 目标（Human 原话要点）：软件包跟进 NixOS-Unstable 上游；配方与补丁按 NixOS 官方打包规范管理到
> GitHub；VPS 建一个源是 NixOS-Unstable 的独立分发源（不与现有源相混）；发布严格检查依赖完整性；
> 用 tmux 后台构建 + 定时巡检降低 token 消耗，「整个工程量巨大，步步为营」。
>
> 本阶段边界：只做评估与设计，**不做批量构建**。文中所有数字都标注测量方法、测量机器与时间；
> 没实测的给方法，不填猜测值。

## 15.1 结论摘要（先看六条）

1. **包集缺口不是主要矛盾**：nixpkgs-unstable 与 loong-master（我们的基线）按同一目标平台
   `loongarch64-linux` 求值，顶层属性 28,928 vs 28,897，公共 28,895，只差 33 / 2 个。真正要解决的是
   「能不能在龙芯上构建成功」与「能不能持续跟住上游」，不是补几个包。
2. **上游节奏很快**：nixos-unstable 分支 head 是 12-01 01:18（UTC），loong-master fork head 是
   12-01 22:36（UTC），21 小时内上游 master 净增约 316 个提交（另有 9 条龙芯补丁）。我们目前锁定在
   11-27 的 rev，4 天就落后约 325 个提交。**跟进必须自动化，靠人工同步跟不上。**
3. **路线是「跟随 loong-master + 自建缓存」**：loong-master 由龙芯社区维护、与上游同步很紧
   （fork 窗口内只有 9 条逐包小补丁），我们不需要另维护一棵 nixpkgs。我们的增量维护面 = 这些补丁
   + 我们自己的 `nixos/packages/` 与 `nixos/patches/`。
4. **构建性抽样**：160 个样本名里 **146 个是上游真实包属性**，在 unstable（loongarch64-linux）上按默认
   config（`allowUnfree=false`）求值：**115 个可实例化（79%）**。31 个不可实例化分三类：声明支持却失败
   9（C）、平台/架构/依赖链排除 20（B）、许可门禁 2（E：terraform、steam）；另 5 个样本名上游无此顶层名。
   `allowUnfree=true` 时 116/146（terraform 转为可实例化）。注意：**可实例化 ≠ 构建成功**（见 15.3.1），
   构建层数据要等第二阶段批量实测。
5. **首批试点 20 个包分三波**（轻→重、依赖浅→深、补丁少→多），先打通「构建→签名→发布→客户端命中」
   全链路，再逐波加码（清单与理由见 15.4）。
6. **VPS 容量与带宽决定不能全量镜像**：VPS 盘 49G 已用 8.3G（余 41G），入站 0.4–0.5 MB/s。unstable 源
   先只放试点集与系统闭包（几百个 path、GB 级），与 stable 源用**独立目录、独立签名密钥、独立 URL**
   完全隔离；全量 28,895 包的闭包是 TB 级，VPS 目前装不下——要扩到全量需 Human 决定换套餐/加 CDN。

## 15.2 基线事实（2026-12-02 23:19–23:40 实测）

测量机器：台式机 192.168.50.14（loongarch64-linux，8 核，63 GiB 内存，Nix 2.35.6）；
分发服务器与笔记本数据见 15.5.1。除特别说明外，包集都按 **loongarch64-linux** 目标平台求值。

### 15.2.1 版本坐标

| 对象 | rev | 提交时间（UTC） | 说明 |
|---|---|---|---|
| `nixos-unstable` 分支 head | `c555305170f8bdcc9d420912c04cdf3d6d61d08c` | 2026-12-01T01:18:00Z | GitHub API `branches/nixos-unstable`，消息 `netgen-vlsi: 1.5.331 -> 1.5.334 (#595892)` |
| `loong-master` fork head | `0ff1aae797fc469769d26895ac2a393ba5a01e17` | 2026-12-01T22:36:36Z | 同上 API；消息 `haskellPackages.{alex,doctemplates}: disable optimization on loongarch64-linux` |
| 我们锁定（`nixos/flake.lock`） | `6aa9dfb5ba1a3e8fb95f0efe20a7db5674c07792` | 2026-11-27T23:15:42Z | 台式机/笔记本当前系统 `27.05.20261127.6aa9dfb` |
| home-manager（flake.lock） | `5f5abf5eb8de62d954232f3797b5bf4505656b91` | — | 跟随我们锁定的 nixpkgs |

GitHub compare `NixOS/nixpkgs: nixos-unstable...loongson-community:loong-master`：**ahead_by 325 /
behind_by 0**。其中 9 条是龙芯补丁（见 15.2.2），其余约 316 条是 master 在约 21 小时内领先
unstable 分支的提交。**含义**：fork 基于 master 而不是 unstable 分支；unstable 分支本身是「构建验证过的
master 快照」，每天滚动。

> 参考：同一 rev 的 unstable 在 `x86_64-linux` 下顶层属性数也是 28,928（与 loongarch64-linux 相同；
> 顶层属性名基本与平台无关）。

### 15.2.2 fork 当前的龙芯补丁（compare 窗口内 9 条，2026-12-01T22:36Z rebase）

| 提交 | 内容 | 上游状态（消息原文） |
|---|---|---|
| `ebd51ea1e` | `iso_graphical`: enable on loongarch64-linux | `[hack]`，not upstreamable |
| `e10612894` | `luajit_loongson`: init at 2.1.1784017455 | 我们仓库也在用（`luajit_loongson` 仅 fork 有） |
| `2239c5536` | `qt6.qtwebengine`: add loongarch64-linux support | not upstreamed |
| `5af528130` | `vicinae`: stub out `dprint-node` on unsupported platforms | not upstreamed |
| `15d87b985` | `prometheus`: fix riscv64-linux & loongarch64 build | 可上游化候选 |
| `270dac250` | `llama-cpp`: fix loongarch64-linux build | not upstreamed |
| `791238546` | `vscodium`: fix loongarch64-linux build | upstreaming in #591421 |
| `c2c59ced9` | `ghc`: use quick flavour on loongarch64-linux | 龙芯专用策略 |
| `0ff1aae79` | `haskellPackages.{alex,doctemplates}`: disable optimization | 龙芯专用策略 |

**结论**：龙芯兼容是「逐包小补丁」模式，补丁量可控、可审计，适合纳入我们的配方管理台账（15.7）。

### 15.2.3 包集对照（两套都以 `loongarch64-linux` 求值）

| 指标 | nixpkgs-unstable `c5553051` | loong-master `6aa9dfb5` |
|---|---|---|
| 顶层属性数 | 28,928 | 28,897 |
| 公共属性 | — | 28,895 |
| 仅 unstable 有 | 33 | — |
| 仅 loong-master 有 | — | 2 |

- **仅 unstable 有的 33 个**（按字母序）：`apacheKafka_4_4`、`asciipat`、`bruno-bin`、`chainctl`、
  `chessh`、`dirlock`、`droast`、`dungeondraft`、`gophie`、`ida-pro`、`jdk27`、`jdk27_headless`、
  `jre27_minimal`、`leshade`、`limine-install-ng`、`nomm`、`nvtop`、`opencascade-occt_8`、`openjdk27`、
  `openjdk27_headless`、`openjfx27`、`plangothic`、`procps-ng`、`realrtcw`、`runs-on-cli`、`secilc`、
  `solidcraft`、`ssuika`、`thtk`、`toothspin`、`twenty`、`wmiexec-pro`、`wxinspector`。
  其中 JDK 27 家族 6 个属同一批新增；`procps-ng` 是上游新名字（fork 里同时保留旧名 `procps`）。
- **仅 loong-master 有的 2 个**：`luajit_loongson`（龙芯版 LuaJIT）、`refind`（引导器，上游已移除）。
- **注意**：顶层属性数不等于「包数」。里面还有库、集合（如 `llvmPackages`、`qt6`）、别名、非派生属性；
  可构建包数要看 15.3 的实测分级。

复现命令见 15.11。

### 15.2.4 版本漂移抽样（160 个常用名挑样）

对同一批常用包比较 unstable 与 loong-master 的 `.version`：**6 个不同**，其余一致（含 firefox 161.0、
chromium 158.0.8127.88、libreoffice 26.8.3.1、gcc 16.2.0、go 1.27.4、electron 45.4.1、jdk 21.0.13.1+2）。

| 包 | loong-master | unstable |
|---|---|---|
| `discord` | 1.0.168 | 1.0.171 |
| `podman` | 6.1.4 | 6.2.1 |
| `linux` | 6.18.65 | 6.18.66 |
| `linux_latest` | 7.3.6 | 7.3.7 |
| `perf` | 7.3.6 | 7.3.7 |
| `bat` | 0.26.1 | 0.27.0 |

**结论**：4 天窗口内版本漂移主要是补丁级；风险不在「版本号差多少」，而在「被 unstable 验证过的构建组合
我们没跑过」。所以跟进策略应是**跟随分支 rev + 增量化构建 + 自动失败清单**，而不是追版本号。

### 15.2.5 可构建性抽样（eval 层，146 个上游真实包属性）

方法：对 160 个常用包名，在 unstable（loongarch64-linux）上逐个 `tryEval` 派生项路径（`drvPath`，
即「实例化」）+ `meta.platforms` + `meta.broken`；整个记录深度求值兜底（避免断言泄漏）。
**eval 用 nixpkgs 默认 config（`allowUnfree = false`、`allowBroken = false`），另用 `allowUnfree = true` 复跑对照。**
排除 6 个集合属性（`llvmPackages`/`qt6`/`mysql`/`linuxPackages`/`rocmPackages`/`wineWow64Packages`）、
3 个嵌套名（`python3Packages.*`，需按路径求值，本阶段不纳入）与 5 个上游无此顶层名的样本
（`wps-office`、`dingtalk`、`ttf-mscorefonts-installer`、`nerdfonts`、`pipewire-jack`，`hasAttr = false`，
是我们自维护或已改名的名字）后，**146 个上游真实包属性**。

| 结果 | 数量 | 说明 |
|---|---|---|
| 可实例化（drvPath 求值成功） | **115（79%）**；`allowUnfree=true` 时 **116** | 其中 112 个 `meta.platforms` 含 `loongarch64-linux`、2 个 platforms 为空（`helix`、`rime-data`）、1 个 `qemu` 平台列表未含龙芯但可实例化（qemu 11.1.2 两边相同） |
| 不可实例化（默认 config） | 31（21%） | 分三类，见下（另 5 个上游无此顶层名不计入） |

31 个不可实例化的三类（每类都取过错误原文核对）：

1. **C 声明支持龙芯、但实例化失败（9）**：`chromium`、`electron`、`libreoffice`、
   `telegram-desktop`、`krita`、`kitty`、`zed-editor`、`bpftrace`、`libreoffice-fresh`。
   这一类说明**「声明支持」不可信**，需要逐包看真实失败原因（多为包内平台断言、缺失依赖或
   IFD/构建期求值），是「需移植/需补丁」的重点候选。
2. **B 平台/架构/依赖链排除（20）**：18 个 meta 明确不含龙芯——`google-chrome`、`brave`、`vivaldi`、
   `discord`、`slack`、`signal-desktop`、`obs-studio`、`blender`、`vscode`、`openjdk`、`jdk`、`dxvk`、
   `valgrind`、`onlyoffice-desktopeditors`、`wechat`、`qq`、`feishu`、`wemeet`（多为**预编译二进制**：
   Electron 桌面应用、闭源办公/IM）；另 2 个是依赖链问题：`wine`（x86 专属，错误原文
   `i686 Linux package set can only be used with the x86 family`）、`mpv`（依赖 `deno` 无龙芯件，
   见 §15.4）。
3. **E 许可门禁（2）**：`terraform`（BUSL-1.1，`bsl11`；`allowUnfree=true` 可实例化 → 归 A 类（需
   allowUnfree），是否发布取决于 §15.10 第 3 条 unfree 政策）、`steam`（`unfreeRedistributable`）。
   这是许可问题，不是龙芯移植问题。

另：`wps-office`、`dingtalk`、`ttf-mscorefonts-installer`、`nerdfonts`、`pipewire-jack` 这 5 个样本名
上游无此顶层名（`hasAttr=false`），属我们自维护或已改名的名字，不计入 146。

**边界**：drvPath 可实例化只代表「求值层能生成构建计划」，不代表源码能编译、链接、运行通过。
真实构建成功率必须等第二阶段的批量构建实测（15.3.4），本阶段的数字只用于排优先级。

另外，33 个「仅 unstable 有」的新包里：20 个可实例化；9 个自身声明不含龙芯（`bruno-bin`、`chainctl`、
`dungeondraft`、`ida-pro`，与 JDK 27 家族 5 个：`jdk27`/`jdk27_headless`/`jre27_minimal`/`openjdk27`/
`openjdk27_headless`）；4 个自身声明含龙芯、但依赖不支持——`apacheKafka_4_4`→`openjdk-headless-17`、
`leshade`→`qtwebengine-6.140.0`、`openjfx27`→`openjdk-headless-27`、`twenty`→`dart-sass-1.108.2`；
0 个 `meta.broken`。

## 15.3 三级分级清单（可直 build / 需移植 / 需补丁）

### 15.3.1 判据

| 级别 | 判据 | 谁能做 |
|---|---|---|
| **A 可直 build** | `drvPath` 可实例化；`meta.platforms` 含 `loongarch64-linux`（或 null）；无 `broken`；依赖闭包能从现有缓存（cache.nixos.org / cache.nix4loong.cn / 我们的 stable 源）补齐 | 打包机直接构建、签名、入缓存 |
| **B 需移植** | 上游明确不支持龙芯：`meta.platforms` 排除、包内断言、或只有 x86_64/aarch64 的预编译产物 | 需要改包定义/找龙芯替代源/推动上游或厂商 |
| **C 需补丁** | 声明支持但构建失败或运行异常，需要源码/构建参数补丁（fork 的 9 条与我们的 patches 都属此类） | 需要逐包定位，固化为 `nixos/patches/<pkg>/` |
| D 不在上游 | nixpkgs 里没有（我们自维护：`wps-office`、`dingtalk`、`liblol`、`la-ow-syscall` 等） | 走我们自己的 `nixos/packages/` 规范 |

> 「可实例化」只是 A 的入口条件；构建成功后才是真正的 A。B/C 的划分看「缺的是平台支持还是代码补丁」。

### 15.3.2 数量统计

**本阶段（抽样，146 个上游真实包属性；另 5 个样本名上游无此顶层名，不计入）**：

| 级别 | 数量 | 占比 | 代表样本 |
|---|---|---|---|
| A 可直 build（实例化层，默认 config） | 115（`allowUnfree=true` 时 116） | 79% | `firefox`、`gimp`、`inkscape`、`qemu`、`python3`、`nodejs`、`go`、`rustc`、`gcc`、`clang`、`nginx`、`postgresql`、`redis`、`ffmpeg`（待构建层确认）；`terraform` 在 `allowUnfree=true` 时归此档 |
| B 需移植（平台/架构/依赖链排除） | 20 | 14% | `google-chrome`、`brave`、`vscode`、`discord`、`obs-studio`、`blender`、`openjdk`、`onlyoffice-desktopeditors`、`dxvk`、`wine`（x86 专属）、`mpv`（依赖 deno） |
| C 需补丁/待定位（声明支持却实例化失败） | 9 | 6% | `chromium`、`electron`、`libreoffice`、`telegram-desktop`、`krita`、`kitty`、`zed-editor`、`bpftrace`、`libreoffice-fresh` |
| E 许可门禁（非移植问题；`allowUnfree=true` 时 terraform 转 A） | 2 | 1% | `terraform`（BUSL-1.1）、`steam`（unfreeRedistributable） |
| 不计入（上游无此顶层名） | 5 | — | `wps-office`、`dingtalk`、`ttf-mscorefonts-installer`、`nerdfonts`、`pipewire-jack` |

**全量数字（W3 已完成）**：用 nix-eval-jobs 对 loong-master `0ff1aae` 的顶层 28,207 条目做了全量实例化分级——
**A 候选 21,053（74.6%）、B 需移植 2,863、E 许可门禁 1,255、D 别名/移除 2,167、其他 869**；
并做了 build 探测抽样（eval-OK ≠ 可构建）。完整方法、错误细类、失败模式匹配表与容量校准见 §15.15。

### 15.3.3 代表样本与现有证据

- **C 类里我们已经有现成成果的**：`telegram-desktop`（龙芯补丁与构建，进过 stable 缓存）、
  `libreoffice`（26.8.3.1 无 Java 构建，`nixos/packages/libreoffice-loongarch64`）、
  `qt6.qtwebengine`（fork 补丁）、`ghc`（fork 补丁）、`vscodium`（fork 补丁，上游 PR #591421）、
  `llama-cpp`、`prometheus`（fork 补丁）。这些证明「C 类可以靠补丁解决」，也说明 C 类应优先复用
  fork 与 AOSC 的补丁。
- **B 类的现实路径**：Electron 系（discord/slack/signal/vscode/obs 等）需要 Electron 的龙芯构建
  （已有社区尝试）或改用替代品；闭源 IM/办公（wechat/qq/wps/dingtalk/feishu）只能等厂商或维持
  重打包（我们已有 wechat/qq/wps 配方）；`openjdk`/`jdk` 的龙芯支持在 JDK 21+ 上游已有，需要
  单独引入新版 JDK 包（不在本阶段范围）。
- **A 类要小心「假可构建」**：`meta.platforms` 是批量声明（`platforms.linux` 已包含
  `loongarch64-linux`），不代表真能编译。抽查里 `chromium`/`electron` 就属于「声明了但实例化失败」。

### 15.3.4 第二阶段全量分级的方法（可执行）

1. **实例化层全量**：用 nixpkgs 自带的 `nix-eval-jobs`（并行求值器，输出每个属性的 `drvPath` 或错误）
   对 `loongarch64-linux` 跑一遍，得到 28,895 条记录：成功 / 求值失败（附错误）。先把「求值失败」的
   按错误类型聚类（平台断言、缺依赖、IFD、递归），即为 C/B 候选清单。若 `nix-eval-jobs` 在龙芯上
   不可用（需实测），退回「分批 nix-instantiate --eval」脚本，每批 200 个。
2. **构建层全量**：对实例化成功的包按依赖拓扑分批 `nix build`（15.6 的队列脚本），记录
   成功/失败/耗时/日志；失败的按错误聚类（源码不兼容、依赖缺、资源不足、超时）。
3. **产出**：`/srv/unstable-build/state.jsonl` 作为唯一台账；`docs/15` 增补「包台账」表
   （包名、级别、状态、最后验证 rev、负责人）。

## 15.4 首批试点包清单（20 个，三波推进）

选择标准：使用频率（日常依赖）、依赖深度（是否牵出工具链/图形栈）、补丁复杂度（无/小/大）三者梯度。
每波有独立验收标准，前一波过关再开下一波。

| # | 包 | 波次 | 选择理由 | 预判难点 / 已有证据 |
|---|---|---|---|---|
| 1 | `hello` | W0 | 最小 C 包，验证「构建→签名→发布→客户端命中」全链路 | 无 |
| 2 | `jq` | W0 | 轻量 C，常用 | 无 |
| 3 | `ripgrep` | W0 | Rust 生态，验证 Rust 工具链 | 无 |
| 4 | `fd` | W0 | Rust，轻 | 无 |
| 5 | `bat` | W0 | Rust，轻（unstable 0.27.0 比 fork 新） | 无 |
| 6 | `curl` | W0 | 网络/加密依赖链 | 无 |
| 7 | `git` | W0 | 日常高频 | 无 |
| 8 | `sqlite` | W0 | C，依赖浅、被大量包依赖 | 无 |
| 9 | `python3` | W1 | 大量包的基础运行时 | 解释器本身无难题，难在生态 |
| 10 | `nodejs` | W1 | DSH/前端生态基础（pnpm 已验证可用） | 无 |
| 11 | `go` | W1 | 服务端工具基础（terraform 等） | 无 |
| 12 | `rustc` | W1 | 桌面/工具链基础，Rust 生态入口 | 构建重（--cores 4） |
| 13 | `cmake` | W1 | 构建系统，依赖浅 | 无 |
| 14 | `neovim` | W1 | 中等复杂度应用，验证 Lua/tree-sitter 依赖 | 无 |
| 15 | `ffmpeg` | W2 | 多媒体依赖核心，牵出编解码库 | 依赖深、构建久 |
| 16 | `mpv` | W2 | 播放器，验证 ffmpeg 下游 | 实例化失败：依赖 `deno` 无龙芯件（UOSC 脚本），需先解决 deno 再评 |
| 17 | `gimp` | W2 | GTK 应用，验证图形栈 | 依赖深 |
| 18 | `qemu` | W2 | 虚拟化，平台声明异常却可实例化 | 需核对平台声明与运行验证 |
| 19 | `firefox` | W2 | 浏览器，日常高频；unstable 161.0 可实例化 | 构建重（Rust + 大量补丁） |
| 20 | `telegram-desktop` | W2 | 我们已有龙芯补丁与构建经验 | 实例化失败，需把补丁带回 unstable 分支 |

**第二阶段（W3，本阶段只列不排期）**：`libreoffice`（自有配方）、`qt6.qtwebengine`（fork 补丁）、
`ghc`（fork 补丁）、`chromium`（最难，v8 端口）、`vscodium`（fork 补丁 + 上游 PR #591421）、
`llama-cpp`、`prometheus`。

**每波验收标准**：
- W0：8 个包全部构建成功、签名入 unstable 文件缓存、rsync 到 VPS、客户端 `nix path-info --store`
  命中、`nix profile install` 能从新源拉取；`state.jsonl` 有完整记录。
- W1：6 个包构建成功；Web/脚本自动化可断点续跑；全量实例化分级跑出首版统计。
- W2：6 个包中至少 4 个构建成功（`mpv`/`telegram-desktop` 允许带补丁后成功）；失败项有根因记录。

## 15.5 VPS 上 NixOS-Unstable 独立源设计（与现有 stable 源隔离）

### 15.5.1 现状与约束（2026-12-02 实测）

| 对象 | 实测 |
|---|---|
| 分发服务器（VPS 43.132.149.98） | Arch x86_64，2 核，1958 MiB 内存，盘 49G 已用 8.3G（余 41G），nginx 1.30.8 |
| 现有 stable 源 | `/srv/http/cache` 7.0G、2,005 个 narinfo；状态页 `/srv/http/status` 12K；URL `https://loongarch64nix.homebrewloongarch64.site/cache` |
| 入站带宽（已知瓶颈） | 0.4–0.5 MB/s（≈4 Mbps），首批 6.5 GB rsync 数小时（docs/13 §13.4） |
| 笔记本打包机 | 8 线程；`/` 866G 空闲；缓存盘 sda 219G 空闲（当前 7.0G）；已有 publish / check-updates / update / gc 四个 timer（docs/13） |
| 台式机 | 8 核 63 GiB；订阅 stable 源实测命中 |

### 15.5.2 命名、目录与隔离（不与现有源相混）

| 项 | stable（现有） | unstable（本设计） |
|---|---|---|
| 文件缓存目录 | `/srv/loongarch64nix-cache`（笔记本）→ `/srv/http/cache`（VPS） | `/srv/loongarch64nix-cache-unstable`（笔记本）→ `/srv/http/cache-unstable`（VPS） |
| 公网 URL | `https://loongarch64nix.homebrewloongarch64.site/cache` | `https://loongarch64nix.homebrewloongarch64.site/cache-unstable` |
| 签名密钥 | `loongarch64nix-cache-1`（笔记本 `/etc/nix/loongarch64nix.secret`） | **新密钥** `loongarch64nix-unstable-cache-1`（`/etc/nix/loongarch64nix-unstable.secret`，0600） |
| 客户端 | substituter + 公钥（现有配置不动） | **单独**增加 substituter + 公钥（用户/机器主动选择加入） |
| 状态页 | `/status/status.json` | `/status/unstable.json`（构建队列与最近发布） |

隔离理由：
- **独立密钥**：unstable 源可以单独吊销/轮换，不会波及 stable；客户端可以只信 stable 不信 unstable。
- **独立目录与 URL**：nginx 静态目录互不覆盖，GC 互不影响，`rsync --delete` 不会误删另一边。
- **命名规范**：所有 unstable 产物路径、脚本、timer 都带 `unstable` 字样
  （`loongarch64nix-unstable-publish.service` 等），避免和现有 `loongarch64nix-*` 混淆。

nginx 配置片段（加到现有 server 块）：

```nginx
location /cache-unstable/ {
    alias /srv/http/cache-unstable/;
    add_header Cache-Control "public, max-age=31536000, immutable";
    types { application/x-nix-narinfo narinfo; }
}
```

客户端接入片段（可选、与 stable 并列）：

```nix
nix.settings.substituters = [
  "https://cache.nixos.org/"
  "https://cache.nix4loong.cn"
  "https://loongarch64nix.homebrewloongarch64.site/cache"            # stable
  "https://loongarch64nix.homebrewloongarch64.site/cache-unstable"   # unstable（可选）
];
nix.settings.trusted-public-keys = [
  "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
  "cache.nix4loong.cn-2:ezZrinY0iBgG5wY+KJOATVPjtNQnQI3skCWrur4rnPk="
  "loongarch64nix-cache-1:dyh4+oDJs84HY7t3oK6erXfg1BSZtdQORzBTeFDgs5I="
  "loongarch64nix-unstable-cache-1:<新公钥>"                           # 换成本地生成的公钥
];
```

> 注意：Nix 客户端按 substituter 顺序询问，stable 在前、unstable 在后；`nix.settings` 里两者都是
> 普通 substituter，不做优先级「覆盖」，只是先命中谁用谁。

### 15.5.3 发布流程（可重复，可脚本化）

```sh
# ① 笔记本：构建（先问上游与 stable 缓存，能命中就不编）
nix build --keep-going --out-link /srv/unstable-result \
  --option substituters "https://cache.nixos.org/ https://cache.nix4loong.cn https://loongarch64nix.homebrewloongarch64.site/cache" \
  --option trusted-public-keys "cache.nixos.org-1:… cache.nix4loong.cn-2:… loongarch64nix-cache-1:…" \
  <试点包属性列表>
# ② 签名写入独立的 unstable 文件缓存（完整闭包一起写，客户端不会缺依赖）
nix copy --to 'file:///srv/loongarch64nix-cache-unstable?compression=zstd&compression-level=5&secret-key=/etc/nix/loongarch64nix-unstable.secret' \
  $(readlink -f /srv/unstable-result)
# ③ 同步到 VPS（只增不删；--bwlimit 限速避免挤占 stable 发布）
rsync -aW --partial --bwlimit=300 /srv/loongarch64nix-cache-unstable/ root@43.132.149.98:/srv/http/cache-unstable/
# ④ 验证：从任意客户端查一个路径，必须命中并签名通过
nix path-info --store https://loongarch64nix.homebrewloongarch64.site/cache-unstable /nix/store/<hash>-hello-…
```

### 15.5.4 容量、带宽与 GC 策略

- **配额**：unstable 目录上限 **20G**（VPS 余 41G，留 20G 给 stable 增长与系统盘）。超过即按「最旧
  narinfo → 只被它引用的 NAR」删除，再 `rsync --delete` 让 VPS 一致（与 stable 的 gc.sh 同款思路）。
- **保留策略（待 Human 拍板）**：建议「只保留最近 N=7 天的构建 + 当前试点集」，避免无限增长。
- **带宽**：试点集每日增量预计 10–200 MB；若单日 > 1G，分两段 rsync 并限速 300 KB/s，安排在
  stable publish（约 00:04）完成之后（建议 01:00 之后）。
- **全量 28,895 包不现实**：一个完整 unstable 闭包是 TB 级（每包平均闭包数百 MB 起），VPS 41G 装不下；
  全量只能「按需构建」——谁要哪个包就构建哪个，或者上对象存储/CDN（Human 决定）。

### 15.5.5 隔离自检清单（每次发布前跑）

1. `nix path-info --store https://…/cache-unstable /nix/store/x` 失败（未发布前）；
2. stable 的 `publish.sh` 变量与 rsync 目标不含 `unstable`（grep 0 命中）；
3. unstable 的发布脚本不写 `/srv/http/cache`（grep 0 命中）；
4. 两套密钥文件互不引用；
5. 客户端只加 stable 时不请求 unstable（抓包/`--option substituters` 只给 stable 测试）。

### 15.5.6 回滚

- 客户端：从 `substituters`/`trusted-public-keys` 里删掉 unstable 两项，重建系统即可，stable 不受影响。
- 服务器：nginx 注释掉 `location /cache-unstable/`，目录保留备查或删除。
- 笔记本：停用 `loongarch64nix-unstable-*` timer，删掉文件缓存目录。

## 15.6 tmux 后台构建自动化设计

### 15.6.1 组件与数据文件（都在笔记本 `/srv/unstable-build/`）

> 本节为设计稿：下面的文件格式是设计稿当时的写法（如 `queue.jsonl`），与现行格式不同；现行格式以 [`../nixos/unstable-build/README.md`](../nixos/unstable-build/README.md) 为准。

| 文件 | 作用 |
|---|---|
| `queue.jsonl` | 待构建队列，一行一个 JSON：`{"attr":"python3","rev":"c5553051…","priority":10,"reason":"wave1"}` |
| `state.jsonl` | 只追加的构建台账：`{"attr":"hello","rev":"…","drv":"/nix/store/…drv","status":"ok|fail|skip","error_class":"eval|build|network|disk|timeout","duration_s":12,"log":"logs/hello-c555.log"}` |
| `logs/<attr>-<rev前8位>.log` | 每个包的原始日志（`nix build --print-build-logs` 全量） |
| `progress.md` | 人读的进度：已建/失败/跳过计数、Top 失败分类、最后更新时间 |
| `status.json` | 机读状态，供 rsync 到 VPS `/srv/http/status/unstable.json` |
| `lock` | 单实例锁（`flock`），防止两个 tmux/定时任务同时跑 |

### 15.6.2 构建脚本框架（关键逻辑，伪代码）

> **段末发布与构建窗口分离（2026-12-13 加，随段末发布被 5h 硬超时掐掉的事故落地）**：
> 段单元的 `TimeoutStartSec=5h` 只约束**构建步骤**；队列完结后的增量发布（publish.sh）与
> 保留清理（retention.py --rsync --vps）由独立单元 `loongarch64nix-unstable-publish-segment.service`
> 执行——段脚本结尾写 `publish-request.flag` 后 `systemctl start --no-block` 触发，段单元立刻收尾。
> 独立单元上界 6h（依据：全量缓存 50 GiB ÷ publish.sh bwlimit 4 MB/s ≈ 3.6h + rsync 3 次重试余量；
> 常规增量发布数分钟）。互斥不并发：oneshot 运行中再 start 由 systemd 排队合并，不会双写分发服务器；
> 不阻塞下一段构建（--no-block）。告警分类（stage=publish、退出码 3「已构建已签名、未分发」）、
> 重试与台账口径均不变。该单元无定时器（由段脚本触发），窗口暂停 5 支定时器清单不受影响。

```sh
# run.sh —— 由 tmux 会话或 systemd 调用；单实例；断点续跑
exec 9>/srv/unstable-build/lock; flock -n 9 || { echo "another run active"; exit 0; }
REV=$(nix flake metadata --json <unstable-flake> | jq -r .locks...)
while IFS= read -r item; do
  attr=$(jq -r .attr <<<"$item")
  # ① 同一 rev 已成功 → 跳过；同 drv 已失败 → 重试预算 2 次
  # ② nix build --keep-going --print-build-logs "$attr" 2>&1 | tee logs/…
  # ③ 判定：exit 0 → ok；错误文本含 "error: …" 分类；磁盘 <100G → 中止并告警
  # ④ 追加 state.jsonl；成功路径立刻 nix copy 进 unstable 文件缓存（增量发布）
done < <(jq -c 'select(…)' queue.jsonl)
```

资源策略（龙芯 8 线程实测经验）：
- `--cores 4` 给 C++/Rust 重包（GCC/LLVM/Chromium 系，龙芯 GCC 高并发易崩）；
- `--cores 8` 给轻量 C/Go/纯数据包；
- `nice -n 10`、`ionice -c 3`；`--max-jobs 1`（单机不同时开两个重构建）；
- 磁盘守卫：`/nix` 空闲 < 100G 时暂停并先 `nix-collect-garbage --delete-older-than 3d`；
- 网络守卫：构建前 `curl -m 5 https://cache.nix4loong.cn/nix-cache-info`，失败则等待重试（最多 30 分钟）。

### 15.6.3 tmux 与 systemd 分工

- **tmux**：跑长任务时 SSH 断开不影响，`tmux attach -t <会话名>` 可看实时输出。要手工跑构建
  脚本，用系统闭包里的生效副本（`/srv` 下的旧脚本副本已全部清除——分两次：2026-12-11 清大部分，
  2026-12-12 清剩余六份与孤儿缓存；那里只留运行时记录、队列副本与告警台账），
  取法见 [`../nixos/unstable-build/RUNBOOK.md`](../nixos/unstable-build/RUNBOOK.md) §3 第 5 步，即：
  ```bash
  UNIT=$(systemctl cat loongarch64nix-unstable-build.service \
         | grep -o '/nix/store/[^ ]*loongarch64nix-unstable-build-start' | head -1)
  RUNPY=$(grep -ho '/nix/store/[^ "]*run\.py' "$UNIT" | head -1)
  ```
- **systemd timer**：`loongarch64nix-unstable-build.timer` 每日 01:30（stable publish 之后）触发
  `run.sh`；`Persistent=true` 补跑错过的任务。
- **巡检整合（复用既有的 nvchecker）**：在现有 `nvchecker.toml` 增加源
  `[nixpkgs-unstable]`（`source=github`, `github=NixOS/nixpkgs`, `branch=nixos-unstable`,
  `risk="info"`）；`check-updates.sh` 发现 rev 变化时调用 `enqueue-unstable.sh <旧rev> <新rev>`，
  只把「试点集 + 上次失败项」入队（不做全量）。
- **状态回传**：`progress.md` 生成后 rsync 到 VPS `/srv/http/status/`，落地页可读。

### 15.6.4 降低 token 的做法

- 构建进度只落盘（`progress.md` / `status.json`），agent 与 Human 只看摘要，不读全量日志；
- 失败只在 `progress.md` 顶部列「Top 10 失败 + 错误类」，需要深挖时再 `tail -50 logs/<pkg>.log`；
- 定时巡检只回一行结论（成功/失败数、新增失败包名），避免每轮对话重述。

### 15.6.5 与现有 stable 管线的关系

- 两条独立队列、独立缓存目录、独立 timer；**stable 优先**（用户日常系统先保证），unstable 在
  stable publish 完成后再跑；
- 共用同一台笔记本与同一份源码仓（`/srv/loongarch64nix-src`），但 unstable 不修改 stable 的分支锁定
  （stable publish 跟随仓库锁定的 nixpkgs；unstable 用显式 rev，见 15.7.6）。

### 15.6.6 重包单独实例与每周自动切换的新安排（2026-12-12 配置，随构建机切换生效）

- **重包单独实例**：telegram-desktop 等多小时的包移入独立队列 `queue-heavy.jsonl`，每周日 19:00 起
  在独立状态目录（`/srv/unstable-build-heavy`）用同一运行器构建（运行器零改动）。预算 280 分钟、
  硬超时 300 分钟、错过不补跑；跳过公网发布与状态页同步；保留清理只用它自己的台账。重包名单的
  维护办法：当前仅 telegram-desktop；新增 4 小时级包时加入 `queue-heavy.jsonl`。
- **每周自动切换改到周日 18:00**（避开夜间构建窗口；定时器不补跑——改时点且带补跑属性会在
  重新激活时立刻补跑，2026-12-12 17:50 实际发生过一次）：切换前检查夜间构建单元在跑则拒绝
  切换，失败会告警；部署树领先于源码树时（说明当天有更新的手工/放行链切换）跳过本次切换
  并告警；重包实例在跑时同样拒绝切换。另有每日 08:30 的「构建机落后主线超 7 天」告警。
- 生效方式：随构建机的系统切换生效（出处：`nixos/modules/unstable-build.nix`、
  `nixos/modules/cache-node.nix`、管线 README 的定时器表；主线提交 b30352d、5e74379）。

## 15.7 GitHub 配方管理规范草案（按 NixOS 官方打包要求）

### 15.7.1 目录结构与注册（沿用现有布局）

```
nixos/
├── packages/<name>/default.nix        # 单包配方（现有 15 个包目录都用这个布局，另有 1 个 HM 模块文件）
├── packages/<name>/patches/*.patch    # 该包专用补丁（可选）
├── packages/<name>/README.md          # 该包说明（可选但推荐）
├── patches/<pkg>/                     # 跨包/大补丁集（如 dsh-node-addon-loongarch、pnpm）
└── flake.nix                          # overlay 注册（现有 loongarchFixes / upstreamV2raya 模式）
```

- 新包通过 flake 的 overlay 或 `pkgs.callPackage ./packages/<name> { }` 注册，**不复制整棵 nixpkgs**；
- 命名：目录小写连字符（`linux-kernel-org`），属性名跟随 nixpkgs 约定；
- 版本写在 `default.nix` 的 `version`，来源（URL + hash）必须在文件内可复现。

### 15.7.2 元数据与质量门槛

```nix
meta = {
  description = "…";
  homepage = "…";
  license = lib.licenses.<id>;
  platforms = lib.platforms.linux;   # 若包只支持某些架构，必须显式列 loongarch64-linux
  maintainers = [ ];                 # 空也行，但不要写别人
  broken = <条件>;                   # 龙芯不适用时显式 broken，避免被误构建
};
```

门槛（每个包合并前必须过）：
1. `nix-instantiate --parse nixos/packages/<name>/default.nix` 通过；
2. `nix flake check` 通过（会评估系统闭包）；
3. `nix build .#<attr>` 成功（本机或打包机）；
4. 补丁文件头有来源/原因/上游状态注释；
5. 隐私扫描（用户名/token/密钥/IP 五口径）通过。

### 15.7.3 补丁管理

- 每个补丁文件头注释四项：**来源**（上游 commit/PR/AOSC 链接）、**原因**（龙芯哪里不兼容）、
  **上游状态**（未提交/PR 号/已合并）、**失效条件**（升级到哪个版本应删除）；
- 上游已合并的补丁在下次同步时移除并记录（`git log` 可查）；
- 借鉴 AOSC OS 等发行版的补丁，必须注明来源与许可（GPL 补丁随包许可，注意兼容性）；
- 补丁集目录名与包名一致；fork 的 9 条补丁在跟进时优先核对是否可复用/上游化。

### 15.7.4 文档模板（每个包 README）

```markdown
# <name>
- 用途 / 版本 / 来源（URL + rev + hash）
- 龙芯改动：补丁列表与原因
- 构建：nix build .#<attr>
- 验证：运行命令与预期输出
- 已知问题 / 上游状态
```

`docs/15` 维护一张**包台账**：包名、级别（A/B/C/D）、状态（待建/通过/失败/补丁中）、最后验证 rev、
负责人、**变体/override**。跟进 unstable 时以台账为唯一事实来源。

**「变体/override」列（后续增补，白砚建议）**：凡发布的是带 override 的变体而不是 stock 路径，台账必须记：
① stock 路径（若可求值）；② 我们发布的变体路径；③ 客户端命中所需 override 片段；④ 为什么需要 override
（测试时序/依赖缺失/许可策略）。示例：telegram-desktop（stock `9pf36s7l…` vs 变体 `6iq1y8kn…`，需
`tlottie.overrideAttrs (_: { doCheck = false; })`）、mpv（stock 在龙芯不可求值，需 `mpv.override { youtubeSupport = false; }`）。
记录模板见 §15.15.6。

**telegram-desktop 7.4.7（本地 uplift）**：stock 路径 `9pf36s7l…`（7.4.4）与 nixpkgs 7.4.4 变体 `6iq1y8kn…`；
我们发布的 7.4.7 变体为 **`y64ji56v…`**（`sha256-TCDRuWtLHaFHu6GfRvymU0kwI8JDrrQ+E7tVpZVHHVQ=` 的 tdesktop 源码
+ twidget cargo vendor + wallet-engine `b6ab1d68…` 补丁 + tlottie `doCheck=false`）。**客户端命中配置** = 整段
`queue.jsonl` 里 telegram 的 `expr`（作为 nixpkgs overlay 应用）；**原因** = 上游 nixpkgs 仍是 7.4.4，等其跟上后删除
该 expr 退回 stock。

### 15.7.5 提交规范

- 一次提交一个包（或一个明确的小类）：`pkg(<name>): <动作> (<上游版本号或 rev>)`；
- 补丁修复单独提交：`patch(<name>): <问题> (upstream <PR/issue>)`；
- 不提交任何身份文件（`identity.json`、密钥、含用户名的配置）；不提交构建产物。

### 15.7.6 与 unstable 跟进的关系

- **stable 管线**：跟随仓库 `flake.lock` 锁定的 nixpkgs（现有 publish.sh 已如此，不自动 `flake update`）；
- **unstable 管线**：用**显式 rev**（每次入队记录 rev），不直接跟随分支（fork 会 rebase/强推，
  分支 head 可变）；rev 升级是「仓库维护动作」，由人/PMO 决定何时把 `flake.lock` 切到新 rev；
- 两条管线共用同一套配方与补丁，区别只在「锁定的 nixpkgs rev 与发布的缓存目录」。

## 15.8 里程碑（建议）

| 里程碑 | 内容 | 验收标准 | 预计 |
|---|---|---|---|
| M1 | 管线骨架 + W0 八个包 | 构建成功、签名入 unstable 源、VPS 可访问、台式机 `nix path-info` 命中；`state.jsonl` 完整 | 1–2 天 |
| M2 | W1 六个包 + 全量实例化分级 | 6 包构建成功；28,895 条记录产出 A/B/C 首版统计；失败聚类报告 | 3–5 天 |
| M3 | W2 六个包 + 构建层失败清单 | ≥4 包成功；失败项有根因；≥3 个补丁固化进仓库；`nix flake check` 过 | 1–2 周 |
| M4 | W3 + 每日增量 + 台账 | 每日 timer 稳定跑、状态页可读、台账更新；每周复盘一次 | 持续 |

## 15.9 风险与边界

1. **VPS 容量/带宽**：41G 空闲、入站 0.4–0.5 MB/s，决定 unstable 只能做试点集与按需构建；
   全量镜像不可行（见 15.5.4）。
2. **单机算力**：笔记本 8 线程单机同时承担 stable 发布与 unstable 构建；必须排队并限制并发，
   否则 stable 发布会被拖慢。
3. **上游 rebase**：loong-master 会 rebase/强推（同一补丁消息在 11-27 与 12-01 两个 head 重复出现），
   任何自动化都不能引用分支名，必须用 rev（15.7.6）。
4. **eval 与构建的差距**：本阶段 115/146 是实例化层数字，真实构建成功率会更低；不要用抽样数字
   对外承诺。
5. **unfree 再分发**：stable 源已按 Human 决定发布 unfree（docs/13 §13.1）；unstable 是否沿用
   同一政策需要 Human 再确认（尤其 wechat/qq/wps 等重打包件）。
6. **补丁许可**：AOSC 补丁在 GPL 兼容性上要逐项核对，台账记录来源。
7. **本阶段未做**（明确边界）：批量构建、VPS 上的 unstable 实际部署、补丁移植实测、全量分级数字。
   这些都留给第二阶段（M1 起）。

## 15.10 待 Human / PMO 决策

1. **VPS 带宽/存储**：维持现状（试点集 + 按需构建）还是升级套餐/加 CDN（决定是否可能全量）？
2. **unstable 保留策略**：只保留最新构建，还是保留最近 7 天？超过配额如何删？
3. **unfree 包**：unstable 源是否与 stable 一样发布 unfree 重打包件？
4. **试点清单**：15.4 的 20 个包是否按此顺序开工（W0→W1→W2）？
5. **上游补丁**：fork 的 9 条里 `prometheus`、`vscodium`（PR #591421）可上游化，是否安排提 PR？
6. **资源**：unstable 构建期间是否允许占用笔记本（会与 stable publish 抢 CPU/带宽）？

## 15.11 复现命令与数据出处

```sh
# ① 包集计数与差异（在台式机，loongarch64；--impure 允许 fetch 未锁定的 github 源）
nix eval --impure --json --expr '
let
  up = import (builtins.getFlake "github:NixOS/nixpkgs/c555305170f8bdcc9d420912c04cdf3d6d61d08c") { system = "loongarch64-linux"; };
  lm = import (builtins.getFlake "github:loongson-community/nixpkgs/6aa9dfb5ba1a3e8fb95f0efe20a7db5674c07792") { system = "loongarch64-linux"; };
  upN = builtins.attrNames up; lmN = builtins.attrNames lm;
in { up = builtins.length upN; lm = builtins.length lmN;
     upOnly = builtins.length (builtins.attrNames (builtins.removeAttrs up lmN));
     lmOnly = builtins.length (builtins.attrNames (builtins.removeAttrs lm upN)); }'
# 实测输出：{"up":28928,"lm":28897,"upOnly":33,"lmOnly":2,"common":28895}
# 首跑若报 "expected a list but found a set"，原样重跑一次即可（首次 fetch loong-master tarball 的瞬时状态）

# ② 版本漂移抽样：对常用包名比较两个包集的 .version（脚本见 15.2.4 的样本）
# ③ 可构建性抽样：对每个包名 tryEval (builtins.seq p.drvPath true) + meta.platforms + meta.broken；
#    默认 config 下 146 个上游真实包属性中 115 可实例化，allowUnfree=true 时 116（terraform 转可实例化）；
#    5 个上游无此名的样本名不计入。结果：/tmp/sample3.json（台式机，2026-12-02 23:29 UTC+8）
```

数据文件（台式机临时目录，供复核；重启会消失，结论已写入本文）：
`/tmp/updiff.json`（包集差异）、`/tmp/sample3.json`（146 个上游真实包 + 5 个上游无此名的抽样明细）。

分支/提交数据来自 GitHub API：
- `https://api.github.com/repos/NixOS/nixpkgs/branches/nixos-unstable`
- `https://api.github.com/repos/loongson-community/nixpkgs/branches/loong-master`
- `https://api.github.com/repos/NixOS/nixpkgs/compare/nixos-unstable...loongson-community:loong-master`

机器与缓存状态：台式机 8 核/63 GiB；笔记本 `/srv/loongarch64nix-cache` 7.0G、缓存盘 219G 空闲；
VPS 49G 盘 8.3G 已用、stable cache 7.0G/2005 narinfo；入站带宽 0.4–0.5 MB/s（docs/13 §13.4 实测）。

## 15.12 M1 执行记录：管线骨架 + W0 八包发布（2026-12-03）

**结论**：M1 最小闭环完成——管线骨架落地（断点续跑 / 单实例 / 进展文件）、W0 八包从
loong-master `0ff1aae` 构建成功、签名入独立 unstable 源、VPS 分发可访问、台式机从新源拉取并通过签名校验。
与 stable 源全程隔离（独立目录 / 独立密钥 / 独立 URL），stable 未受影响。

### 15.12.1 执行参数

| 项 | 值 |
|---|---|
| nixpkgs rev | `0ff1aae797fc469769d26895ac2a393ba5a01e17`（loong-master，2026-12-01T22:36Z） |
| 构建机 | 笔记本 192.168.50.244（8 线程，`/nix` 余 866G） |
| 管线目录 | 笔记本 `/srv/unstable-build/`；仓库内 `nixos/unstable-build/` |
| 签名键 | `loongarch64nix-unstable-cache-1`（公钥 `wzKt23uxvFjCmuJZ+6FiH35iMsEd5BCZOGUYybheX2U=`；私钥 `/etc/nix/loongarch64nix-unstable.secret` 0600，只在笔记本） |
| 独立缓存 | 笔记本 `/srv/loongarch64nix-cache-unstable` → VPS `/srv/http/cache-unstable/` |
| 公网 URL | `https://loongarch64nix.homebrewloongarch64.site/cache-unstable` |
| 调度 / 保留 | 夜间 01:00–06:00；保留最近 7 天（PMO 2026-12-03 采信的决策） |

### 15.12.2 管线（已实现并测试）

文件：`queue.jsonl`（队列）、`run.py`（驱动）、`publish.sh`（签名+同步）、`README.md`（使用与运维）；
运行时台账：`state.jsonl`、`logs/<pkg>-<rev8>.log`、`progress.md`、`status.json`、`lock`。

- **断点续跑**：同 `(pkg, rev)` 已有 `status=ok` 且输出路径仍在 store → 跳过。测试：伪造 hello 的 ok 记录后
  重跑，输出 `[skip] hello 已完成`，其余继续。
- **单实例**：`flock` 独占锁。测试：两实例并发，第二个输出 `another run active；退出`。
- **失败检查**：记录 exit code、耗时、错误首行；默认失败项跳过（`--retry` 可重试）；dry-run 记录
  `status=dry`，不计入尝试次数，不污染 ok 判断。
- **预评估**：正式构建前先 `--dry-run` 看本地构建量（本次：11 个派生需本地构建、29 条路径需下载 27 MiB）。

### 15.12.3 W0 八包结果（8/8 `status=ok`）

| 包 | 耗时(s) | store path |
|---|---|---|
| hello | 1.4 | `/nix/store/bp6xdhnkv7jbf68dzrlw3v6d5yiix613-hello-2.12.3` |
| jq | 0.4 | `/nix/store/gknpzw8xbs3niw9d79rjw7qxf9q6c5r1-jq-1.8.2-bin` |
| ripgrep | 0.8 | `/nix/store/lklf080iwmq30smpidnlx3szz8rkllv9-ripgrep-16.0.0` |
| fd | 180.6 | `/nix/store/mcw8yxq16vsfszqs5ycas7y5kkxbs5pw-fd-10.5.2` |
| bat | 4.3 | `/nix/store/xww04fyy8wzsng2yw7fynn8l2s0fnh4v-bat-0.27.0` |
| curl | 0.7 | `/nix/store/v2n8hq9rwj6pwkl3dykh34cvp0h43snh-curl-8.23.0-bin` |
| git | 0.9 | `/nix/store/86jas2k4jwfarcbr3p0na7h57wssknkf-git-2.56.1` |
| sqlite | 1.9 | `/nix/store/g6874ni50nik3a4ajvisv4aaiplifx8i-sqlite-3.54.0-bin` |

合计 3m11s（fd 是唯一真实编译，其余为缓存/本地 store 命中）。每包原始日志在笔记本
`/srv/unstable-build/logs/<pkg>-0ff1aae.log`。

### 15.12.4 签名与分发

- `nix copy --to 'file:///srv/loongarch64nix-cache-unstable?compression=zstd&compression-level=5&secret-key=/etc/nix/loongarch64nix-unstable.secret'`：
  **101 个 narinfo / 154 MB**，每条都带 `loongarch64nix-unstable-cache-1` 签名（含依赖闭包，客户端不会缺依赖）；
  `nix-cache-info` 设置为 `StoreDir: /nix/store`、`WantMassQuery: 1`、`Priority: 40`。
- VPS nginx 新增 `location /cache-unstable/`（改前已备份原配置；`nginx -t` 通过后 reload；stable `/cache/`
  仍返回 200）。隔离校验：本管线不写 stable 目录，stable `publish.sh` 也不写 unstable 目录。
- `rsync -aW --bwlimit=300` 到 VPS 用时 **8m49s**；`/cache-unstable/nix-cache-info` → **200**，101 条 narinfo 在线。

### 15.12.5 客户端命中验证（台式机）

```sh
nix copy --from https://loongarch64nix.homebrewloongarch64.site/cache-unstable \
         --to 'local?root=/tmp/cacheUnstableTest' \
         --option trusted-public-keys 'loongarch64nix-unstable-cache-1:wzKt23uxvFjCmuJZ+6FiH35iMsEd5BCZOGUYybheX2U=' \
         /nix/store/bp6xdhnkv7jbf68dzrlw3v6d5yiix613-hello-2.12.3
# 实测：COPY_EXIT=0；hello 及其依赖（glibc 等）均从 unstable 源拉取，签名校验通过
```

客户端 opt-in 配置（不改现有系统；仅在需要用时添加）：

```nix
nix.settings.substituters = [
  "https://cache.nixos.org/"
  "https://cache.nix4loong.cn"
  "https://loongarch64nix.homebrewloongarch64.site/cache"
  "https://loongarch64nix.homebrewloongarch64.site/cache-unstable"
];
nix.settings.trusted-public-keys = [
  "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
  "cache.nix4loong.cn-2:ezZrinY0iBgG5wY+KJOATVPjtNQnQI3skCWrur4rnPk="
  "loongarch64nix-cache-1:dyh4+oDJs84HY7t3oK6erXfg1BSZtdQORzBTeFDgs5I="
  "loongarch64nix-unstable-cache-1:wzKt23uxvFjCmuJZ+6FiH35iMsEd5BCZOGUYybheX2U="
];
```

### 15.12.6 决策记录（2026-12-03，PMO 采信 Human 自动决策）

1. VPS 带宽/存储：维持「试点集 + 按需构建」（不升级套餐）；
2. unstable 源保留：**最近 7 天**（便于回退与依赖完整性）；
3. unfree：沿用 stable 的全量发布政策；
4. 试点顺序：W0 → W1 → W2；
5. 上游 PR：暂不安排（先完成试点）；
6. 笔记本占用：允许，夜间 01:00–06:00（与 stable 每日发布 00:06 错开）。

### 15.12.7 隔离自检与回滚

- 自检：本管线脚本只写 `/srv/loongarch64nix-cache-unstable` 与 `/srv/http/cache-unstable/`；client 验证用
  显式 `--from` URL + 公钥，未改台式机 `substituters`。
- 回滚：客户端删除 unstable 两项配置；VPS 注释 `location /cache-unstable/` 并 reload；笔记本停用调度并删除
  `/srv/loongarch64nix-cache-unstable`（stable 全程不受影响）。

### 15.12.8 边界与下一步

- 本卡只做 M1：W1/W2、全量分级（§15.3.4 的 nix-eval-jobs 方法）、系统级 substituter 切换均未做；
- 下一步：把 W1 六包（`python3`/`nodejs`/`go`/`rustc`/`cmake`/`neovim`）加入 `queue.jsonl` 用同一管线构建；
  失败项按 `state.jsonl` 分类统计，为 P3 的批量分级提供数据。

## 15.13 W1 执行记录与 P3 三项收尾（2026-12-03）

**结论**：W1 六包全部构建成功并逐包签名入独立源；P3 三项收尾落地——① **增量化发布**（run.py 每包 ok 即签名、
publish.sh 只做 rsync 增量 + 状态页）；② **定时器**（`loongarch64nix-unstable-build.timer` 已通过
`nixos-rebuild switch` 在笔记本生效，下次触发 2026-12-04 01:08:24 CST）；③ **7 天保留清理**
（`retention.py`，保留被新包引用的旧依赖，删除无引用旧路径，VPS 同步带安全门槛）。

### 15.13.1 W1 六包结果（6/6 `status=ok`，全部 `signed=true`）

| 包 | 构建(s) | 签名(s) | store path |
|---|---|---|---|
| python3 | 0.4 | 0.0 | `/nix/store/0mhwkdqxr44288gxphcpyy9hfnxk2vnv-python3-3.14.10` |
| nodejs | 0.7 | 1.4 | `/nix/store/907dz4bqxwcnszvvk7mnaadl1idvs6i6-nodejs-24.22.3` |
| go | 0.4 | 4.5 | `/nix/store/ipx77m88cxsr4y035jpmqgshrppabmpv-go-1.27.4` |
| rustc | 0.7 | 16.2 | `/nix/store/2yiffvv5fvwid5s461lcd5nls4h9lvca-rustc-wrapper-1.99.1`（+ man 输出） |
| cmake | 0.4 | 1.5 | `/nix/store/4y9f0j4g52knyqjsdi1zybpba2w390sc-cmake-4.5.0` |
| neovim | 12.3 | 1.2 | `/nix/store/sgdn4s676bsbq405gjjr0s9842ah3ywn-neovim-0.12.6` |

- rev = `0ff1aae797fc469769d26895ac2a393ba5a01e17`（loong-master，显式锁定）；dry-run 预评估：0 个派生需本地构建、
  17 条路径需下载（12.3 MiB）——六个包在 nix4loong 缓存中已有，构建即缓存命中。
- 独立缓存从 154 MB / 101 narinfo 增长到 **816 MB / 192 narinfo**（每包构建成功后立刻签名，含完整依赖闭包）。

### 15.13.2 增量化发布（run.py + publish.sh）

- `run.py`：每包 `status=ok` 后立刻 `nix copy --to 'file://<cache>?compression=zstd&compression-level=5&secret-key=<key>'`，
  state.jsonl 增加 `signed` / `sign_s` / `sign_error` 字段；失败只记录、不否定构建结果；`UNSTABLE_NO_SIGN=1` 可关闭（隔离测试用）。
- `publish.sh`：不再做 nix copy，只做 **rsync 增量**（`-aW --partial --bwlimit=450`）+ 状态页同步
  （`/srv/http/status/unstable-build.md` / `unstable-build.json`）。
- 实测：W1 运行日志逐包 `[ok] <pkg> ... signed=True(x.xs)`；重复运行全部 `[skip]`，不会重复签名。

### 15.13.3 定时器（已生效）

- 新增 `nixos/modules/unstable-build.nix`：`loongarch64nix-unstable-build.service`（串行 构建 → 发布 → 保留清理，
  `Type=oneshot`、`Nice=10`、`IOSchedulingClass=idle`、`TimeoutStartSec=6h`）+
  `.timer`（`OnCalendar=*-*-* 01:00:00`、`Persistent=true`、`RandomizedDelaySec=15m`）。
- 接线：flake 的 `nixosConfigurations.loongarch64-laptop` 加入该模块，`modules/laptop.nix` 中
  `services.loongarch64nix-unstable.enable = true`；rev/缓存目录/保留天数均为模块选项（默认 7 天）。
- 验证：`nixos-rebuild build` BUILD_EXIT=0；闭包内单元存在；`nixos-rebuild switch` 成功，新单元启动，
  `systemctl list-timers` 显示 **next 2026-12-04 01:08:24 CST**；stable 的 publish / check-updates timer 未受影响
  （次日 00:08 / 02:30 照常）。
- **服务端到端实测**：`systemctl start loongarch64nix-unstable-build.service` → 14 条 `[skip]` → rsync 192 narinfo
  （19 s）→ retention（0 条超期、0 删除、保留 192 条）→ `rsync --delete`；服务 26 s 完成，`status=0/SUCCESS`。

### 15.13.4 7 天保留清理（retention.py）

- 规则：state.jsonl 中超过 N 天的 ok 构建输出从独立缓存删除；**只删不被任何保留 narinfo 引用的路径**
  （被新包引用的旧依赖继续保留，保证依赖完整性）。
- 实测：生产 cache dry-run → 14 条状态、0 条超期（全部是今天的），保留 192 条 narinfo；
  /tmp 夹具（旧 a 被新 b 引用、旧 d 无引用）→ dry-run 只列 d，实删后 a/b 保留、仅剩 2 条 narinfo。
- 安全门槛：`--rsync --delete` 前要求本地 narinfo ≥ 50 条，否则拒绝对 VPS 删除，防止空缓存误删。

### 15.13.5 VPS 同步与客户端验证

- 同步：rsync 增量到 `/srv/http/cache-unstable/`（450 KB/s 限速，全程约 30 分钟）；完成后 VPS 侧
  **854,077,744 字节 / 192 nar / 192 narinfo**，与本地缓存逐字节一致（`du -sb` 相同、nar 数相同）。
- 签名：六包 narinfo 在公网均 HTTP 200，且各带 `loongarch64nix-unstable-cache-1` 签名（逐包 curl 验证）。
- 客户端：台式机从 unstable 独立源拉取 W1 包（隔离 store）：`nix copy --from <cache-unstable> --to
  'local?root=/tmp/w1-client-test' --option trusted-public-keys <unstable 公钥> …-cmake-4.5.0` →
  **COPY_EXIT=0（19.7 s）**，cmake 与依赖 curl 均从 unstable 源拉取并过签名校验。

### 15.13.6 边界与下一步

- 本卡只做 P3 第一增量：W2 六包（ffmpeg / mpv / gimp / qemu / firefox / telegram-desktop）与全量分级
  （§15.3.4 的 nix-eval-jobs 方法）未做；
- 定时器窗口 01:00 起（随机延迟 ≤15 分钟）、保留 7 天，按 PMO 2026-12-03 决策；
- 声明式配置已在笔记本 switch 生效；后续每次定时运行会复用同一套 run.py/publish.sh/retention.py。

## 15.14 W2 执行记录与白砚三项观察处理（2026-12-03）

**结论**：W2 六包全部构建成功并逐包签名入独立源（ffmpeg/mpv/gimp/qemu/firefox/telegram-desktop，
其中 gimp 真编 27 个派生、telegram 先遇 tlottie 测试失败后以「仅该包禁测试」的表达式修复并通过）；
白砚的三项非阻塞观察全部处理并实测。

### 15.14.1 W2 六包结果

| 包 | 构建(s) | 签名(s) | store path / 说明 |
|---|---|---|---|
| ffmpeg | 5.3 | 4.2 | `/nix/store/w8xzij8fnqj1jp8maagicjnww2k2v16b-ffmpeg-9.0.2-bin` |
| mpv | 2.0 | 0.5 | `/nix/store/srjg1lqx49pmzrbax5sy9shdgi267q5z-mpv-with-scripts-0.42.0`（**override 变体**：队列 `expr` 关 `youtubeSupport`，绕开龙芯缺失的 deno；stock `pkgs.mpv` 在龙芯不可求值） |
| gimp | 875.0 | 3.6 | `/nix/store/kbri7f1fnb2pchmkiz37wi6dgxfppgl7-gimp-3.2.8-man`（含主输出；27 个派生真编，负载 9.4/8 线程） |
| qemu | 29.5 | 12.7 | `/nix/store/gav5xdd7f6719hk5bp05dpdbaiyb716h-qemu-11.1.2` |
| firefox | 15.9 | 5.9 | `/nix/store/nfygn8qam3kh7rb8sx265di81s38q6yk-firefox-161.0` |
| telegram-desktop | 9514.9（2h38m35s） | 8.7 | `/nix/store/6iq1y8knjjix75662bq525swnhazndhf-telegram-desktop-7.4.4`（**override 路径**：stock 路径为 `/nix/store/9pf36s7lsjgvrw5sq6jx65808xj6wcgw-telegram-desktop-7.4.4`；见下方测试问题与修复） |

**telegram-desktop 的第一次失败与修复**：第一次构建（647.2 s）在依赖 `tlottie-1.0.6` 的测试阶段失败——
5 个 `dos::*` 用例报 `rendering did not finish within the frame budget`（时序敏感测试在龙芯上超帧预算），
属**测试环境问题而非代码不兼容**。修复方式：不改 nixpkgs 全局，只在本包的队列表达式里用
`pkgs.extend` 把 `tlottie` 的 `doCheck` 关掉：

```json
{"pkg":"telegram-desktop","wave":"W2","order":20,
 "expr":"(pkgs.extend (final: prev: { tlottie = prev.tlottie.overrideAttrs (old: { doCheck = false; }); })).telegram-desktop"}
```

改后 `nix build --dry-run` 由 8 个派生降到 4 个（tlottie 复用已构建版本），重试通过。

**对客户端的含义（重要）**：telegram-desktop 与 mpv 缓存里存的是**带 override 的变体**，不是 stock 路径——
- `doCheck` 会进派生环境：`tlottie.overrideAttrs (_: { doCheck = false; })` 改变 tlottie 的 drv 哈希
  （`w7p4ip31…-tlottie-1.0.6.drv` vs stock `n9g898kn…`），进而 telegram-desktop 整条路径都变
  （`6iq1y8kn…` vs stock `9pf36s7l…`）。**stock 客户端在同样 rev 下 `nix build nixpkgs#telegram-desktop`
  会 cache miss，仍需自己编 2h38m。**
- mpv 同理：stock `pkgs.mpv` 在龙芯上因 deno 依赖直接求值失败，缓存里的是 `youtubeSupport = false` 的移植变体。

要命中缓存，客户端必须在 nixpkgs 侧应用同样的 override（示例，按自己配置选 `nixpkgs.overlays` 或
`nixpkgs.config.packageOverrides` 之一）：

```nix
nixpkgs.overlays = [
  # telegram-desktop 需要：关掉 tlottie 的时序敏感测试（改变其 drv 后 telegram 路径才对上）
  (final: prev: { tlottie = prev.tlottie.overrideAttrs (_: { doCheck = false; }); })
  # mpv 需要：关 youtubeSupport（stock 在龙芯不可求值）
  # (final: prev: { mpv = prev.mpv.override { youtubeSupport = false; }; })
];
```

这是「缓存里存的是这个变体」而非「上游包已修好」；tlottie 的测试问题只在本管线里规避，未改 nixpkgs 全局。

### 15.14.2 队列的 `expr` 扩展（管线能力）

`queue.jsonl` 每项新增可选 `expr` 字段，覆盖默认 `pkgs.<pkg>`。用于两类场景：① 需要 override 的包
（mpv 关 youtubeSupport）；② 需要局部修正依赖的包（telegram 关 tlottie 测试）。表达式在
`run.py` 的 `let pkgs = import …; in <expr>` 上下文里求值，可引用 `pkgs` 与 `pkgs.extend`。

### 15.14.3 白砚三项观察的处理

1. **TimeoutStartSec 与窗口口径**：模块 `TimeoutStartSec` 从 6h 改为 **5h**（01:00 + ≤15m 随机延迟后起算，
   上限 ≈06:15，落在 01:00–06:00 窗口内）；已 `nixos-rebuild switch`（新系统 `33dqv6zh…`），
   `list-timers` next 2026-12-04 **01:0x**（随机延迟每次加载重掷；实测两次分别观测到 01:00:37 与 01:02:04，均在 01:00–01:15 内）。
2. **W0 signed 字段补记**：新增 `nixos/unstable-build/backfill_signed.py`——核对缓存 narinfo 的
   `Sig: loongarch64nix-unstable-cache-1` 后写回 `signed=true / sign_s=0.0 / sign_backfill`；先备份再原地更新。
   实测 8 条 W0 记录补记成功；补记后台账为 **21 条记录 / 20 条 ok / 20 条 ok 全部 signed**（含这 8 条补记；备份 `state.jsonl.bak-20261203-102452`）。
3. **声明式队列说明**：`README.md` 新增「队列更新（声明式）」——queue 由模块 `readFile` 嵌进 store、服务每次
   用 store 版本覆盖运行时文件，所以加包/改表达式 = 改仓库 + rebuild（或等每周 update），不要只改运行时文件。

### 15.14.4 发布与客户端验证

- 独立缓存：W1 结束 816 MB/192 narinfo → W2 结束 1,928,751,434 字节（约 1.8 GB）/628。
- VPS 同步：628 narinfo / 约 1.93 GB；W1→W2 之间分三次增量发布（pub2/pub3/pub4），每次 rsync 只传增量，限速 450KB/s；六包 narinfo 公网 200 且带 unstable 签名。
- 客户端命中：台式机隔离 store 拉取 firefox-161.0 → COPY_EXIT=0（311 条路径，含 firefox-unwrapped 与 pipewire 等完整依赖闭包）。
- 补充（白砚验收时补做）：telegram-desktop 按路径命中 `6iq1y8kn…` → COPY_EXIT=0（331 条路径、183 s），证明 2h38m 的产物在 unstable 源上完整可校验（**前提是客户端应用了上面的 override**）。

### 15.14.5 边界与下一步

- 本卡只做 P3 第二增量：W3（全量分级，§15.3.4 的 nix-eval-jobs 方法）未做；
- tlottie 的测试问题只在本包表达式里规避，未改 nixpkgs 全局；若上游修复（或龙芯性能变化）可去掉 `doCheck=false`；
- 定时器/保留/增量化沿用已生效的同一服务。

## 15.15 W3 全量分级执行记录（2026-12-03）

**结论**：用 `nix-eval-jobs` 对 loong-master `0ff1aae` 的完整包集跑了全量实例化评估（顶层 28,207 个 leaf），
并按 meta 与错误类型分成 A/B/E/D；再用 `nix build` 对「eval 层已拒绝的大包」与「eval 层通过的大包」做复核。
核心发现：

- **eval 层**：A 可直 build 候选 **21,053（74.6%）**、B 需移植 **2,863（10.2%）**、E 许可门禁 **1,255（4.4%）**、
  D 别名/移除 **2,167（7.7%）**、其他 eval 错误 869（3.1%）。合计 28,207。
- **eval-OK 不等于可构建**：A 类 10 个小包 9 个真实构建成功（`ncdu` 超时）；W0–W2 的 20 包中 18 个是
  「stock-eval-OK 且 stock 路径构建成功」（telegram 是 override 变体、mpv stock eval 失败，两者不计入），
  累计 **27 个 stock-eval-OK 包构建成功 + 1 个超时**。**真正 eval-OK 的大包只有 krita 和 ncdu，两次探测都超时、
  未定性**——所以 C 类（eval 通过但构建失败）的比例**未测**，21,053 是**实例化层上限**，不是可构建数。
- **7 个 eval 层就拒绝的大包**（chromium/electron/terraform/blender/obs-studio/kitty/zed-editor）用 `nix build`
  复核得到与 eval 相同的结论（不是构建期新失败）；价值是把 eval 错误细到**依赖级**：kitty→`simde-0.8.2`、
  zed-editor→`livekit-libwebrtc`、chromium/electron→Chromium 的 Rosetta Stone 表没有 loongarch64 条目。
- **容量**：按含 6 个桌面大包的 20 包样本估算约 **96 MB/包**（偏高估计），20G 配额约 **100–200 包**（保守按 200）、
  VPS 41G 余量约 400 包；A 候选全量约 **2.0 TB**，VPS 装不下——发布必须 curated + 按需。

### 15.15.1 方法与工具

- 工具：`nix-eval-jobs 2.35.4`（龙芯件从 nix4loong 缓存命中），8 核笔记本。
- 两轮评估（均只读、不写缓存）：
  1. 无 meta：119,496 条记录（顶层 28,207 + 嵌套 91,289）；
  2. 带 meta：同 119,496 条；第一次 8 workers 被 OOM 杀掉（nix-eval-jobs RSS 3.6 GB），改
     **3 workers + `--max-memory-size 3000`** 后完成、EXIT=0。
- 分类脚本：`nixos/unstable-build/classify_eval.py`（仓库内，可复跑）：
  `python3 classify_eval.py --input eval/meta2.jsonl --tsv eval/errors75.tsv`。
  - 处理 `meta.platforms` 的两种序列化形态：系统名列表，以及 nix-eval-jobs 输出的**结构化 pattern**
    （`{cpu:{bits}, kernel:{...}, abi:{...}}`）；pattern 按「未出现的字段=不限」匹配 loongarch64-linux。
- **口径说明**：loong-master `0ff1aae` 的顶层属性共 **28,933** 个；nix-eval-jobs 只遍历到 **28,207 个 leaf**
  （差值 **726** 个是函数/集合/别名等非派生属性）；嵌套子集（python3Packages 等）另产生 91,289 条，本表只统计顶层。
- 数据文件（笔记本）：`/srv/unstable-build/eval/{full.jsonl,meta2.jsonl,errors75.tsv,A_probes.tsv,C_probes.tsv}`；
  临时目录，重启可能清理，结论已写入本文。

### 15.15.2 全量统计（顶层 28,207 条目）

| 类别 | 数量 | 占比 | 说明 |
|---|---|---|---|
| A 可直 build 候选（eval 成功） | **21,053** | 74.6% | meta 按 pattern/字符串匹配后支持龙芯 19,985；`platforms` 为空 1,068；明确排除龙芯 **0**；broken 0 |
| B 需移植 | **2,863** | 10.2% | 全部来自 eval 层平台错误（hostPlatform/unsupported/refusing-eval/darwin） |
| E 许可门禁（unfree） | **1,255** | 4.4% | 策略问题（allowUnfree + 再分发评估），非移植 |
| D 不在上游/别名/移除 | **2,167** | 7.7% | removed 1,637 + renamed-alias 494 + not-a-derivation 26 + removed-broken 10 |
| 其他 eval 错误 | **869** | 3.1% | 多为 KDE Gear 5 移除类消息等 |
| 合计 | 28,207 | 100% | 与顶层 leaf 数一致 |

错误细类（顶层）：`platform-unsupported` 2,808、`removed` 1,637、`unfree-license` 1,255、`other` 869、
`renamed-alias` 494、`unsupported-system` 50、`not-a-derivation` 26、`removed-broken` 10、`darwin-only` 5。

**关于 `meta.platforms` 的修正（重要）**：上一版草稿把 16 个「eval 成功但 platforms 不含 loongarch64-linux
字符串」的包误判为 B——但它们在 meta 里用的是**结构化 pattern**（如 qemu 的 `{cpu:{bits:64}, kernel:{execFormat:{name:'elf'}}}`），
按 pattern 语义**支持** loongarch64。其中 **qemu 及其 5 个别名（qemu-utils/qemu-user/qemu_kvm/qemu_test/qemu_full）
在 W2 已实测构建发布**（`gav5xdd7…-qemu-11.1.2`，与本 rev 评估结果一致），直接证明「meta 列表没写龙芯」不等于不可用。
因此本表把 pattern 匹配纳入分类：16 个全部归回 A，B 只统计 eval 层真实平台错误；台账里 qemu 一类的 B 判定
必须按**实测**而不是 meta 字符串。

### 15.15.3 build 复核与抽样探测

**（1）eval 层已拒绝的大包——`nix build` 复核（7 个，验证「eval 拒绝的原因与 build 一致」）**：

| 包 | eval 层状态 | `nix build` 结果 | 错误原文（截取） | 归类 |
|---|---|---|---|---|
| chromium | ERROR | 1 s 失败 | `no chromium Rosetta Stone entry for cpu: loongarch64` | 其他 eval 错误（Rosetta Stone 架构表） |
| electron | ERROR | 2 s 失败 | 同上（走 Chromium 构建系统） | 其他 eval 错误 |
| terraform | ERROR | 0 s 失败 | `Refusing … 'terraform-…' because it has an unfree license ('bsl11')` | E |
| blender | ERROR | 0 s 失败 | `Refusing … 'blender-5.2.3' … not available on the requested hostPlatform` | B |
| obs-studio | ERROR | 1 s 失败 | 同上（obs-studio 自身） | B |
| kitty | ERROR | 1 s 失败 | `Refusing … 'simde-0.8.2' … not available on the requested hostPlatform` | B（依赖级） |
| zed-editor | ERROR | 0 s 失败 | `Refusing … 'livekit-libwebrtc-137-…' … not available` | B（依赖级） |

这 7 个本来就在 §15.15.2 的 B / E / 其他里（chromium/electron 计入「其他」869）；复核的价值不是「C 类证据」，而是把错误定位到**依赖级**
（kitty→simde、zed→livekit-libwebrtc、chromium/electron→架构表），并确认 eval 与 build 两层的原因一致。

**（2）eval-OK 大包探测（2 个：krita / ncdu，均超时、未定性）**：

| 包 | eval 层状态 | 探测结果 | 说明 |
|---|---|---|---|
| krita | OK（drvPath 在） | 152 s 超时 | 尚在构建重依赖，未定性 |
| ncdu | OK（drvPath 在） | 180 s 超时 | 在编 `lld-22.1.8` 依赖，未定性 |

**（3）A 类小包抽样（10 个）**：sl、figlet、toilet、pv、tree、lolcat、boxes、jp2a、cmatrix **9/10 BUILD_EXIT=0**
（1–19 s）；`ncdu` 超时（同上）。

**（4）累计口径**：W0–W2 的 20 包中，**18 个**是「stock eval-OK 且 stock 路径构建成功」——telegram-desktop
发布的是 override 变体（stock 路径 `9pf36s7l…` 在 tlottie 测试阶段失败）、mpv 的 stock 在龙芯不可求值，
这两个不计入；加上 A 类小包 9 个 → **stock-eval-OK 且真实构建成功 27 个，1 个超时（ncdu）**。

**结论**：eval-OK 只证明 `drvPath` 可实例化；唯二 eval-OK 的大包探测都超时未定性、C 类比例**未测**，
所以 **21,053 是实例化层上限**，不能当作可构建数对外。

### 15.15.4 失败模式 ↔ 已有方案匹配表

| 失败模式 | 全量数量（eval 层） | 已有方案/出处 | 覆盖评估 |
|---|---|---|---|
| 平台/依赖在龙芯不可用（hostPlatform、simde/livekit-libwebrtc 类依赖、预编译 x86/arm 二进制） | B 类 2,863 | 架构移植补丁：fork 的 qtwebengine/llama-cpp/vscodium/ghc；我们的 telegram、libreoffice、node-addon、pnpm 补丁成果 | 现有补丁仅覆盖约 10–20 个包，对 B 类覆盖率 <1%；多数需上游或厂商 |
| Chromium/Electron 架构拒绝（Rosetta Stone 表） | 抽样 2 例（eval 层即拒绝，计入「其他 eval 错误」869） | 无通用方案；需 V8/Chromium 龙芯移植（大工程） | 无现成；桌面 Electron 应用建议替代品 |
| unfree 许可门禁 | E 1,255 | 策略：allowUnfree + 再分发评估（stable 已按 Human 决策发布 unfree） | 可解（策略，不是代码） |
| 时序敏感测试失败（如 tlottie） | W2 1 例 | `doCheck=false` 局部 override（`expr` 机制已固化进管线） | 可解（局部，不污染全局） |
| 移除/改名/broken/非派生 | D 2,167 | 别名映射或用新名；不构建 | 可解（台账记录） |
| 其他 eval 错误（KDE Gear5 移除等） | 869 | 逐项分类，多数归 D | 待逐项 |

**已有补丁知识迁移结论**：我们历史上解决的 telegram/libreoffice/node-addon/pnpm 等补丁与 fork 的 9 条补丁，主要解决的是
「依赖/构建脚本对 loongarch64 的适配」这一类（对应 B 类中**依赖链**子集）；对 **Chromium/Electron 架构级**
失败没有积累，需要单独立项。

### 15.15.5 容量校准（VPS 49G / unstable 配额 20G）

- 实测：W0–W2 共 20 个包（含 gimp/telegram/ffmpeg 等 6 个桌面大包）→ 628 narinfo / 627 nar /
  **1,928,751,434 B** ≈ **96 MB/包**；这个样本偏桌面大包，**是偏高的估计**。
- 规划：20G 配额 ≈ **100–200 包**（保守按 200）；VPS 余量 41G ≈ 400 包；A 候选全量 21,053 × 96 MB ≈ **2.0 TB**
  （即使按一半估算也约 1 TB）——全量镜像不可行。
- 策略建议：只发布「上游缓存没有的、我们本地构建的」包（如自有 packages、补丁版、unfree 重打包）+ 系统闭包；
  其余包客户端从 cache.nixos.org / cache.nix4loong.cn 命中；按需构建走「入队 → 构建 → 发布」的同一管线。

### 15.15.6 override 台账字段（白砚建议落地）

§15.7.4 的包台账新增一列 **「变体/override」**：

| 字段 | 内容 |
|---|---|
| stock 路径 | 该 rev 下 `nixpkgs#<pkg>` 的 outPath（若可求值） |
| 变体路径 | 我们缓存里实际发布的 outPath |
| 客户端命中配置 | 让 stock 客户端对上变体路径所需的 override 片段（例：tlottie 关 doCheck / mpv 关 youtubeSupport） |
| 备注 | 为什么需要 override（测试时序/依赖缺失/许可策略） |

示例：telegram-desktop（stock `9pf36s7l…` vs 变体 `6iq1y8kn…`，需 `tlottie.overrideAttrs (_: { doCheck = false; })`）、
mpv（stock 在龙芯不可求值，需 `mpv.override { youtubeSupport = false; }`）。

### 15.15.7 边界与下一步

- 本卡只做 eval 层全量与**小样本 build 探测**；C 类的全量比例未测（唯二的 eval-OK 大包探测超时），不能外推；
- 下一步（P4）：① 对「eval-OK 的桌面/大包」做 C 类普查（build 探测，按 W2 的方式记录错误原文）；
  ② 发布纪律：按 §15.15.5 的 curated 策略，避免全量镜像；③ 把 override 台账字段用于后续每个变体包。

## 15.16 P4 执行记录：发布纪律落地 + curated 首批 50 包（2026-12-03）

**结论**：按 §15.15 的容量校准选了 **50 个 A 类小中型包**（batch `p4-curated1`）批量构建：
**49/50 构建成功并逐包签名入独立源**（1 失败），独立缓存从 1,928,751,434 B / 628 narinfo
增长到 **2,139,618,105 字节（约 2.0 GB） / 732 narinfo**，VPS 逐字节同步；发布纪律四项落地并实测：
构建窗口（已有 timer）、失败检查与重试策略（`permanent` 判定 + `--max-attempts`）、进展记录（`batch` 字段）、
回退预案（`rollback.sh`）；容量闸门（20 GiB）实测能拒绝超限发布。按本批实测速率，20G 配额可容纳
**约 260 个该类包**，与 §15.15.5 的 100–200 包估算一致（本批偏小包，比例略乐观）。

### 15.16.1 curated 首批清单与选择理由

从 A 类 21,053 个「声明支持」包里选 50 个小中型、使用频率高的包，四类各占约四分之一：

| 类别 | 包（50） | 选择理由 |
|---|---|---|
| 高频 CLI / 交互工具 | htop btop tree fzf zoxide starship delta lazygit tmux screen nano vim less eza tealdeer zellij yq | 日常高频、依赖浅、能最快验证管线；Rust/Go 版本提供「真实编译」样本 |
| 系统与文件工具 | unzip p7zip zip xz zstd lz4 duf dust procs tokei sd hyperfine entr direnv | 依赖少、构建快，覆盖 C/C++/Rust/Go 多种构建系统 |
| 网络与备份 | aria2 httpie axel rclone restic gh glab watchexec | 中大型 Go/Rust 真实编译，验证 3–6 分钟级构建 |
| 开发与基础库 | ninja meson patchelf ccache uv ruff black openssl gnutls | 工具链/基础库，后续构建会共用；uv/ruff 是重 Rust 样本 |

构建时长梯度（实测）：缓存命中 **0.3–4.7 s**（xz/patchelf/lazygit/nano/less/unzip）；小 C 工具 10–25 s（yq 10.9 s、duf 23.4 s、axel 24.7 s）；
Go/Rust 中等 **120–380 s**（sd 123.1、restic 143.0、rclone 181.5、hyperfine 176.3、tokei 285.2、dust 156.9、procs 372.6、bottom 378.9）；
重 Rust **414–1624 s**（tealdeer 413.4、watchexec 825.9、ruff 1493.7、zellij 1624.3）。整批 50 包本地构建合计约 7,516 s（约 2h05m）。

### 15.16.2 构建结果

- 批次：`p4-curated1`（wave=P4，queue.jsonl order 21–70）；rev = loong-master `0ff1aae`。
- 结果：**49 ok / 1 fail**；每条 `state.jsonl` 记录含 `pkg/rev/status/duration_s/out/signed/sign_s/log/batch`，新代码另含 `permanent`。
- 唯一失败：**uv 0.13.10**（120.2 s）——Rust 编译错误 `could not compile uv-fs (lib) due to 1 previous error`（E0432，vendored crate 与当前 rustc 1.99 不兼容），属 C 类真实编译失败样本（非平台/许可类，`permanent=false`；重试不会解决，需上游更新或降级 vendored 依赖）。
- 签名：每包 ok 后立刻 `nix copy` 进 `/srv/loongarch64nix-cache-unstable`（`loongarch64nix-unstable-cache-1`），
  49/49 带签名、0 条缺签名。

### 15.16.3 发布纪律（四项落地 + 实测）

1. **构建窗口**：沿用既有的 `loongarch64nix-unstable-build.timer`（01:00 起、`TimeoutStartSec=5h`、随机延迟 ≤15m）；
   本批为手动触发（`run.py`），窗口机制不变。
2. **失败检查与重试策略**（`run.py`）：
   - `--max-attempts`（默认 2）限制重试次数；
   - `permanent` 判定：平台不可用 / unfree / Chromium Rosetta / 已移除类错误 → 记 `permanent=true`，默认**不再重试**，
     避免每晚重复撞同一堵墙；重试语义（已修：`--retry-permanent` 单独即可强试，`--retry` 单独仍跳过永久失败），
     隔离夹具三种组合实测：无参数 → `[skip] nvramtool 永久失败（加 --retry-permanent 可强试）`；`--retry` →
     同样跳过；`--retry-permanent` → `[build] nvramtool ...` 真正重试；
   - 状态 `fail` 记录保留错误首行与日志路径，便于人工核对。
3. **进展记录**：`state.jsonl` 新增 `batch` 字段（本批回填 28 条历史记录，备份 `state.jsonl.bak-batch-20261203-145235`）；
   `progress.md`/`status.json` 继续每包刷新。
4. **回退预案**（新增 `nixos/unstable-build/rollback.sh`）：
   - `rollback.sh --batch <name> [--dry-run] [--yes] [--sync]`：读取 state 里该批次的 ok 输出 → 删除本地 narinfo+nar；
   - **引用保护**：仍被「批次外」narinfo 引用的路径不删（防止拆掉别人的依赖）。注意 References 是**完整 store 名**
     （`哈希-名字-版本`），targets 是裸哈希，比较前必须归一；本脚本修复了这个归一化 bug（否则保护永不触发）；
   - `--sync` 对 VPS 做 rsync --delete，带「本地 narinfo ≥50」安全门槛；
   - **真实缓存实测（dry-run）**：`--batch p4-curated1` → 目标 67 个路径（含多输出）、**可删 66、引用保护 1**：
     `0fy21jsc…-less-710`（本批 less 输出）仍被批次外的 `xww04fyy…-bat-0.27.0`（首批 W0 包）引用，不能删；
     约 488 MiB。若在没有引用保护的情况下回退，bat 的闭包会对所有客户端断裂——这就是该保护存在的理由。
   - 夹具（/tmp/rbfix）：批次内 A（无引用）→ 可删；批次内 B（被批次外 C 引用）→ 受保护，输出
     「引用保护（不删）：bbbb… cccc….narinfo」。
5. **回退后的重签**：rollback 只删缓存产物，`run.py` 的 `done_ok` 看 store 路径而不是缓存，所以回退过的包
   不会被自动重签；需要时用 `run.py --retry`（或 `--retry-permanent`，视失败类型）重新入队构建并签名。README 已注明。
6. **容量闸门**（`publish.sh`）：`UNSTABLE_MAX_BYTES`（默认 21474836480 = 20 GiB）；本地缓存超限时拒绝发布，
   `UNSTABLE_FORCE=1` 可越过。实测 `UNSTABLE_MAX_BYTES=1000 ./publish.sh` → 输出「缓存容量 1972 MiB / 上限 0 MiB」
   并 **RC=1 拒绝发布**。

### 15.16.4 容量校准执行

- 本批前：1,928,751,434 B / 628 narinfo（20 包）。
- 本批后：**2,139,618,105 字节（约 2.0 GB） / 732 narinfo**；VPS 同步后逐字节一致（2,139,618,105 B）。
- 按本批增量：201 MiB / 50 包 ≈ **4.0 MiB/包**（小中型包样本，比 §15.15.5 的 96 MB/包低）。
- 20G 配额按此估算 ≈ **约 5,000 个同类小包（按桌面大包的 96 MB/包 估算则约 200 个；混合场景以实测增长为准，配额闸门兜底） 个该类包**；建议节奏：每周 1 批（50 包左右）+ 每周 retention 清理，
  数月内保持在 20G 内；超出时按 §15.16.3 的闸门拒绝发布并触发清理。
- `retention.py --days 7 --dry-run`：本批后 **71 条状态、0 条超期可删、保留 732 条 narinfo**
  （7 天保留 + 引用计数联动正常；真实删除要等首批构建满 7 天）。

### 15.16.5 验证与证据

- VPS：`/srv/http/cache-unstable` 与本地逐字节一致（2,139,618,105 B / 732 narinfo）；本批抽样 narinfo 公网 200 + unstable 签名。
- 客户端命中：台式机隔离 store 拉取本批包 **rclone-1.76.0** → **COPY_EXIT=0（19 条路径，含 rclone 与 fuse 等依赖）**（此前未测过的包）。
- 纪律测试：配额闸门 RC=1；rollback dry-run 42/377 MiB；retention 0 删/保留 732；
  `run.py --dry-run` 对新队列可复现。

### 15.16.6 边界与下一步

- 本批为手动触发；下次定时运行会自动复用同一队列（含 P4），已完成的 70 包全部 `[skip]`；
- 50 包是小中型 curated 样本，不代表 A 类全量可构建率（§15.15.3 的 C 类比例仍未测）；
- 下一步（P5）：① 按 §15.16.3 的纪律把批次扩大（100–200 包/批，分多个 batch 记录）；② C 类普查（eval-OK 的桌面/大包）；
  ③ 逐步把高频包从「按需」转为「常驻发布」。

## 15.17 P4 收尾项 R10：unstable 管线 rev 自动跟随（2026-12-03）

**结论**：按观澜方案 A 落地 rev 自动跟随——rev 从 `/etc/nix/loongarch64nix-unstable-rev` 读取，文件缺失/非法时
回退钉死值 `0ff1aae…`（保留可复现性）；新增 `rev-check` 服务每日 00:30 查 loong-master head，合法 40 位 sha 才
**原子写入 0600** 并记 `rev.json`，相同不动、API 失败保持旧值绝不写空；构建前用 `nix flake metadata` 校验 rev 存在，
失败则跳过并告警。单测 8 项与端到端 5 个场景全部通过，已 `nixos-rebuild switch` 部署（rev-check next 00:30、
build next 01:03）。

### 15.17.1 设计（观澜方案 A）

- **可配置 + 可复现**：构建服务不再硬编码 `--rev`，而是调用 `rev-resolve.sh`：
  文件内容合法（40 位小写 hex）→ 用它；否则回退模块选项 `services.loongarch64nix-unstable.rev`（默认钉死 `0ff1aae…`）。
- **自动跟随**：新增 `rev-check` oneshot + timer（默认 `*-*-* 00:30:00`，构建 01:00 之前），查
  `https://api.github.com/repos/loongson-community/nixpkgs/commits/loong-master` 的 `sha`。
- **状态可追溯**：`/srv/unstable-build/rev.json` 记录 `{"result":"bump|same|warn","old","new","ts"}`。

### 15.17.2 实现（仓库文件）

| 文件 | 职责 |
|---|---|
| `nixos/unstable-build/rev-check.sh` | 拉 head → 校验 40 hex → 与文件比对 → 原子写入 0600 + rev.json；API 失败/非法 sha 保持旧值 + 告警 |
| `nixos/unstable-build/rev-resolve.sh` | 打印生效 rev：合法文件值，否则钉死回退（非法时 stderr 告警） |
| `nixos/unstable-build/test-rev.sh` | 纯本地夹具单测（7 情形 / 10 断言） |
| `nixos/modules/unstable-build.nix` | `revFile`/`revFollow`/`revCheckCalendar` 选项；构建服务「解析 → 校验 40 hex → `nix flake metadata` → `run.py --rev`」；`rev-check` service+timer |

### 15.17.3 防呆与失败语义

| 情况 | 行为 | 证据 |
|---|---|---|
| rev 文件不存在 | 回退钉死 `0ff1aae…`，正常构建 | 单测「无文件回退钉死值」 |
| rev 文件合法 | 原样使用 | 单测「合法文件值传入」 |
| rev 文件非法（非 40 hex） | 回退钉死 + WARN，正常构建 | 单测 + e2e 日志 `WARN rev 文件非法 'not-a-valid-sha'` |
| GitHub API 不可达/限流 | 保持旧值 + WARN + `rev.json` warn，不写空 | 单测「API 失败保持旧值」 |
| API 返回非法 sha | 拒绝覆盖，保持旧值 + WARN | 单测「API 非法 sha 拒绝」 |
| 合法但**不存在**的 rev | `nix flake metadata` 失败 → WARN 并跳过本轮构建 | e2e 日志 `WARN：rev deadbeef… 无法通过 nix flake metadata 校验（不存在/网络问题），跳过本轮构建` |
| 正常 head 变化 | 原子写入 0600 + `rev.json` bump | e2e：旧 rev `6aa9dfb5…` → `rev bump：6aa9dfb5… -> 0ff1aae…` |

### 15.17.4 单测与端到端

- 单测：`nixos/unstable-build/test-rev.sh` → **10 项断言全过**（本机与笔记本各跑一次）：
  无文件回退、合法值、非法值回退+告警、API 失败保持、API 非法 sha 拒绝、正常 bump、写入权限 0600、相同 rev 不覆盖文件且记 same。
- 端到端（笔记本，已部署 systemd 单元）：
  1. 文件设旧 rev `6aa9dfb5…` → `systemctl start rev-check` → 日志 `rev bump`、文件变 `0ff1aae…`、权限 600、`rev.json` 记 bump；
  2. 再跑一次 → `rev 未变：0ff1aae…`；
  3. 构建服务 → 日志 `使用 rev：0ff1aae…（rev 文件：/etc/nix/loongarch64nix-unstable-rev，钉死回退：…）`，70 包全部 `[skip]`，服务成功；
  4. 文件写非法值 → 构建服务 `WARN rev 文件非法 … 回退钉死值`，仍正常完成；
  5. 文件写合法但不存在 `deadbeef…` → 构建服务 `WARN：rev … 无法通过 nix flake metadata 校验，跳过本轮构建`（0 个包）。
- 当前 head 正好等于钉死 rev（`0ff1aae…`），所以这次 bump 是真实 API 结果，不是夹具。

### 15.17.5 限制与运维

- **只认完整 sha**：上游若 rebase/强推导致「同 sha 不同内容」，本机制无法检测（GitHub API 也给不出内容校验）；
  缓解是记录首次见到时间（`rev.json` ts），需要时人工比对 narHash。
- **bump 首夜成本**：新 rev 第一次构建会重跑整个队列（当前 70 包，含 Rust 大件约 2–3 小时），仍在 01:00 起 5h 窗口内；
  若想暂缓，把 rev 文件写回期望值即可（rev-check 次日会再按 head 更新，属设计行为）。
- **网络**：依赖 GitHub API 匿名调用（60 次/小时，每天 1 次足够，不需要 token）；失败保持旧值，不阻塞构建（不会写空）。
- **rev.json 语义**：只保留最新一次结果（bump/same/warn），历史在 journal；需要长期历史可改为追加写。
- **运维命令**：`systemctl start loongarch64nix-unstable-rev-check`（立即检查）；`cat /etc/nix/loongarch64nix-unstable-rev`；
  `cat /srv/unstable-build/rev.json`；`systemctl list-timers | grep unstable`（rev-check 00:30 / build 01:00）。

### 15.17.6 部署状态

- `switch` 后 `list-timers`：rev-check next **2026-12-04 00:30:21**、build next **2026-12-04 01:03:53**；
- rev 文件当前 `0ff1aae797fc469769d26895ac2a393ba5a01e17`（0600）；`rev.json` 最后一条为 bump 记录。

## 15.18 首个更新周期：巡检检出 → 构建 → 分发 → 桌面拉取（2026-12-03）

**结论**：按「巡检 → 构建 → 分发 → 客户端命中」的完整周期走通一次。nvchecker 巡检（2026-12-02T18:39Z）
唯一检出的更新是 **telegram-desktop v7.4.7**（上游 2026-11-26 发布；其余 caelestia-dots / libreoffice-stable /
kernel-stable / nixpkgs-loong 均无变化）。而 loong-master 与上游 nixpkgs 的 telegram 都还停在 7.4.4，
所以这次是**本地版本提升（uplift）**而非 rev 跟随：在 loong-master `0ff1aae` 上覆盖 `telegram-desktop-unwrapped`
到 7.4.7，并补上 7.4.7 新增的 Rust 组件（TelegramWidgetHelper）与 wallet-engine 新 API，构建成功
（8675.2 s（2h24m35s））→ 签名入 unstable 源 → VPS 同步 → 台式机按路径拉取命中（COPY_EXIT=0（见 §15.18.4 客户端验证））。

### 15.18.1 巡检数据（nvchecker，2026-12-02T18:39:39Z）

| 项目 | 巡检值 | 与现状 |
|---|---|---|
| telegram-desktop | v7.4.7（2026-11-26T21:51Z） | **新，需构建** |
| caelestia-dots | v2.5.0 | 相同 |
| libreoffice-stable | 26.8.3 | 相同 |
| kernel-stable | 7.3.7 | 相同 |
| nixpkgs-loong | 0ff1aae797fc469769d26895ac2a393ba5a01e17 | 相同 |
| liblol / la_ow_syscall | debian/v0.1.11-1 / debian/0.1.0 | 相同 |

结论：本周期只需处理 telegram；其余「巡检检出更新项」当前无新版本可发布。

### 15.18.2 7.4.7 的移植难点与解法

只把版本号与源码 hash 换掉（第一次尝试）会在 CMake 配置阶段失败，因为 7.4.7 相比 7.4.4 多了两个
**外部组件的新要求**：

1. **TelegramWidgetHelper（Rust）**：7.4.7 新增 `twidget`（+ `nova-safe`）子模块，CMake 要求 `cargo`：
   ```
   CMake Error at Telegram/cmake/lib_widget_helper_rust.cmake:28:
     cargo was not found: TelegramWidgetHelper needs the Rust toolchain … or set TDESKTOP_CARGO.
   ```
   解法（写进队列表达式）：
   - `fetchCargoVendor` 预取 `Telegram/ThirdParty/twidget/rust/Cargo.lock` 的 crates（hash
     `sha256-NAjFvRuwebJ3sWVNhnEfyzBa3i8MTFG3lHJ7f3Keqb4=`）；
   - `nativeBuildInputs` 加 `cargo`/`rustc`，`TDESKTOP_CARGO` 指向 nixpkgs 的 cargo；
   - **关键坑**：仅设 `CARGO_HOME=<vendor>` 不够（cargo 离线仍查 index 报 `no matching package named xsum`）；
     需把 vendor 的 `.cargo/config.toml`（含 `vendored-sources` 替换）复制到源码 `.cargo/` 并替换 vendor 占位符
     （在 `preBuild` 做），同时把 cmake 里的 `-DHELPER_CARGO_HOME=` 改名（`-DHELPER_CARGO_HOME_DISABLED=`）
     避免 cmake 用空 CARGO_HOME 覆盖我们的环境。
2. **wallet-engine 新 API**：7.4.7 的 `wallet_session.cpp` 使用了 `UnsupportedSendMode`、`NftTransferUnavailable`、
   `gasless` 等新接口；nixpkgs 现有的 wallet-engine 用的是旧 `desktop-app/patches` 补丁（commit `aec47495…`），
   在 2458/2542 处编译失败。tdesktop 7.4.7 的 `prepare.py` 把 patches 仓钉在 **`b6ab1d68…`**——用该 commit 的
   `wallet-engine.patch`（`sha256-R9zeNHfgVt6GuhPIz1Xq30sTCdDpBLvgarBZLw++LP4=`）覆盖 wallet-engine 的 `patches`
   即可（该 patch 不涉及 Cargo.toml，cargoHash 不变）。
3. tlottie 的 `doCheck=false` 移植 override 继续保留（7.4.4 起就有的时序测试问题）；tg_owt 仍用 nixpkgs 的
   `0-unstable-2026-11-11`（7.4.7 未改）。

### 15.18.3 管线扩展与队列

- `run.py` 新增 **`--only <pkgs>`**（定向处理队列里指定包）与 **`--force`**（已有 ok 记录也重建，配合 `--only`
  做「某个包的上游更新」）；`--retry` 与 `--max-attempts` 语义不变。
- `queue.jsonl` 里 `telegram-desktop` 的 `expr` 切到 7.4.7 组合表达式（版本/源码 hash + Rust 组件 + wallet-engine
  补丁 + tlottie override），batch 记为 `update-cycle1`。
- 本周期构建命令：
  `python3 run.py --rev 0ff1aae… --only telegram-desktop --force --retry --max-attempts 10`
  （预评估：wallet-engine 相关 4 个派生 + telegram 2 个派生需本地构建）。

### 15.18.4 构建、签名与分发

| 项 | 值 |
|---|---|
| 构建 | 8675.2 s（2h24m35s），`/nix/store/y64ji56v9l1xpqxpz7a0fvf2gxpamc9f-telegram-desktop-7.4.7` |
| 签名 | 自动 `nix copy` 入 `/srv/loongarch64nix-cache-unstable`（`loongarch64nix-unstable-cache-1`） |
| 缓存 | 2,245,163,357 字节（约 2.1 GB） / 735 narinfo（构建前 2,139,618,105 B / 732；+105,545,252 B / +3 narinfo） |
| VPS | `/srv/http/cache-unstable` 与本地逐字节一致（2,245,163,357 B） |
| 客户端 | **台式机**从 unstable 源按路径拉取 **telegram-desktop 7.4.7** → COPY_EXIT=0（07:16 补测）；笔记本隔离 store 同命令等价验证 COPY_EXIT=0 |

### 15.18.5 客户端验证（台式机补测成功 + 笔记本备用）

- **台式机（192.168.50.14）**：07:13 恢复（R13 现场回退完成、NixOS 27.05 正常启动），07:16 执行
  `nix copy --from https://…/cache-unstable --to 'local?root=/tmp/tg747-client-test' --option trusted-public-keys <unstable 公钥> /nix/store/y64ji56v9…-telegram-desktop-7.4.7`
  → **COPY_EXIT=0**（`CLIENT_OK`），telegram 7.4.7 与 qtwayland/kcoreaddons 等依赖均从 unstable 源拉取并过签名校验。
- 备用：笔记本隔离 store 用同一命令 → **COPY_EXIT=0**（`FALLBACK_OK`）。
- 说明：台式机在 02:20–07:13 期间离线（R13 现场回退），期间按卡面前置未提前提交；恢复后按 Thread 约定的一键命令补测通过。

### 15.18.6 更新周期的标准流程（沉淀）

1. **巡检**：`check-updates.timer`（nvchecker，每日 02:30）→ `/srv/loongarch64nix-cache-state/updates.json`；
2. **判定**：新版本且上游 nixpkgs 未跟上 → 本地 uplift（版本/源码 hash + 外部组件适配）；
3. **排队（必须部署）**：改仓库 `nixos/unstable-build/queue.jsonl` 里该包的 `expr` → **`nixos-rebuild switch`**
   （队列由模块 `builtins.readFile` 嵌进 store，**不 switch 则 nightly 仍用旧表达式**，rev bump 后会把 uplift 重建回旧版本）；
   或 rev bump 后由 nightly 全量跟上（此时 queue 必须已是新表达式）；
4. **构建**：`run.py --only <pkg> --force`（定向）或 nightly timer（全队列）；`--only/--force` 需随 switch 部署到 store 的 run.py；
5. **发布**：自动签名 + `publish.sh`（配额闸门）+ VPS 同步；
6. **验证**：VPS 逐字节 + 客户端按路径拉取命中；
7. **记录**：本节 + `state.jsonl`（batch 字段）+ `rev.json`/`progress`。

**踩过的坑（白砚验收发现）**：只改仓库不 switch，store 队列仍是旧表达式；nightly 覆盖 `/srv/unstable-build/queue.jsonl` 后，
7.4.7 的 uplift 只活在 state 记录里——下一次 rev-check bump 到新 rev 时 `done_ok(telegram-desktop, 新 rev)` 无记录，
会用旧表达式重建 7.4.4。**改 expr 后必须 switch + 手动同步一次运行时队列**。

### 15.18.7 部署状态（收尾 switch）

- **问题**：本卡 ad-hoc 构建 7.4.7 时只改了仓库，未 `nixos-rebuild switch`——store 里的 queue/run.py 仍是上一版
  （queue 无 v7.4.7、run.py 无 `--only/--force`），12-04 01:09 nightly 已用旧 store 队列覆盖运行时。
- **修复（返工，已执行）**：从仓库当前状态 `nixos-rebuild switch` → **current-system
  `msyyizp78w396pan8kxwlfyw3p5b1rnr-nixos-system-loongarch64-laptop-27.05.20261127.6aa9dfb`**
  （SWITCH6_EXIT=0）；`systemctl cat` 指向新单元脚本 `3jl6f2h8…-unit-script-loongarch64nix-unstable-build-start`，
  其引用的 **store 队列 `5r0jfmbr…-loongarch64nix-unstable-queue.jsonl` 含 `v7.4.7`（grep -c = 1）**、
  **store run.py `q75ql7kg…-loongarch64nix-unstable-run.py` 含 `--only`（2 处）与 `--force`（1 处）**；
  再 `install` 该 store 队列到 `/srv/unstable-build/queue.jsonl`（70 行），对运行时 queue 的 telegram expr 求值
  → **version 7.4.7 / out `y64ji56v9l1xpqxpz7a0fvf2gxpamc9f-telegram-desktop-7.4.7`**（batch=update-cycle1）。
- **风险提醒**：未 switch 时下一次 rev bump 会把 telegram 重建回 7.4.4（uplift 被静默撤销）；本节即该风险的处置记录。

### 15.18.8 边界与下一步

- 7.4.7 是我们自己维护的 uplift（nixpkgs 上游尚未更新）；当 nixpkgs/loong-master 跟上后，应把队列 expr
  退回默认 `pkgs.telegram-desktop` 并删除本节的 override，避免长期维护两份补丁。
- 本轮只有 telegram 一项有更新；「其余巡检项」的构建发布要等它们真正出新版本。
- 构建耗时约 8675.2 s（2h24m35s）（含 wallet-engine 重建与全量 unwrapped 编译；3A6000 上 Rust/C++ 混合工程的正常成本）。
- **台式机离线**：02:20–07:13 因 R13 现场回退离线，恢复后 07:16 补测 COPY_EXIT=0；期间以笔记本隔离 store 的等价命令先行验证源与签名正确性。

## 15.19 失败发现与及时干预机制（2026-12-04）

**结论**：unstable 管线补上「失败主动告警 + 标准处理流程」：
构建失败的每个包、发布/保留/服务级失败，都会写结构化失败台账（`failures.jsonl` + `failures.md`）并输出
`ALERT` 到 journal；配置 webhook 后同时推送（ntfy/Telegram/通用 HTTP）；失败台账随 `publish.sh` 发布到状态页。
处理流程固化为 `nixos/unstable-build/RUNBOOK.md`（发现→诊断→修复→switch→定向重跑→验证→发布），
并用「故意注入错误表达式」的模拟验证了告警触发与恢复。

### 15.19.1 告警链路

| 触发点 | 实现 | 内容 |
|---|---|---|
| 单个包构建失败 | `run.py` 每次 `status=fail` 后调用 `notify-failure.sh --stage build` | 包名、错误首行、退出码、rev、日志路径、状态页链接 |
| publish 失败 | 服务脚本 `set -E` + `trap ERR` → `notify-failure.sh --stage publish` | 阶段、错误、退出码 |
| retention 失败 | 同上（`--stage retention`） | 阶段、错误、退出码 |
| 服务其它失败 | 同上（`--stage service`） | 阶段、错误、退出码 |
| 无 webhook 配置 | 仍写 journal（`ALERT ...`）+ 台账 | 不会静默丢失 |

- 落盘：`/srv/unstable-build/failures.jsonl`（追加，结构化）、`/srv/unstable-build/failures.md`（最近 20 条表格）；
- 状态页：`https://loongarch64nix.homebrewloongarch64.site/status/unstable-failures.md`（`publish.sh` 同步）；
- webhook：`UNSTABLE_ALERT_WEBHOOK` 或 0600 文件 `/etc/nix/loongarch64nix-unstable-webhook`；POST JSON
  `{text,stage,pkg,error,exit,rev,status_url}`；超时 10s，失败只记录不阻断构建。

### 15.19.2 配置（选最可靠易维护的通道）

- **默认（零配置）**：journal + 状态页 + 台账——任何失败都能查到，无需外部依赖；
- **手机推送**：写 ntfy topic URL 到 `/etc/nix/loongarch64nix-unstable-webhook`（0600）；
- **Telegram bot**：模块选项 `services.loongarch64nix-unstable.alertWebhook` 指向 sendMessage API
  （token 不入库；也可用本地转发脚本）；
- 模块选项：`alertWebhook`（字符串）、`alertWebhookFile`（默认 `/etc/nix/loongarch64nix-unstable-webhook`）。

### 15.19.3 标准处理流程（Runbook）

完整版见 **`nixos/unstable-build/RUNBOOK.md`**，五步：

1. **发现**：告警（journal/状态页/webhook）→ 看 `failures.jsonl` 最新一条（阶段/包/错误/日志）；
2. **诊断**：`tail -50 logs/<pkg>-<rev8>.log` + journal，区分 eval / build / 发布层；
3. **修复**：改 `queue.jsonl` 的 `expr` 或补丁/版本（参考 §15.18.2 的 Rust/wallet-engine 例子）；
4. **部署**：`nixos-rebuild switch`（queue 由模块 readFile 嵌 store，不 switch 则 nightly 用旧表达式）；
5. **定向重跑**：`run.py --only <pkg> --force --retry --max-attempts 5` → 验证（signed/逐字节/客户端命中）→ 发布。
   常见错误速查表见 RUNBOOK §4。

### 15.19.4 模拟实测

在隔离 base `/tmp/alertsim`（不碰生产台账/缓存）用本地 webhook 接收器实测：

1. **注入错误表达式**：`{"pkg":"failtest","expr":"throw (\"injected failure (#81 simulation)\")"}` →
   run.py `[fail]` → `failures.jsonl` 一条（`stage=build`、包名、`error: … while calling the 'throw' builtin`、exit=1、
   rev、日志路径、状态页），`failures.md` 表格生成，webhook 收到 JSON（`ALERT_WEBHOOK_OK`）；
2. **发布阶段告警**：`notify-failure.sh --stage publish --error "模拟：publish 超配额被拒绝" --exit 1` →
   `failures.jsonl` 第二条（`stage=publish`）、webhook 第二条；
3. **恢复**：把 failtest 表达式改为 `pkgs.hello` → `run.py --only failtest --force --retry` → `[ok] 1.9s`
   （恢复路径走通，不再告警）；
4. 实测后清理隔离 base 与 webhook 接收器；生产 `failures.jsonl` 未被写入。

### 15.19.5 边界

- 告警通道依赖 webhook 可用性；不可用时仍有 journal + 台账（`ALERT_WEBHOOK_FAIL` 会写进 stderr/台账）；
- `failures.md` 只展示最近 20 条，`failures.jsonl` 追加不删（审计）；
- 服务级 trap 依赖 bash `set -E`（已启用）；run.py 内部单包失败不会中断整轮构建（继续处理后续包）；
- 告警不是「失败即重启」：不自动重试修复，必须按 Runbook 人工/代理介入（避免坏表达式反复重建）。

### 15.19.6 超时与被信号终止的台账覆盖（2026-12-11）

- **背景**：12-11 06:02 构建服务撞 `TimeoutStartSec=5h` 被 SIGTERM 杀掉（journal「start operation timed out.
  Terminating.」），`trap ERR` 不覆盖信号杀，台账无记录、无人收到告警（§15.21.1 已如实登记此缺口）。
- **机制**：模块给 build 服务新增 `ExecStopPost`（系统单元收尾步骤），读取 systemd 提供的服务结果变量
  `$SERVICE_RESULT`：`success` 正常结束不记；`exit-code` 已由 `trap ERR` 记账告警（跳过防重复）；其余结果
  （timeout/signal/watchdog 等）写台账并调告警脚本。只改 `nixos/modules/unstable-build.nix` 与
  `notify-failure.sh`，`run.py` 未动。
- **受控测试（2026-12-11，笔记本临时单元 + 临时目录，未动生产）**：
  - A 情形：oneshot 作业 `TimeoutStartSec=8` 自杀 → journal 复现「start operation timed out. Terminating.」
    （与真实事故同一签名）→ ExecStopPost 触发 → 台账新增 1 行（`stage=service`、error=「构建服务以
    timeout 结束（trap ERR 覆盖不到，经 ExecStopPost 记账）」、exit=killed、delivery=skipped）；
  - B 情形（exit 1）与 C 情形（正常成功）：台账保持 1 行——跳过逻辑验证通过，不产生重复告警。
- **生效路径**：模块改动经「提交 → 推送 → 笔记本 pull → switch」生效（PMO 安排）；生效前生产单元
  无 ExecStopPost，超时被杀仍不记账。

### 15.19.7 触达验收标准与真实触达演练

- **验收标准改为「有人收到」**，不是「接口返回成功」。台账记录自本日起含两个新字段：
  `delivery`（ok=接口接受、fail=发送失败、skipped=未配置 webhook）与 `http`（接口返回码，或
  `curl_error`=进程级失败）；`failures.md` 增「触达」列；老记录无字段显示「-」。
- **12-04「config test - 告警链路已通」记录的现状**：那是接口级测试，且很可能是在别的机器上执行的。
  2026-12-11 从笔记本侧实测，该 webhook 端点**从未可达**（详见下）。因此 12-04 至 12-11 期间台账里的
  3 条真实构建失败（uv、ffmpeg-clang23、gimp-clang23）的告警均**未触达任何人**。
- **真实触达演练（2026-12-11）**：经真实 webhook 链路发出一条标注「演练」的告警（仅一次），接口返回
  **http=000（连接失败）**，生产台账如实记 `delivery=fail`。诊断（webhook 地址全程未打印）：端点主机为
  无点号裸机名，笔记本 DNS 解析失败（公网 DNS 正常）；直连与本地代理均 000；其疑似 IP 的对应端口是
  代理服务而非 HTTP webhook 端点。**结论：告警链路从笔记本侧从未真正通；端点需 Human 拍板修正
  （换可达端点或补解析），修正后重跑一次触达演练，预期 `ALERT_WEBHOOK_OK`。**
- **夹具**：`nixos/unstable-build/test-alert.sh`（7 断言：2xx/5xx/进程级失败/未配置/老格式记录兼容/
  webhook 地址与令牌不外泄），本机全过。
- **解除记录（2026-12-11 12:3x 收尾）**：Human 授权 PMO 定告警地址，采用实测过的 ntfy 私有频道
  （频道名不落文档，只落在两个 0600 文件里）。生产 webhook 文件就位（0600）后按 RUNBOOK §6.2 只发一次
  演练 → `ALERT_WEBHOOK_OK http=200`，生产台账记 `delivery=ok`，服务端读回同一条演练消息 ok；Human 在
  手机端的订阅确认由 PMO 补验收。告警链路自此从「从未真正通」变为「接口接受 + 服务端可读回」。

### 15.19.8 分发服务器失联检查（deadman-check）

- **背景**：整条链（rev-check/构建/签名/发布/巡检/告警）都在笔记本上跑；笔记本夜间掉线时所有定时任务
  都不跑，「没有告警」与「一切正常」看起来一模一样（笔记本 12-10 曾因无线网络离线 3 小时）。
- **机制**：`nixos/cache-node/deadman-check.sh` 在分发服务器（VPS）上运行，检查 `/srv/http/status/` 下
  `status.json`（`checked_at`）与 `unstable-build.json`（`updated_at`）的更新时间（JSON 字段优先、
  文件 mtime 兜底）；任一超过 26h 未更新（或缺失/损坏）→ 经同一 webhook 链路报警，写
  `/srv/http/status/deadman-alerts.jsonl`（与 `failures.jsonl` 同口径，含 delivery/http 字段），并刷新
  `deadman.json` 快照（随状态页公开，外部也能看到「失联检查本身还在跑」）。`--dry-run` 演练模式只打印
  判定与将要发送的告警，不发送、不写文件。
- **演练验证（2026-12-11，模拟过期时间戳，真实状态文件未改动）**：48h 过期/全部新鲜/文件缺失三情形
  判定全部正确；stub webhook 全链路（台账 delivery=ok/http=200、快照内容完整、webhook 地址与令牌
  不外泄）；无 JSON 时间字段时 mtime 兜底验证通过。
- **安装方式（定时任务）**：已装到 VPS——脚本 `/usr/local/sbin/deadman-check.sh`（755）、systemd 定时器
  `deadman-check.timer`（每小时第 13 分钟，Persistent），首轮 03:13 UTC 已触发；webhook 地址文件
  （0600）已随端点落地一并就位。真实模式首跑 rc=0 只写快照不告警；快照含 `webhook_configured` 字段
  （公网可见，当前为 true）；演练模式 `DEADMAN_NOW=+48h` 验证「会发告警」（WOULD_ALERT）不制造真实告警。
- **边界**：本检查发现的是「状态页不更新」；若 VPS 本身宕机则无法自告警（更深一层的外部监督属后续
  可选事项）。

## 15.20 自定义产物的发布出口（2026-12-10）

unstable 队列（queue.jsonl + run.py）只管 nixpkgs loong-master 的普通包。chromium、内核变体、
electron/DSH 等**专项构建产物**不进队列，统一走通用发布脚本：

- 发布：`nixos/cache-node/publish-artifact.sh`（签名 → stable/unstable/双缓存 → rsync VPS → 公网 narinfo 逐路径验证；
  复用本文的 20G 配额闸门与失败告警钩子）；
- 客户端验证：`nixos/cache-node/verify-pull.sh`（narinfo + path-info + 可选 --pull；`--system-config` 验证机器
  nix.conf 是否已够用）；
- 台式机双源固化：`nixos/modules/nix.nix` 已加入 unstable 源 substituter 与公钥，部署与实测记录见
  **`docs/20-instant-update.md`**。

## 15.21 clang-23 泳道与 rev 68877f09 全量更新（2026-12-11）

### 15.21.1 rev 68877f09 全量更新（完成）

- 00:34 rev-check 自动 bump：`75ff1aea…` → `68877f09…`；01:02 nightly 批构起跑，70 包在新 rev 下全量重建
  （done_ok 按 (pkg, rev) 键，旧 rev 的 ok 不计入）。
- **结果：ok=69 / fail=1**（uv 0.13.10，`error[E0432]`：linux-raw-sys 缺 loongarch64 的 FIEMAP ioctl 常量，
  与 P4 同类的确定性永久失败；复跑确认）。
- **超窗事件（如实记录）**：服务 06:02:51 撞 `TimeoutStartSec=5h` 被 SIGTERM——全量 rev 重建首次超窗
  （telegram 2.6h + zellij 28min + Rust 工具群真编叠加）。尾部 ruff/black/openssl/gnutls 由人工
  `run.py --only … --retry` 接续完成；publish.sh 手动补跑。**两个管线改进点（留后续卡）**：
  ① `trap ERR` 不覆盖 SIGTERM 超时杀（本次未产生告警台账，journal 有）——补 EXIT/TERM trap 或 systemd
  OnFailure；② 5h 窗口装不下全量 rev 重建——放宽到 8h 或 rev-bump 夜单独窗口。
- 发布：VPS 与本地逐字节一致（4,386,120,223 B / 808 narinfo）；ffmpeg 9.0.2、firefox 162.0 等新版本可见。

### 15.21.3 泳道首夜结果（2026-12-11 08:00–08:25，全部完成）

- **8/8 成功并签名**（全部 clang 23.1.5 真编）：qemu 1437.8s / sqlite 1022.4s / ffmpeg 557.4s / gimp 495.9s /
  openssl 467.7s / python3 323.6s / zstd 42.5s / xz 36.0s。
- 两个首败（ffmpeg/gimp，OpenMP 族）修复后 retry 一次通过（根因与修法见 §15.21.2 适配记录）。
- 发布：publish.sh 增量 rsync 完成，VPS 4,644,331,308 B / 829 narinfo（与本地逐字节一致）。
- **台式机验证（日常普通用户，--system-config 零覆盖）**：拉取 `ffmpeg-9.0.2-bin`（clang 版）14.3s 完成 +
  `nix store verify` 过；**实跑 `ffmpeg -version` 输出「built with clang version 23.1.5」**。
- 泳道产物命中注意（与 override 台账同理）：这些是 `stdenv` 覆盖变体，客户端要命中须用同款 expr
  （包台账见 §15.7.4 同规则）；`verify-pull.sh --cache unstable --pull <路径>` 按路径验证不受此限。

### 15.21.2 clang-23 泳道（编译器优化延续至全包）

设计（2026-12-11 定稿，eval 级验证已做）：

- **机制**：queue.jsonl 新增 `-clang23` 命名条目，`expr` 用 `(pkgs.<包>.override { stdenv = pkgs.llvmPackages_23.stdenv; })`。
  pkg 名不同 → done_ok 键不与 gcc 版冲突；批次字段 `batch=clang23-1` 隔离台账；复用现有断点续跑/签名/告警全部机制。
- **语义（如实标注）**：`stdenv` 覆盖只换**该包自身**的编译工具链（clang 23.1.5），其依赖保持默认 gcc 构建
  （nixpkgs 在 Linux 上 clang stdenv 仍用 libstdc++，C++ ABI 兼容）。「全包 clang-23」的彻底形态
  （stdenv 全局替换、全部依赖重建）是另一个量级的大工程，不在本轮。
- **第一批 8 包**（C/C++ 占比高、单包编译时间可控）：ffmpeg / qemu / gimp / python3 / openssl / sqlite / xz / zstd。
  telegram-desktop / firefox / mpv（wrapper 结构）留到第二批（单包 2.5h+，需占满整个夜间窗口）。
  第二批表达式已 eval 验证（rev 68877f09）：mpv 要把 clang 打进 `mpv-unwrapped`
  （`(pkgs.mpv.override { youtubeSupport = false; mpv-unwrapped = pkgs.mpv-unwrapped.override { stdenv = pkgs.llvmPackages_23.stdenv; }; })`）；
  firefox 的 `pkgs.firefox.override` 不接 browser/unwrapped 参数，要重新 wrap
  （`(pkgs.wrapFirefox (pkgs.firefox-unwrapped.override { stdenv = pkgs.llvmPackages_23.stdenv; }) { })`，
  实测 drvPath 可得，firefox 在该 rev 已升至 162.0）；telegram 沿用 7.4.7 uplift 表达式、clang 打进 uw 的
  callPackage 层，wave-2 开工时先 eval 再入队。
- **容量纪律**：clang 变体全部是本地真编译（任何缓存都没有这些路径），8 包估计 2.5–3.5 小时，
  在 5h TimeoutStartSec 窗口内；超时由下一夜续跑（done_ok 保住已完成项）。
- **eval 验证（rev 68877f09）**：8 条 expr 全部 tryEval 成功且 drvPath 与 stock 不同
  （ffmpeg 9.0.2 / gimp 3.2.8 / openssl 3.5.9 / python3 3.14.10 / qemu 11.1.2 / sqlite 3.54.0 / xz 5.8.4 / zstd 1.5.7）。
- **部署顺序（关键）**：queue.jsonl 由模块 readFile 嵌 store，switch 会让变了的服务重启——
  **必须等当夜 gcc 波次跑完再 switch 笔记本**，否则杀掉进行中的构建。switch 后
  `run.py --only ffmpeg-clang23,qemu-clang23,… --rev $(cat /etc/nix/loongarch64nix-unstable-rev)` 定向跑泳道，
  或随次夜 nightly 自动处理。
- **实际首发采用的是「运行时队列先行」变体**（2026-12-11 06:50）：rev 68877f09 波次 06:31 收完时仓库改动尚未推送
  （本地 main 领先 origin/main 若干提交），为不当夜等待，把 8 条 clang23 条目**原样**（与仓库逐字节一致）追加进
  运行时队列 `/srv/unstable-build/queue.jsonl`（先备份 `.bak-85`）并手动 `--only` 起跑；仓库推送+笔记本 switch 后
  声明式内容与运行时一致，done_ok 键相同、不会重复构建。这是首个更新周期以来认可的「ad-hoc 先行、声明式随后固化」路径，
  唯一注意事项：服务每次启动会用 store 队列覆盖运行时文件，未 switch 前的 nightly 不感知泳道条目（不会误建）。
- **第一批适配记录（泳道首夜的预期功课）**：
  - ffmpeg-clang23 首跑失败（112s，configure 层）：`vidstab >= 0.98 not found using pkg-config`。
    根因经最小实验证实：vid.stab 的 `vidstab.pc` 的 `Libs` 带 `-fopenmp`，clang stdenv 的链接路径里没有
    libomp（wrapper 探针实测 `找不到 -lomp`；gcc 内建 libgomp 所以 stock 无此问题）。修法：
    expr 追加 `llvmPackages_23.openmp` 进 buildInputs（`…overrideAttrs (o: { buildInputs = … ++ [ pkgs.llvmPackages_23.openmp ]; })`），
    修正后 drv `bq72nh8a…`（与失败 drv `f72nzgw0…` 不同），复跑 `--retry` 补建。OpenMP 类依赖（gegl/babl 之于 gimp）
    属同一风险族，首夜逐包观察。

## 15.22 撞 5 小时上限后的自动接续（2026-12-11）

背景：全量重建一个 rev 时 5h 窗口装不下（2026-12-11 06:02 超时实证），以前要人工接续。现在的机制：

- **时间线**：主段 01:00（预算 270 分钟，最晚 06:00 收）→ 接续段 07:30（预算 240，最晚 12:30 收）→
  当天最后一段 13:00（预算 240，队列仍未完结则写台账+告警剩余清单）。段间不重叠；run.py 的 flock
  保证到点而未结束的段让后一段秒退，不会起第二个构建实例。每段硬上限 5h 兜底（正常段在预算内自己收）。
  **白天关机/重启错过的接续段不补跑**（两个接续定时器 `Persistent=false`；否则补跑的段会经 flock
  挤掉主段——主段拿不到锁秒退、当天无最后一段告警；错过等第二天即可）。主段的 Persistent 保持不变。
- **三处收尾**：① 临到期不开大包——某包上次耗时超过本段剩余预算就不在本段开工（留给下一段，
  不写记录不算尝试；无历史则照常）。段内第一个待编包不套用此判断（本段还没开过工就无从比较；
  否则历史耗时超过整段预算的包每段都会被跳过、永远排不上，「留给下一段」没有落点）；
  ② 无新编不重复发布——本段无新编且段前队列就已完结时跳过发布与
  同步（段前未完结则照常发布，发布前几段的成果）；③ 删除传播先索引后数据——保留脚本 `--rsync` 拆两遍
  （先索引层含删除、后数据层），与新增的「先数据后索引」方向相反、各自安全。
- **机制**：run.py `--budget-minutes/--segment/--queue-complete`；服务脚本由模块的
  `mkSegService` 生成器产出三段（`loongarch64nix-unstable-build` + `-cont1` + `-cont2`）；
  **队列完结才发布**（`--queue-complete` 退出码 0 才走 publish+retention，不发残缺批次）。
- **台账与状态页**：每段结束写 `segments.jsonl`（段号/起止/尝试/完成/失败/剩余）；progress.md
  在分段模式下多一行「第几段、剩余几个、下一段几点」。
- **人工干预入口**：`python3 run.py --rev <rev> --only <包> --retry`（定向重跑，照旧）；
  想看还剩什么：`python3 run.py --rev <rev> --queue-complete`；段历史：`cat /srv/unstable-build/segments.jsonl`。
- **RUNBOOK 的「人工接续」一节建议改写**（该文件另有归属）：超时不再意味着
  「今晚发不出去」——先看 segments.jsonl 与状态页，后续段会自动接续；只有最后一段告警才需要人介入。
