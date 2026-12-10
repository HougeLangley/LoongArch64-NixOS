# 20. 原生 DSH 桌面（deepseek-harness-desktop）的 LoongArch64 移植与打包（#82 第二项）

> 读者：要继续把龙芯版原生 DSH 桌面做完（打成 Nix 包并发布）的人。
> 状态（2026-12-10 21:50）：**原生 DSH 桌面已做成 Nix 包（布局同官方离线包、随包龙芯内核），沙箱构建通过、包级冒烟进主界面，已签名发布到 unstable 缓存并做了端到端拉取验证；已装进台式机系统（第 38 代）；待 Human 在真机 GNOME 会话里试用，配方待提交推送。**

## 20.1 目标

Human 原话：「dsh 需要完全使用按照 dsh桌面的要求封装打包发布二进制」「真正实现和 x86_64 同一级别的 dsh」。此前龙芯上只能用 Firefox 套壳（`nixos/packages/dsh-launcher`）打开 Web 界面，原因就是没有龙芯版 Electron。现在 Electron 有龙芯社区移植版，本文记录把官方桌面（dsh-tauri v0.34.0）在龙芯上跑起来缺的全部东西。

## 20.2 结论先行：龙芯上跑原生 DSH 桌面要补七样东西

| # | 缺的东西 | 现象（实测报错） | 解法 | 状态 |
|---|---|---|---|---|
| 1 | electron-rs 不认 `loongarch64` 架构 | release 宿主启动即 `unsupported Electron target architecture: loongarch64-unknown-linux-gnu` | 补丁 `0001-electron-rs-support-loongarch64.patch` | 已入仓库，实测通过 |
| 2 | 官方构建脚本写死 Electron 44.7.0（龙芯没有） | 无法按官方流程准备运行时 | 补丁 `0002-tauri-runtime-electron-version-env.patch`：版本可用环境变量 `ELECTRON_RS_VERSION` 指定，龙芯传 43.7.7 | 已入仓库，实测通过 |
| 3 | 宿主运行时缺托盘图标库 | 启动即 panic：`Failed to load ayatana-appindicator3 or appindicator3 dynamic library` | 运行环境提供 `libayatana-appindicator3`（启动包装写进 `LD_LIBRARY_PATH`） | 冒烟环境已验证，待进 Nix 包 |
| 4 | 内核的原生插件 require-builtin 不认 Electron 43.7.7 | `node-addon-require-builtin unsupported: … unsupported Electron runtime fingerprint: Node 24.21.0, V8 15.0.245.31-electron.0` | 补丁 `0002-accept-electron-43.7.7-runtime-fingerprint.patch`（白名单加一行） | 已入仓库，自测通过，实测通过 |
| 5 | 同一插件里解码机器码的窗口不够（clang 版内核函数多存一次返回地址） | `Unsupported/no-getter (loong64 getter did not terminate with ret)` | 补丁 `0003-loong64-accept-electron-clang-getter-shape.patch`（龙芯加一档 64 字节窗口 + 真实字节用例） | 已入仓库，自测通过，实测通过 |
| 6 | `@tailwindcss/oxide` 没有 loong64 原生模块 | 内核 `fatal load failure: Cannot find module '@tailwindcss/oxide-linux-loong64-gnu'` | 从 tailwindcss v4.3.3 源码编 `libtailwind_oxide.so`，按加载器认的名字 `tailwindcss-oxide.linux-loong64-gnu.node` 放进资源目录 | Nix 包 `tailwindcss-oxide-loongarch64`（源码 + 锁文件，离线可重建） |
| 7 | 宿主默认按 asar 内核工作，而龙芯只有目录型内核 | 随包放好目录型内核后，启动时它被「退役」、依赖根改指空目录，随后联网下载失败，停在启动失败页（strace 实测：`retire_directory_core` 把映射写到了 AppData 的空目录） | 补丁 `0003-tauri-default-directory-core-on-loongarch64.patch`：龙芯上默认目录型（其他架构不变） | 已入仓库 |

补完后实测：宿主 → Electron 起窗口 → 首启引导页 → 内核进程启动（`dsh web: http://127.0.0.1:3080/…`）→ 插件加载 → 主界面。截图：

- `docs/images/82-dsh-desktop-first-launch-loongarch64.png`：补齐前，卡在「无法获取 Harness 发行版」（内核没有龙芯发行版）
- `docs/images/82-dsh-desktop-onboarding-loongarch64.png`：指到本地内核后，官方「安装推荐插件」首启页
- `docs/images/82-dsh-desktop-main-ui-loongarch64.png`：补完第 4–6 项后，主界面

## 20.3 组成部分与来源

| 部件 | 来源 | 说明 |
|---|---|---|
| Rust 宿主 `deepseek-harness-desktop` | 源码 `github.com/dsh-tauri/deepseek-harness-desktop` v0.34.0（提交 27f92361，含 4 个子模块） | 龙芯上 `cargo build --release` 通过（22 分 59 秒），产物 26.8MB |
| Electron 运行时 | `darkyzhou/electron-loong64` v43.7.7（sha256 `cdd64fb1…f8875`，与发布页 SHASUMS256.txt 一致） | 官方 Electron 没有 loongarch64 包；龙芯社区最新只到 43.7.7 |
| 壳层脚本 `shell.mjs` | 从同一提交用 `pnpm build:shell` 构建（sha256 `29167942…1d74`），压缩后放 `nixos/packages/deepseek-harness-desktop/prebuilt/shell.mjs.xz` | 宿主编译期 `include_str!` 内嵌；完整前端 vite 构建在龙芯还卡着，所以单独预构建 |
| 应用资源（manifest.jsonc + node_modules） | 官方同版本发行包 `Deepseek.Harness.Desktop_0.34.0_arm64.deb`（sha256 `dec3001a…31a4`）里的 `usr/lib/DSH Tauri/resources/` | 25MB，全是架构无关的 JS，直接复用 |
| dsh 内核 `@deepseek-ai/dsh` | npm 包（Human 机器上已有 0.2.3-alpha.2，`~/.local/lib/node_modules/@deepseek-ai/dsh`） | 官方「内核发行版」只有 x64 / arm64；桌面壳在龙芯上必须用本地内核 |
| 内核的原生插件（require-builtin、flock） | 两个仓库补丁 + 源码构建：`nixos/patches/dsh-node-addon-loongarch/` | 见 20.5 |
| `@tailwindcss/oxide` 原生模块 | 源码 `tailwindlabs/tailwindcss` v4.3.3 的 `crates/node` | 见 20.5 |

## 20.4 桌面壳怎么找东西（决定打包布局）

- **安装布局与官方 deb 一致**：`$out/bin/deepseek-harness-desktop`、`$out/lib/DSH Tauri/{resources,runtime/linux-<arch>,icons}`、`$out/share/applications/*.desktop`。宿主按「可执行文件上一级的 `lib/DSH Tauri/`」找资源与运行时（上游 `config/manifest.rs`、`tauri-runtime-electron/src/runtime.rs`），所以 Nix 包里不需要 patch 任何路径。
- **Electron 运行时目录**由上游构建脚本在编译期生成（品牌化：主程序改名 `DSH Tauri`，附桥接脚本 `main.cjs` 等，标记文件 `electron-rs.json`）。electron-rs 先查缓存 `<XDG_CACHE_HOME>/electron/linux-loong64/<版本>/`，命中就不联网。
- **运行时唯一**：内核与 pnpm 都用 Electron 的 Node 模式跑（`ELECTRON_RUN_AS_NODE=1`），不能用系统 node 替代——所以内核里的原生插件必须认这颗 Electron（20.2 第 4、5 项）。
- **三项运行期依赖**（`resources/manifest.jsonc`）：`dsh`（内核）、`pnpm`（≥11.7.0）、`git`（>2.53；官方托管下载只有 x64/arm64，龙芯用系统 git）。
- **内核走「本地核心」**（上游原生支持，不用改它的下载器），要同时满足三点（都是实测出来的）：
  1. PATH 或 `~/.local/bin`（或环境变量 `DSH_CLI_PATH`）里有用户自己装的 `dsh`，版本在 0.2 系列且 ≥ 0.2.2-rc.1；
  2. 应用设置里核心格式为「目录型」（`.store.dat` 的 `core_asar: false`）。默认是 asar，而托管目录为空时默认值会被判成「格式不符＝未安装」，又去联网下载然后失败。**注意** `installed / port / auto_start / language` 这几项没有默认值，少写一项整份设置就被丢弃回落默认；
  3. PATH 里有 pnpm（有就不装捆绑版）。
  满足后日志出现 `Runtime files already present although store says not installed, healing installed flag`，不再联网。
- **Nix 包走的是另一条路：随包内核**，学官方离线包（`Deepseek.Harness.Desktop_Bundle_*.deb`）：清单里 `dsh` 的托管根写 `$Resources/dsh`、pnpm 写 `$Resources/pnpm`（并随包带 pnpm），内核目录直接放进 `resources/dsh/node_modules/@deepseek-ai/dsh/`。这样不需要 PATH、不需要预置设置。实测两个坑：
  1. `resources/dsh` 必须是真实目录（宿主会 `readlink` 它再判断是否「随包」；做成指向别处的软链不被认）。
  2. 宿主默认「asar 内核」，目录型内核在启动时会被 `retire_directory_core` 退役并改指空目录（见 20.2 第 7 项），所以配了宿主补丁 0003；验证时用 `.store.dat` 的 `core_asar: false` 模拟。满足后日志：`dsh = …/resources/dsh`、`pnpm = …/resources/pnpm`、`Runtime files already present…`，界面到主界面。

## 20.5 补丁与自测

目录 `nixos/patches/`：

- `dsh-electron-loongarch/0001-electron-rs-support-loongarch64.patch`、`0002-tauri-runtime-electron-version-env.patch`：相对上游仓库根目录；打在 `crates/electron-rs`、`crates/tauri-runtime-electron` 两个子模块上。
- `dsh-electron-loongarch/0003-tauri-default-directory-core-on-loongarch64.patch`：宿主在龙芯上默认目录型内核（`config/setting.rs` 的 `default_core_asar`），其余架构不变。
- `dsh-node-addon-loongarch/0001-native-add-LoongArch64-loong64-runtime-probing.patch`：早先已有的龙芯运行时探测补丁（上游 PR 内容）。
- `dsh-node-addon-loongarch/0002-accept-electron-43.7.7-runtime-fingerprint.patch`：`packages/native/src/runtime_context/runtime_profile.cc` 的 Electron 白名单加 `{"43.7.7", 24, 21, 0, "15.0.245.31-electron.0"}`。
- `dsh-node-addon-loongarch/0003-loong64-accept-electron-clang-getter-shape.patch`：`runtime_probe/` 的龙芯解码器窗口 32 → 64 字节（新增常量 `kLoong64GetterCodeWindowBytes`，三段式 16/32/64 逐级尝试），并把 Electron 里取到的真实字节加进 `test/getter_fixtures.inc` 与自测。
- 插件源码：`github.com/deepseek-ai/dsh-node-addon-require-builtin` @ `a58d3599a2e551d7d706d1ff796c9fd4bbaff63c`。构建：打 0001–0003 后 `NARB_PRODUCT=require-builtin NARB_BACKEND=napi npx -y pnpm@9.15.9 build:native`（需要 node 头文件、python3；龙芯上 46 秒），产物 `packages/require-builtin/entry/build/napi/napi-v9-linux-loong64-gnu/require_builtin.node`，替换内核里的 `node_modules/node-addon-require-builtin-linux-loong64-gnu/prebuilt/linux-loong64-gnu-napi-v9.node`。
- 自测：`npx -y pnpm@9.15.9 test:decoder`（全部通过，新用例 `fixture loong64/electron-43.7.7-loong64 … stage=3 offset=0x1b8`）、`test:profile`（全部通过）。
- oxide：`cargo build --release -p tailwind-oxide`（tailwindcss 4.3.3 源码根目录），产物 `target/release/libtailwind_oxide.so`（3.36MB），改名为 `tailwindcss-oxide.linux-loong64-gnu.node` 放进 `resources/node_modules/@tailwindcss/oxide/`。

## 20.6 手工验证是怎么做的（可照做）

脚本都在仓库 `nixos/scripts/dsh-desktop/`（见其 README）。机器：台式机 192.168.50.14。目录：源码 `/root/dsh-src/src`，Cargo 产物 `/root/dsh-target`，运行时 `/root/dsh-target/electron/linux-loong64/`，安装布局 `/root/dsh-target/lib/DSH Tauri/{resources,runtime/linux-loong64}`，我自己的内核副本 `/root/dsh-core`（从 Human 的安装复制，替换了打补丁的插件；Human 原件未动）。

1. 宿主：`dsh82-cargo.sh`（`nix-shell -p cargo rustc pkg-config gtk3 webkitgtk_4_1 libsoup_3 openssl nodejs`，`ELECTRON_RS_VERSION=43.7.7`，`XDG_CACHE_HOME=/root/dsh-cache` 预置 Electron 缓存，nice 19）。
2. 冒烟：`/root/dsh82-smoke.sh`——在 buildFHSEnv（`/root/electron-test/fhs`）里起 Xvfb `:99`，用独立 HOME，`DSH_CLI_PATH=/root/dsh-core/bin/dsh`，`TAURI_RUNTIME_ELECTRON_ARGS="--no-sandbox --remote-debugging-port=9222"`（root 跑 Electron 必须 `--no-sandbox`；普通用户不需要），预置 `.store.dat`（目录型核心）并把 pnpm 放进 PATH；运行中用 Xvfb 的帧缓冲抓图，用 `/root/dsh82-cdp.mjs`（Chrome DevTools Protocol）读页面文字、点「跳过」。
3. 判定：日志出现 `dsh web: http://127.0.0.1:3080/…`，页面在 `http://127.0.0.1:3080`、正文含「新会话 / 插件 / 自动化任务」。

踩过的坑：旧构建遗留的 `release/runtime/` 目录把未品牌化的 Electron 平铺在可执行文件同级，抢在正规运行时之前被找到（报 `staged Electron main.cjs not found`），删掉即可；应用清单把 `target/electron` 当资源，Cargo 产物目录不在默认位置时要补一个符号链接。

## 20.7 Nix 打包

已经写好的三个 Nix 包（flake 输出，均在 `nixos/packages/`）：

| 输出 | 内容 | 构建方式 |
|---|---|---|
| `tailwindcss-oxide-loongarch64` | @tailwindcss/oxide 4.3.3 的龙芯 N-API 模块 | 源码 + 仓库自带的 Cargo.lock，`buildRustPackage`，离线可重建 |
| `dsh-core-loongarch64` | dsh 内核 = npm 包 `@deepseek-ai/dsh@0.2.3-alpha.2`（固定输出的 npm 安装，走 npmmirror）+ 两个龙芯原生平台包（`prebuilt/`，来源与构建方法见其 README） | `npm.nix` 是固定输出派生项；`default.nix` 是纯组装并核对预编译件哈希 |
| `deepseek-harness-desktop` | Rust 宿主（源码 + 3 个龙芯补丁）+ Electron 43.7.7 运行时 + 官方离线包的清单/内置插件/捆绑 pnpm + 上面的内核与 oxide 模块；布局同官方离线包 | `buildRustPackage`，启动包装里补 `libGL` 等运行库与托盘图标库 |

踩过的打包写法问题（都已修）：`env` 里的 `$` 不展开；flakes 里新文件要先 `git add -N`；`fetchgit` 不收 `shallow`；补丁路径相对 flake 根；`cargoLock.outputHashes` 的键是「包名-版本」；许可证要放开 unfree；路径字面量里不能有 `@`；GitHub 源码包用 `fetchzip`（哈希是解压后的 NAR 哈希）；固定输出里 node 要显式给 CA 证书包；属性名带连字符不能 `inherit`，包集要用 `rec`；GitHub 源码包的哈希以 fetchzip 实际产出为准；`cargoBuildHook` 的产物目录在源码根的 `target/` 下（不是构建顶目录）；固定输出里 node-gyp 编出来的 `.node` 带 RPATH（引用商店路径）→ 原生模块放到普通派生项里编；拷贝商店里的目录后要 `chmod -R u+w` 才能补文件；路径字面量引用的目录进商店后会改名，拷贝时目标名要写全；预编译包里不能有悬空软链；Nix 字符串里的注释不能带 `${…}`；官方离线包的桌面项文件名带空格（`DSH Tauri.desktop`），要按通配符取；rustc 1.99 在龙芯上偶发栈溢出崩溃，把 `RUST_MIN_STACK` 调到 64MB。

构建结果（2026-12-10）：

| 时间 | 事件 |
|---|---|
| 17:17 | `tailwindcss-oxide-loongarch64` 沙箱构建通过（编译 2 分 38 秒） |
| 18:13 | `dsh-core-loongarch64` 构建通过（npm 纯 JS 本体固定输出；node-pty 在沙箱里用 node-gyp 从源码编译；两个平台包哈希校验通过） |
| 20:01 | `deepseek-harness-desktop` 首次构建通过（宿主编译 28 分 51 秒，`auto-patchelf: 0 dependencies could not be satisfied`），包级冒烟直接进主界面 |
| 20:09–21:03 | 把 Electron 运行时改回官方布局 `runtime/linux-loong64/` 后重编（中间被台式机为 #83 切换内核的重启打断一次、rustc 偶发栈溢出打断一次）；21:03:24 最终包 `/nix/store/75skll6wirgjqqi2izjhiy0j8rcf92fr-deepseek-harness-desktop-0.34.0`（1.1GB），包级冒烟通过，截图 `docs/images/82-dsh-desktop-nix-package-main-ui-loongarch64.png` |

包级冒烟的做法（`nixos/scripts/dsh-desktop/smoke-test-nix-package.sh`）：不走走 FHS 环境、不用任何手工产物、不预置设置，
直接运行包里的 `bin/deepseek-harness-desktop`（无头 Xvfb + 远程调试端口读页面）。通过标准：日志里
`dsh = …/lib/DSH Tauri/resources/dsh`、`pnpm = …/resources/pnpm`、`Runtime files already present…`、`Harness process spawned`、
`dsh web: http://127.0.0.1:3080/…`，页面在 `http://127.0.0.1:3080/?…dshDesktop=1` 且出现「新会话 / 插件 / 自动化任务」。
耗时拆解（以最终包 21:04 那次为准，日志时间戳）：启动后约 5 秒窗口出现（`created window main`），约 9 秒内置插件装完（`Preinstall plugins installed successfully`，仅首次运行有这一步），随后**停在引导页等人点「跳过」**；点击后 1 秒内拉起内核（`Starting Harness process`），再约 13 秒 `dsh web` 就绪、主界面出现。也就是从双击到可用大约 20–30 秒；之前记的「约 80 秒」是把等点击的时间算进去了，已在 #82 Thread 更正。

还没做完的（按顺序）：

1. ~~布局与官方一致的这一版出包后重跑包级冒烟，截图存档。~~ ✅ 21:03 出包，21:04–21:07 冒烟通过。
2. 发布到 unstable 缓存：21:09 台式机 `nix copy` 到笔记本（只传包本身 1.1GB，依赖笔记本都已有）→ 21:10 笔记本签名写入独立缓存（narinfo 776 → 796，3.0G → 3.4G）→ rsync 到服务器 `/cache-unstable/`（管线限速 450KB/s）。脚本：`nixos/scripts/dsh-desktop/publish-to-unstable-cache.sh`（21:41:43 同步完成，服务器与本地的缓存字节数、文件数一致；注意 rsync 有限速、耗时近 20 分钟，必须脱离登录会话运行——用 `systemd-run` 临时单元，并给 `PATH`、`HOME`）。
3. 从缓存拉取的端到端验证 ✅（21:45–21:48，`nixos/scripts/dsh-desktop/verify-pull-from-unstable-cache.sh`）：以 unstable 公钥为信任锚，把包的整个闭包（264 个路径、2.86GB）从 `…/cache-unstable` 拉进一次性商店，`PULL_EXIT=0`、`nix store verify` `VERIFY_RC=0`。外部用户的使用前提：配方已推送 + 客户端把 `loongarch64nix-unstable-cache-1:wzKt23uxvFjCmuJZ+6FiH35iMsEd5BCZOGUYybheX2U=` 加入 `trusted-public-keys`。
4. 已装进台式机系统：接入位是 `nixos/flake.nix` 里 `mkSystem` 的 `dsh-desktop = self.packages.${system}.deepseek-harness-desktop;`（heavy-apps 模块把它放进 `environment.systemPackages`），应用菜单里出现 `deepseek-harness-desktop`。**插曲**：21:50 有人把部署树的这一行还原成 `null` 并切换了系统（第 39 代），图标随之消失；22:53 我把它接回去并切换（第 40 代），22:56 又补了一个 7.3.7 内核的回滚启动项（第 41 代）后重新切回（第 42 代，当前）。教训：这一行必须随仓库提交，否则谁用旧版 flake 切一次系统，桌面上就没有它了。真机验证：在 Human 的 GNOME 会话里启动（显卡、托盘、文件选择器、创建工作区）。无头冒烟里见过「无法创建默认工作区」，要看真机上是否复现。
5. 把 `prebuilt/` 的两个平台包改成 Nix 派生项（源码 + 补丁 + 工具链）。
6. 每次拉起内核后会记一条 `DSH_UPDATE_CHECK_FAILED … Unsupported platform`（联网查不到龙芯版 dsh 发行版，随即 `update check skipped`），无害；要清爽可给龙芯加「不做更新检查」的宿主补丁。
7. 三个龙芯补丁（electron-rs 认识 loongarch64、Electron 版本用环境变量、龙芯默认目录型内核）与 node-addon 的两个补丁反馈上游。

## 20.8 已知问题与限制

- Electron 只能到 43.7.7（官方桌面按 44.7.0 设计）；上游内核插件的 Electron 白名单需要打补丁跟进，以后龙芯社区出新版 Electron 还要再加一行并重跑两个自测。
- 「检查内核更新」在龙芯上永远提示不支持（没有官方龙芯内核发行版），内核升级只能靠 npm。
- 冒烟里看到 `dsh-taiwind: Stylesheet request failed (400)`（插件样式表接口一次请求失败）和几条 `cannot get property "uiSession.sessionStatus" without inject` 前端报错，界面可用，原因待查。
- 无头环境没有真实 GPU（软件渲染）；真机 GNOME 会话下的显卡、托盘、文件选择器等还没验证，要等 Nix 包装好后在 Human 桌面上试。
- 许可证：上游是 MIT 加一条附加条款（禁止商业性二次开发），不是 OSI 开源许可证，Nix 里按「非自由但可再分发」登记。
