# 20. 原生 DSH 桌面（deepseek-harness-desktop）的 LoongArch64 移植与打包

> 读者：要继续把龙芯版原生 DSH 桌面做完（打成 Nix 包并发布）的人。
> 状态（2026-12-11）：**原生 DSH 桌面已做成 Nix 包（布局同官方离线包、随包龙芯内核），配方带锁文件可复现、dsh 内核的两个龙芯原生平台包都从源码构建（仓库不再带入库二进制）；已装进台式机系统并发布到 unstable 缓存。2026-12-11 起桌面应用在龙芯上只用随包内核，不依赖本机 PATH 或用户目录里的 dsh（见 20.9）。图片花屏已本地修复（2026-12-11）：根因是 Electron 43.7.7 的 Wayland DMA-BUF 导入路径求值期检查失败致 GPU 进程崩溃，修法是包装层默认让应用走 X11（XWayland）后端、GPU 加速保留，验证为默认启动零崩溃、真实画面清晰（说明见 20.8，维护操作见 `nixos/scripts/dsh-desktop/README.md`）。**

## 20.1 目标

Human 原话：「dsh 需要完全使用按照 dsh桌面的要求封装打包发布二进制」「真正实现和 x86_64 同一级别的 dsh」。此前龙芯上只能用 Firefox 套壳（`nixos/packages/dsh-launcher`）打开 Web 界面，原因就是没有龙芯版 Electron。现在 Electron 有龙芯社区移植版，本文记录把官方桌面（dsh-tauri v0.34.0）在龙芯上跑起来缺的全部东西。

## 20.2 结论先行：龙芯上跑原生 DSH 桌面要补七样东西

| # | 缺的东西 | 现象（实测报错） | 解法 | 状态 |
|---|---|---|---|---|
| 1 | electron-rs 不认 `loongarch64` 架构 | release 宿主启动即 `unsupported Electron target architecture: loongarch64-unknown-linux-gnu` | 补丁 `0001-electron-rs-support-loongarch64.patch` | 已入仓库，实测通过 |
| 2 | 官方构建脚本写死 Electron 44.7.0（龙芯没有） | 无法按官方流程准备运行时 | 补丁 `0002-tauri-runtime-electron-version-env.patch`：版本可用环境变量 `ELECTRON_RS_VERSION` 指定，龙芯传 43.7.7 | 已入仓库，实测通过 |
| 3 | 宿主运行时缺托盘图标库 | 启动即 panic：`Failed to load ayatana-appindicator3 or appindicator3 dynamic library` | 运行环境提供 `libayatana-appindicator3`（Nix 包的启动包装写进 `LD_LIBRARY_PATH`） | 已在 Nix 包里，真机会话启动验证通过 |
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
| dsh 内核 `@deepseek-ai/dsh` | npm 包（本仓钉 0.2.2-rc.5；Human 机器上的本地 dsh 是 0.2.3-alpha.2，`~/.local/lib/node_modules/@deepseek-ai/dsh`，桌面自 2026-12-11 起只用随包内核，见 20.9） | 官方「内核发行版」只有 x64 / arm64；桌面壳在龙芯上必须用本地内核 |
| 内核的原生插件（require-builtin、flock） | 两个仓库补丁 + 源码构建：`nixos/patches/dsh-node-addon-loongarch/` | 见 20.5 |
| `@tailwindcss/oxide` 原生模块 | 源码 `tailwindlabs/tailwindcss` v4.3.3 的 `crates/node` | 见 20.5 |

## 20.4 桌面壳怎么找东西（决定打包布局）

- **安装布局与官方 deb 一致**：`$out/bin/deepseek-harness-desktop`、`$out/lib/DSH Tauri/{resources,runtime/linux-<arch>,icons}`、`$out/share/applications/*.desktop`。宿主按「可执行文件上一级的 `lib/DSH Tauri/`」找资源与运行时（上游 `config/manifest.rs`、`tauri-runtime-electron/src/runtime.rs`），所以 Nix 包里不需要 patch 任何路径。
- **Electron 运行时目录**由上游构建脚本在编译期生成（品牌化：主程序改名 `DSH Tauri`，附桥接脚本 `main.cjs` 等，标记文件 `electron-rs.json`）。electron-rs 先查缓存 `<XDG_CACHE_HOME>/electron/linux-loong64/<版本>/`，命中就不联网。
- **运行时唯一**：内核与 pnpm 都用 Electron 的 Node 模式跑（`ELECTRON_RUN_AS_NODE=1`），不能用系统 node 替代——所以内核里的原生插件必须认这颗 Electron（20.2 第 4、5 项）。
- **三项运行期依赖**（`resources/manifest.jsonc`）：`dsh`（内核）、`pnpm`（≥11.7.0）、`git`（>2.53；官方托管下载只有 x64/arm64，龙芯用系统 git）。
- **内核走「本地核心」**（上游原生支持，不用改它的下载器）。2026-12-11 起，龙芯上的这条本地
  探测路径已被补丁 0004 关闭、桌面一律用随包内核（见 20.9）；下面三点是关闭之前实测出的上游
  行为，留作理解上游机制（其它架构仍如此）。满足三点时（都是实测出来的）：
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
- `dsh-electron-loongarch/0004-loong64-desktop-uses-bundled-core-only.patch`：宿主在龙芯上不再探测本地内核（`local_core()` 直接返回「没有本地内核」），桌面一律用随包内核；见 20.9。
- `dsh-node-addon-loongarch/0001-native-add-LoongArch64-loong64-runtime-probing.patch`：早先已有的龙芯运行时探测补丁（上游 PR 内容）。
- `dsh-node-addon-loongarch/0002-accept-electron-43.7.7-runtime-fingerprint.patch`：`packages/native/src/runtime_context/runtime_profile.cc` 的 Electron 白名单加 `{"43.7.7", 24, 21, 0, "15.0.245.31-electron.0"}`。
- `dsh-node-addon-loongarch/0003-loong64-accept-electron-clang-getter-shape.patch`：`runtime_probe/` 的龙芯解码器窗口 32 → 64 字节（新增常量 `kLoong64GetterCodeWindowBytes`，三段式 16/32/64 逐级尝试），并把 Electron 里取到的真实字节加进 `test/getter_fixtures.inc` 与自测。
- 插件源码：`github.com/deepseek-ai/dsh-node-addon-require-builtin` @ `a58d3599a2e551d7d706d1ff796c9fd4bbaff63c`。构建：三个龙芯补丁（本目录 0001–0003）+ 上游源码，Nix 输出 `node-addon-require-builtin-loongarch64`（`nixos/packages/node-addon-require-builtin-loongarch64/`）在沙箱里用 node-gyp 编；`install.sh` 是同一流程的手工脚本版，给不走 Nix 的机器用。2026-12-10 手工构建通过，2026-12-11 改为 Nix 构建并验证（Electron 节点模式与系统 Node 下 `dsh --version`、`plugin --help` 正常）。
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
| `dsh-core-loongarch64` | dsh 内核 = npm 包 `@deepseek-ai/dsh@0.2.2-rc.5`（按锁文件 `npm ci` 的固定输出，整棵 node_modules）+ 两个龙芯原生平台包（都从源码构建：`node-addon-require-builtin-loongarch64`、`node-addon-system-loongarch64`）+ node-pty 沙箱内编译 | `npm.nix` 固定输出；`default.nix` 纯组装；仓库里不再有入库二进制 |
| `deepseek-harness-desktop` | Rust 宿主（源码 + 3 个龙芯补丁）+ Electron 43.7.7 运行时 + 官方离线包的清单/内置插件/捆绑 pnpm + 上面的内核与 oxide 模块；布局同官方离线包 | `buildRustPackage`，启动包装里补 `libGL` 等运行库与托盘图标库 |

踩过的打包写法问题（都已修）：`env` 里的 `$` 不展开；flakes 里新文件要先 `git add -N`；`fetchgit` 不收 `shallow`；补丁路径相对 flake 根；`cargoLock.outputHashes` 的键是「包名-版本」；许可证要放开 unfree；路径字面量里不能有 `@`；GitHub 源码包用 `fetchzip`（哈希是解压后的 NAR 哈希）；固定输出里 node 要显式给 CA 证书包；属性名带连字符不能 `inherit`，包集要用 `rec`；GitHub 源码包的哈希以 fetchzip 实际产出为准；`cargoBuildHook` 的产物目录在源码根的 `target/` 下（不是构建顶目录）；固定输出里 node-gyp 编出来的 `.node` 带 RPATH（引用商店路径）→ 原生模块放到普通派生项里编；拷贝商店里的目录后要 `chmod -R u+w` 才能补文件；路径字面量引用的目录进商店后会改名，拷贝时目标名要写全；预编译包里不能有悬空软链；Nix 字符串里的注释不能带 `${…}`；官方离线包的桌面项文件名带空格（`DSH Tauri.desktop`），要按通配符取；rustc 1.99 在龙芯上偶发栈溢出崩溃，把 `RUST_MIN_STACK` 调到 64MB。

构建结果（2026-12-10）：

| 时间 | 事件 |
|---|---|
| 17:17 | `tailwindcss-oxide-loongarch64` 沙箱构建通过（编译 2 分 38 秒） |
| 18:13 | `dsh-core-loongarch64` 构建通过（npm 纯 JS 本体固定输出；node-pty 在沙箱里用 node-gyp 从源码编译；两个平台包哈希校验通过） |
| 20:01 | `deepseek-harness-desktop` 首次构建通过（宿主编译 28 分 51 秒，`auto-patchelf: 0 dependencies could not be satisfied`），包级冒烟直接进主界面 |
| 20:09–21:03 | 把 Electron 运行时改回官方布局 `runtime/linux-loong64/` 后重编（中间被台式机切换内核的重启打断一次、rustc 偶发栈溢出打断一次）；21:03:24 最终包 `/nix/store/75skll6wirgjqqi2izjhiy0j8rcf92fr-deepseek-harness-desktop-0.34.0`（1.1GB），包级冒烟通过，截图 `docs/images/82-dsh-desktop-nix-package-main-ui-loongarch64.png` |

包级冒烟的做法（`nixos/scripts/dsh-desktop/smoke-test-nix-package.sh`）：不走走 FHS 环境、不用任何手工产物、不预置设置，
直接运行包里的 `bin/deepseek-harness-desktop`（无头 Xvfb + 远程调试端口读页面）。通过标准：日志里
`dsh = …/lib/DSH Tauri/resources/dsh`、`pnpm = …/resources/pnpm`、`Runtime files already present…`、`Harness process spawned`、
`dsh web: http://127.0.0.1:3080/…`，页面在 `http://127.0.0.1:3080/?…dshDesktop=1` 且出现「新会话 / 插件 / 自动化任务」。
耗时拆解（以最终包 21:04 那次为准，日志时间戳）：启动后约 5 秒窗口出现（`created window main`），约 9 秒内置插件装完（`Preinstall plugins installed successfully`，仅首次运行有这一步），随后**停在引导页等人点「跳过」**；点击后 1 秒内拉起内核（`Starting Harness process`），再约 13 秒 `dsh web` 就绪、主界面出现。也就是从双击到可用大约 20–30 秒；之前记的「约 80 秒」是把等点击的时间算进去了，已在当时的会话线程更正。

发布与安装（都已完成）：

- 发布到 unstable 缓存：21:09 台式机 `nix copy` 到笔记本（依赖笔记本都已有，只传包本身 1.1GB）→ 21:10 笔记本用 unstable 密钥签名写入独立缓存（narinfo 776 → 796，3.0G → 3.4G）→ rsync 到服务器 `/cache-unstable/`，21:41:43 完成（服务器与本地字节数、文件数一致）。脚本 `nixos/scripts/dsh-desktop/publish-to-unstable-cache.sh`。rsync 受管线限速（450KB/s）要跑近 20 分钟，必须脱离登录会话运行（`systemd-run` 临时单元，并给 `PATH`、`HOME`），否则会话一断就被杀。
- 从缓存拉取的端到端验证（`nixos/scripts/dsh-desktop/verify-pull-from-unstable-cache.sh`）：以 unstable 公钥 `loongarch64nix-unstable-cache-1:wzKt23uxvFjCmuJZ+6FiH35iMsEd5BCZOGUYybheX2U=` 为信任锚，把包的整个闭包（264 个路径、2.86GB）拉进一次性商店，`PULL_EXIT=0`、`nix store verify` `VERIFY_RC=0`。外部用户的使用前提：配方已推送 + 客户端信任该公钥。
- 已装进台式机系统：接入位是 `nixos/flake.nix` 里 `mkSystem` 的 `dsh-desktop = self.packages.${system}.deepseek-harness-desktop;`（heavy-apps 模块把它放进 `environment.systemPackages`），应用菜单里出现 `deepseek-harness-desktop`。**插曲**：21:50 有人把部署树的这一行还原成 `null` 并切换了系统（第 39 代），图标随之消失；22:53 接回去并切换（第 40 代），22:56 补了 7.3.7 内核的回滚启动项（第 41 代）后重新切回（第 42 代）。教训：这一行必须随仓库提交，否则谁用旧版 flake 切一次系统，桌面上就没有它了。

真机实测（2026-12-10 22:59–23:14，以桌面账户、在座位上的 Wayland 会话里启动，通过远程调试端口读页面）：

- 应用正常进入主界面（`dsh web: http://127.0.0.1:3080/…`，页面标题「DeepSeek Harness」）。它用的是**本机已有的本地 dsh**（`~/.local/lib/node_modules/@deepseek-ai/dsh`，0.2.3-alpha.2）和已有数据——宿主的规则是「本机找得到 dsh 就优先用本地内核」，随包内核排在后面。
- **有本地 dsh 时首次启动会失败**：`node-addon-require-builtin unsupported: unsupported Electron runtime fingerprint: Node 24.21.0 … (supported Electron versions: 43.0.0, 44.0.0, 44.7.0, 45…)`。本地 dsh 的龙芯版 require-builtin 插件是 12-01 的旧构建，白名单里没有 Electron 43.7.7；它在系统 Node 下正常（终端 `dsh`、旧的浏览器版启动器都不受影响），在 Electron 的节点模式下拒绝加载。
  - 本次处理：把本地 dsh 里的 `node_modules/node-addon-require-builtin-linux-loong64-gnu/prebuilt/linux-loong64-gnu-napi-v9.node` 换成带三个龙芯补丁的同版本构建（Nix 包里用的那个），原文件备份为 `*.bak-20261201`。验证：系统 Node 下 `dsh --version`、Electron 节点模式下同一份 dsh 都返回 `0.2.3-alpha.2`，桌面正常启动。
  - 长期方案二选一（当时待定，已按 B 落地：2026-12-11 起桌面只用随包内核，见 20.9）：A. 单独发布带补丁的 require-builtin 平台包供替换；B. 给宿主打补丁，本地内核启动失败时自动改用随包内核（更彻底，需重编宿主）。
- **显卡加速不可用（2026-12-10 打包时的状态；2026-12-11 已修复，见 20.8）**：Electron 的 GPU 进程启动即崩（`exit_code=132`，SIGILL），3 次后退回软件渲染，页面里 WebGL 不可用。**7.3.7 旧内核上同样崩 3 次**（见 docs/19 §19.7 的 A/B），与内核无关，是 Electron 43.7.7（龙芯社区版）+ RX580 + Mesa 26.3.1 的既有问题。`--disable-gpu-sandbox`、`--disable-features=Vulkan`、`--use-angle=gl` 无效；`--in-process-gpu` 会让主进程自己崩。应用靠软件渲染可用，但界面动画和滚动会吃 CPU。
- 「无法创建默认工作区」在真机上不出现：应用用 `xdg-user-dir DOCUMENTS` 找「文档」目录，真机上返回 `~/文档`（存在、可写）；无头环境里那条提示是临时主目录没有 XDG 配置造成的。

2026-12-11 凌晨的修正与最终状态：

- **配方改成带锁文件**：原来的 npm 固定输出没有锁文件、依赖是版本范围，当天下午能编的配方晚上就哈希对不上（有依赖发了新版）。现在 `nixos/packages/dsh-core-loong64/` 里带 `package.json` + `package-lock.json`（从已发布的树反推），`npm.nix` 用 `npm ci`（装出 684 个包）。
- **随之暴露的布局问题（已修）**：`npm ci` 会把一部分依赖提升到 `node_modules` 顶层（`@deepseek-ai/cordis`、`node-addon-native-custom-loader`、`undici`、`zod` 等），原来的全局安装把所有依赖都放在 `dsh/node_modules` 下。内核包第一版只拷了 `@deepseek-ai/dsh` 一个目录，提升到顶层的依赖全丢，启动报 `Cannot find package '@deepseek-ai/cordis'`。现在整棵 `node_modules` 一起带走；两个龙芯原生平台包按「谁按名字 require 它」各放各的位置（require-builtin 平台包放顶层，system 平台包留在 `dsh/node_modules` 下）；node-pty 的重编译在带 package.json 与锁文件的临时工程目录里跑。内核包单独在 Electron 节点模式下用 `--version` / `plugin --help` 验证过（会走到之前报错的那条加载路径）。
- **最终包**：`/nix/store/qzzdl9a1ikpm415w7xravxj95dwxkhci-deepseek-harness-desktop-0.34.0`（03:50:46 构建成功，宿主编译 17 分 22 秒；dsh 内核里两个龙芯原生平台包都是沙箱从源码构建）。包级冒烟通过：`Preinstall plugins installed successfully` → `Harness process spawned` → `dsh web: http://127.0.0.1:3080/…` → 主界面。
  - 在它之前的两版：`75skll6w…`（12-10 21:03，全局安装的内核树 + 入库预编译件）和 `bhnc7kv9…`（12-11 02:07，带锁文件的内核树 + 入库预编译件）也都冒烟通过并发布过；这一版只是把入库二进制换成源码构建，功能路径相同。
- **已装进台式机**：03:54:54 `nixos-rebuild switch`（第 45 代）；与第 44 代相比只有桌面包本身变了（−141.7 KiB）。应用菜单里是 `deepseek-harness-desktop.desktop` → 新包；`running`，失败服务 0。
- **已发布到 unstable 缓存**：03:56 台式机 `nix copy` 到笔记本（只传包本身 1.1GB）→ 笔记本签名写入独立缓存 → rsync 到服务器，04:10:00 完成（narinfo 801 条，服务器与本地字节数 4,333,136,364、NAR 数 790 一致）。
- **端到端拉取验证**：以 unstable 公钥 `loongarch64nix-unstable-cache-1:wzKt23uxvFjCmuJZ+6FiH35iMsEd5BCZOGUYybheX2U=` 为信任锚，把包的整个闭包（264 个路径）从 `…/cache-unstable` 拉进一次性商店：笔记本 04:15:22 `LOOKUP_RC=0` / `PULL_EXIT=0` / `VERIFY_RC=0`（`nixos/scripts/dsh-desktop/verify-pull-on-laptop.sh`）；台式机 04:31 同样 `LOOKUP_RC=0` / `PULL_EXIT=0` / `VERIFY_RC=0`（要先清掉 nix 的 narinfo 磁盘缓存，见下一条）。外部用户的使用前提：配方已推送 + 客户端信任该公钥。
  - **查清的一个坑（两次复现后定位）**：在**构建机自己**上，发布刚完成的一小时内用 nix 查新路径会立刻报「not valid」，而 curl 取 narinfo 是 200、别的机器同时正常。原因：Nix 2.35 把二进制缓存的查询结果缓存在磁盘上（`~/.cache/nix/binary-cache-v8.sqlite`，设置项 `narinfo-cache-negative-ttl = 3600`）——构建过程中 nix 已经向各个替代源查过这个还不存在的输出路径，404 被缓存一小时，之后就直接用缓存回答、不再联网（strace 里看不到任何网络请求）。验证前先删掉这个缓存文件（没有 nix 进程在跑时删是安全的），或换一台没参与构建的机器。04:23 删掉后台式机上的这个文件，查询立刻正常，端到端验证随即通过（04:31 `LOOKUP_RC=0` / `PULL_EXIT=0` / `VERIFY_RC=0`，带签名校验）。
- **踩过的写法问题（这一轮新增）**：注释不能插在 `wrapProgram … \` 的续行命令中间（会把命令拆断：`--suffix: command not found`）；从商店拷来的预编译件是只读的，跨设备 `mv` 前要再 `chmod -R u+w`；清理自己的测试进程只能按「root 用户 + 商店路径」匹配，按进程名会连用户正在用的窗口一起杀（01:48 实际发生过）。
- 一个查看时的小坑：`readlink -f /run/current-system/sw/bin/xxx` 在 `xxx` 不存在时也会打印一个解析后的路径，判断「有没有这个命令」要用 `ls` 或 `test -e`。
- **花屏与 GPU**（已修复，2026-12-11）：GPU 进程崩溃导致图片花屏的根因已定位（Electron 43.7.7 的 Wayland DMA-BUF 导入路径求值期检查失败），修法是包装层默认让应用走 X11（XWayland）后端、GPU 加速保留；修复后默认启动 GPU 进程零崩溃、画面清晰（定稿说明见 20.8；默认值位置、覆盖方法与经 SSH 手工启动的环境要求见 `nixos/scripts/dsh-desktop/README.md`）。
- 查清的一件事：DevTools 协议读到的页面自身像素是干净的，花屏出在 Electron 退回软件渲染之后的显示路径上；GNOME 不允许程序化截屏，屏幕上的效果只能人工目视确认。

- **入库的二进制平台包已全部去掉（03:30，随最终包一起发布）**：两个龙芯原生平台包都改成 Nix 沙箱从源码构建的 flake 输出，`nixos/packages/dsh-core-loong64/prebuilt/` 目录已删除。
  - `node-addon-require-builtin-loongarch64`（`nixos/packages/node-addon-require-builtin-loongarch64/`）：取上游源码（deepseek-ai/dsh-node-addon-require-builtin，提交 a58d359）+ 仓库里的三个龙芯补丁，用 npm 自带的 node-gyp 编 `require_builtin.node`；元数据从 x64 平台包照搬改架构名（上游仓库在这个提交里没有 linux-loong64-gnu 平台包目录）。只需要 node 头文件、node-addon-api 8.9.0（npm 上取，与上游 pnpm-lock 钉的版本一致）和 python3，不需要上游那套联网装整个工作区的 pnpm + tsx。验证：放进内核树，在 Electron 43.7.7 的节点模式与系统 Node 下 `dsh --version`、`dsh plugin --help` 都正常。
  - `node-addon-system-loongarch64`（`nixos/packages/node-addon-system-loongarch64/`）：源码就是 dsh 的 npm 树里随入口包发布的 `src/flock.c`、`src/main.c`（BSD-3-Clause），编译参数与手工安装脚本逐字一致；flock 插件用 node 头文件编成 Node-API v8；Landlock 启动器用 nixpkgs 的 `glibc.static` 做静态链接（上游是 musl，nixpkgs 没有 loongarch64 的 musl 现成件）。验证（`nixos/scripts/dsh-desktop/verify-system-addon.mjs`）：`require.resolve` 到平台包、父进程拿到锁、子进程争用得到 `EAGAIN`、释放后子进程拿到锁；`launcherPath()` 指到新的 `landlock-run`，`probe()` 返回 `full`（`landlock-run --probe` → `fully enforced`）。
  - `dsh-core-loongarch64` 经参数使用这两个输出；它自己不再带任何入库二进制。这一轮又踩的 Nix 写法坑：Nix 字符串里的 `${…}` 是 Nix 插值（引用派生项要放在 `let` 里，不是 shell 变量）；`''` 字符串里反斜杠只在 `$`、`'`、换行前才是转义符，写 `\\` 会原样给 shell 两个反斜杠；heredoc 不加引号时 README 里的反引号会被当命令执行；nix 的 base32 哈希转 SRI 时字节序要反过来（我手写的换算算错了，以 `nix build` 报的 `got:` 为准）。

还没做完的（按顺序）：

1. ~~显卡加速：GPU 进程 IMMEDIATE_CRASH~~：已修复（2026-12-11）——根因已符号化定位到 Electron 43.7.7 的 Wayland DMA-BUF 导入路径，修法为包装层默认走 X11 后端（见 20.8 与 `nixos/scripts/dsh-desktop/README.md`）；当时的排查材料保留在 20.8，供升级 Electron 或与上游沟通使用。
2. ~~本地 dsh 兼容问题的长期方案（上面 A / B 二选一）~~：已按 B 落地（2026-12-11，桌面只用随包内核，见 20.9）。当时对 Human 本机环境的那处替换仍留有记录：`~/.local/lib/node_modules/@deepseek-ai/dsh/node_modules/node-addon-require-builtin-linux-loong64-gnu/prebuilt/` 里原文件备份为 `linux-loong64-gnu-napi-v9.node.bak-20261201`，想恢复本机 dsh 原样就 `cp -a linux-loong64-gnu-napi-v9.node.bak-20261201 linux-loong64-gnu-napi-v9.node`（在该目录下执行）；这份替换现在只影响本机 dsh 自己（替换后的插件让本机 dsh 在 Electron 节点模式下也能运行，官方原件在终端 `dsh` 所用的系统 Node 下正常），与桌面版无关。
   - 桌面包的 Electron 版本与内核插件白名单现在在求值期强制一致（不一致就在构建机报错，到不了桌面）；验证命令：`bash nixos/scripts/dsh-desktop/check-electron-whitelist.sh`；升级顺序：先给两处龙芯补丁加上新版本，再改 electronVersion，详见 nixos/scripts/dsh-desktop/README.md。
3. 每次拉起内核后会记一条 `DSH_UPDATE_CHECK_FAILED … Unsupported platform`（联网查不到龙芯版 dsh 发行版，随即 `update check skipped`），无害；要清爽可给龙芯加「不做更新检查」的宿主补丁。
4. 三个龙芯补丁（electron-rs 认识 loongarch64、Electron 版本用环境变量、龙芯默认目录型内核）与 node-addon 的两个补丁反馈上游。

## 20.8 已知问题与限制

- Electron 只能到 43.7.7（官方桌面按 44.7.0 设计）；上游内核插件的 Electron 白名单需要打补丁跟进，以后龙芯社区出新版 Electron 还要再加一行并重跑两个自测。
- 「检查内核更新」在龙芯上永远提示不支持（没有官方龙芯内核发行版）。升级本机 dsh 内核目前只能靠 npm；2026-12-11 起桌面应用只用随包内核，npm 更新覆盖本机 dsh 的插件文件已不再影响桌面启动（见 20.9），原先「先不要升级本机 dsh」的提醒不再适用于桌面版。
- 冒烟里看到 `dsh-taiwind: Stylesheet request failed (400)`（插件样式表接口一次请求失败）和几条 `cannot get property "uiSession.sessionStatus" without inject` 前端报错，界面可用，原因待查。
- **GPU 进程在 Wayland 会话里启动即崩 → 图片区域花屏：已本地修复（2026-12-11）**。根因结论（已符号化证实）：Electron 43.7.7（对应 Chromium 150）在 Wayland 的 DMA-BUF 导入路径上把 native pixmap 导入 EGLImage 时撞上求值期检查失败（`native_pixmap_egl_binding.cc:188` 的 plane 数上限与 `safe_conversions.h:105` 的范围检查），走 IMMEDIATE_CRASH（SIGILL）、连崩 3 次后退回软件渲染，花屏出在软件渲染的显示路径上；属该导入路径在本机组合（3A6000 + RX580 radeonsi + Mesa 26.3.1）上的问题，与沙箱、Mesa、内核无关。修法：包装层默认传 `--ozone-platform=x11`（可被用户环境变量覆盖），应用经 XWayland 以 X11 后端运行，绕开该路径，GPU 加速保留——修复后默认启动 GPU 进程零崩溃、WebGL2 为 RX 580 硬件渲染、真实画面清晰无噪点。**以下为当时的排查材料，供升级 Electron 或与上游沟通使用**（维护操作见 `nixos/scripts/dsh-desktop/README.md`）：
  - 环境：Loongson 3A6000-HV（8 核，`cpucfg lam lam_bh scq ual fpu lsx lasx crc32 lspw lvz lbt_x86 lbt_arm lbt_mips`），AMD RX580（`POLARIS10 0x1002:0x6FDF`，amdgpu），Mesa 26.1.3 / libgallium-26.3.1，GNOME 51（Mutter 51.1）Wayland 会话；内核 7.3.7（gcc）与 7.3.8（clang + LTO + 实时）上都复现，排除内核因素。同机的微信（自带 Chromium 内核）在无头环境里也报 GPU 进程初始化失败，但它的真机表现没有验证。
  - 现象：浏览器进程日志连续三次 `GPU process exited unexpectedly: exit_code=132`（约每 1.2 秒一次），然后 `Reinitialized the GPU process after a crash. The reported initialization time was 0 ms`（退回软件渲染）；此时页面里 `canvas.getContext('webgl2')` / `webgl` 都返回 `null`。退回后界面文字、图标正常，**图片区域显示为噪点**（Human 2026-12-10 23:08 截图：欢迎页两张插图全是雪花噪点，轮廓可辨）。
  - 崩溃点（`coredumpctl info <pid>` + gdb，无符号）：信号 4（SIGILL）`si_code: SI_KERNEL`；出错指令 `amswap.w $zero, $ra, $zero`（Chromium 的 IMMEDIATE_CRASH 宏），地址 `DSH Tauri + 0x4a8ac84`，前几条指令是一段逐字节的比较循环（`bnez`/`beq`/`addi.d -4`）；`ra = +0x4a8a918`；栈帧偏移依次 `+0x4a8ac84, +0x4a8a918, +0x4a986a0, +0xb9c6b10, +0xb9c670c, +0xb9c28ec, +0xb9c2bf0, +0xb982520, +0xb852778, +0xb84fa10, +0xb97d30c, +0xbdd6b28, +0xbdca0ac, +0xbdcb618`（全在 Electron 二进制内，不在 Mesa 库里）；同一进程的其它线程当时正在 `libgallium-26.3.1` 的 `util_queue_thread_func`/`cnd_wait` 里等待（说明 Mesa 已加载到驱动初始化之后）。进程命令行：`… "DSH Tauri" --type=gpu-process --ozone-platform=wayland --render-node-override=/dev/dri/renderD128 --enable-crash-reporter=… --user-data-dir=… --gpu-preferences=WAAAAAAAAA… --shared-files …`。
  - 沙箱：GPU 进程在崩溃前都停在 `InitializeSandbox() called with multiple threads in process gpu-process` 这一步附近；只有第 4 次（软件模式）才看到 `Activated seccomp-bpf sandbox for process type: gpu-process`。
  - 试过无效：`--disable-gpu-sandbox`、`--disable-features=Vulkan`、`--use-gl=angle --use-angle=gl`（都是崩 3 次）；`--in-process-gpu`（主进程自己 SIGILL，应用起不来）。
  - 有效但只是规避：`--disable-gpu`（GPU 进程不启动，零崩溃，启动不再卡 3 秒；代价是 WebGL 不可用——默认路径下同样不可用——以及没有硬件加速）。
  - 复现：`cd` 到任意目录，在 GNOME Wayland 会话里以普通用户运行 `"/nix/store/<…>-deepseek-harness-desktop-0.34.0/lib/DSH Tauri/runtime/linux-loong64/DSH Tauri" --enable-logging=stderr --remote-debugging-port=9222`（或直接 `deepseek-harness-desktop`），约 5 秒内看到三次 exit_code=132；`coredumpctl list` 能看到对应记录。
- 许可证：上游是 MIT 加一条附加条款（禁止商业性二次开发），不是 OSI 开源许可证，Nix 里按「非自由但可再分发」登记。

## 20.9 桌面应用在龙芯上只用随包内核（2026-12-11 起）

宿主补丁 `0004-loong64-desktop-uses-bundled-core-only.patch` 让本地核心探测在 loongarch64 上
直接返回「没有本地内核」：本机 PATH / 用户目录里的 dsh 不再被优先使用；设置里显式选过「本地内核」
也只会被忽略、不会被改写。本机 dsh 与桌面版从此无关，`npm update -g` 不再影响桌面版。

验证（2026-12-11，台式机）：三组对照（本机有打过补丁的 dsh / 临时 PATH 放未打补丁的官方 dsh /
完全没有 dsh）都在无头冒烟里进到主界面，harness 入口都在包内 `resources/dsh`；求值期断言
（`bash nixos/scripts/dsh-desktop/check-electron-whitelist.sh`）4 项全过；真实 Wayland 会话
15 秒到主界面。升级 Electron 或 dsh 内核时仍要过该断言，但不必再手工替换本机 dsh 的插件文件。
原先「先不要升级本机 dsh」的提醒可以改成：桌面应用不依赖本机 dsh。

## 20.10 「设置 → 模型」空白的打包原因与修法（2026-12-15）

- 现象：deepseek-harness-desktop 0.34.0 的桌面应用「设置 → 模型」右栏空白，已配置的模型与会话不受影响。
- 原因（两层）：① 官方 x64 包把 `dsh.client` 客户端插件打进 asar 内核；龙芯包改用目录型 `dsh-core-loongarch64`
  后，`resources/node_modules` 没有这些插件，桌面 bundles 解析不到，`dsh-tauri-model` 缺 `configForms`/`settingsScope`
  服务时静默跳过，`settings.section` 无活条目（`data-slot-error=settings.section`）。② 桌面专用插件按官方桌面
  0.34.0 所带内核 **0.2.2-rc.5** 的接口编写，本仓曾钉 0.2.3-alpha.2，其 primitives 无 `rankByName`，补链后仍渲染崩溃。
- 修法：`deepseek-harness-desktop` 装配时在 `resources/node_modules/@deepseek-ai/` 下，为随包内核依赖树里声明了
  `dsh.client`（`platform: "web"`）的 `@deepseek-ai` 包建立相对符号链接（同一份随包内核、版本一致、架构无关 JS，
  不从 x64 包复制）；同时把 `dsh-core-loong64` 对齐到 0.2.2-rc.5。Node 从桌面内置插件所在的
  `resources/node_modules` 向上解析即可找到客户端插件层，与官方 asar 顶层形态等价；插件依赖仍由内核树解析。
- 验证：静态 `require.resolve`；台式机 Xvfb + 临时 HOME 的包级冒烟（先在测试副本上预验证，再在真实构建产物上
  复核：设置→模型出现模型页文本、无 `data-slot-error`、日志无 `rankByName` 报错）；该断言已加入
  `smoke-test-nix-package.sh`。已知问题 21.15 待随更新上线验证。

## 20.11 随包内核对齐到官方桌面 0.34.0 所带的 0.2.2-rc.5（2026-12-15）

- 依据：官方 0.34.0 离线包的 asar 索引（只读解析 `/usr/lib/DSH Tauri/resources/dsh/*.asar`）里
  `@deepseek-ai/dsh`、`dsh-web-app`、`dsh-client-ui-settings`、`dsh-client-ui-settings-models`、
  `dsh-client-ui-renderer` 都是 **0.2.2-rc.5**；npm 上 `@deepseek-ai/dsh@0.2.2-rc.5` 的依赖树里 327 个
  `@deepseek-ai/dsh-*` 也全为 0.2.2-rc.5。0.2.2-rc.5 的客户端 JS 里有 `rankByName`（20 个文件），
  0.2.3-alpha.2 全树 0 处；桌面专用插件按 0.2.2-rc.5 接口编写，所以补插件链接后仍报 `rankByName is not a function`。
- 锁文件：在构建机用 npm 11.19.1 对 `@deepseek-ai/dsh@0.2.2-rc.5` 跑 `npm install --package-lock-only`
  生成 `package-lock.json`（全量 resolved 走 npmmirror）；台式机 `npm ci --ignore-scripts` 实测 663 个包。
  固定输出哈希按「重放 npm ci 的树 → `nix hash path`」计算（用旧锁同法复算得到原 `npm.nix` 的哈希，
  方法先校验过），新值为 `sha256-iujRF5nXIyCtu2/6yfCvXdNwy/0pGrTX3D4D4UqPVcc=`，写入 `npm.nix`。
  两个龙芯原生平台包的版本没变（require-builtin 0.1.10、node-addon-system 0.1.2、node-pty 1.2.0-beta.15）；
  `src/flock.c`/`src/main.c` 在 0.2.3-alpha.2 与 0.2.2-rc.5 树里 sha256 逐字节相同，node-addon 三个补丁无需 rebase。
- 布局变化（这次最容易踩）：0.2.2-rc.5 的 `npm ci` 把依赖**全部提升到顶层** `node_modules`
  （旧 0.2.3-alpha.2 树的部分依赖在 `dsh/node_modules` 下）：91 个 `platform: "web"` 客户端包、node-pty、
  两个原生插件入口包都在顶层。因此 `dsh-core-loong64` 把 node-addon-system 平台包放到顶层
  `@deepseek-ai/`、node-pty 改从顶层编译；桌面 profile 的客户端插件链接源改为内核顶层的
  `resources/dsh/node_modules/@deepseek-ai`（目标相对链接不变）。
- Electron 白名单：0.2.2-rc.5 树里的 `node-addon-require-builtin` 仍是 0.1.10，其源码指纹表（a58d359）和
  x64 预编译件都不认 Electron 43.7.7（只有 43.0.0 / 44.0.0 / 44.7.0 / 45-alpha），所以 `0002`（指纹表）与
  `0003`（龙芯 getter 形状）两个补丁继续保留，`check-electron-whitelist.sh` 4/4 通过。
- 真实构建与验证（2026-12-16）：在**构建机**上对主线同历史的克隆副本构建
  `nix build .#deepseek-harness-desktop -L`（23:12–00:33，低优先级、4 核）成功（DSH342_EXIT=0，输出
  `/nix/store/fp9116id0kvh13c3fslyy8jfsn3c4m7j-deepseek-harness-desktop-0.34.0`）；产物随后 `nix copy` 进台式机商店
  （不切换、不进系统闭包）做冒烟——台式机不做本地构建；
  新固定输出 `/nix/store/ahyr93g6jhza0jbsa6k13k72kmsg3gbp-dsh-core-npm-0.2.2-rc.5` 的 `nix hash path`
  等于写入 `npm.nix` 的 `sha256-iujRF5n…`；dsh 内核输出 `/nix/store/fdhd6myqs42hw6p54c2mf2j9gn22w4cq-dsh-core-loongarch64-0.2.2-rc.5`。
  真实产物上：顶层两个原生平台包与已编译 node-pty 在位；91 个客户端插件链接，`dsh-client-ui-settings(-models)`/
  `renderer` 都 `require.resolve` 到 0.2.2-rc.5；`dsh --version` = 0.2.2-rc.5；`verify-system-addon.mjs` 的
  flock/Landlock 通过；require-builtin 从顶层平台包加载。
  `smoke-test-nix-package.sh`（Xvfb + 临时 HOME，root）**SMOKE_RC=0**：`model-page.json` 的 `ok: true`、
  `settingsFound: true`、`dataSlotErrors: []`、`hasModelText: true`（对话框文本含「添加模型提供商」）；
  app.log 有 `Harness process spawned`、`dsh web`、`running 0.2.2-rc.5`，
  `rankByName|slot entry crashed|data-slot-error|settings.section` 命中 0。证据在台式机
  `/root/dsh342-real-smoke-20261216/`。
- 教训：换内核版本不只是改 `package.json`——npm 的**安装布局**（提升/嵌套）也会变，所有硬编码的依赖位置
  （原生平台包、node-pty、客户端插件链接源）都要按新锁实际装入的树复核；官方桌面自带的 asar 索引是「它到底
按哪个内核版本打包」的权威依据，不要拿 npm 的最新版代替；固定输出哈希要在真实 `npm ci` 的树上算并用旧锁
 复算验证方法，最后用真实 Nix 构建复核。

## 20.12 换包后旧依赖路径粘住旧内核：启动包装回写 dependencies.json（2026-12-16）

- 现象与根因：宿主按用户目录 `~/.local/share/dsh-tauri/dependencies.json` 记录的绝对路径选内核
  （`config/dependencies.rs` 的 `active_root_from`：manifest 的 `dependencies.dsh.overridable` 为
  `true` 且映射路径存在时优先用映射；启动时的 `record_mappings` 又把当前 active root 写回）。
  Nix 每次重打包 store 路径都会变，而旧包路径只要还在 store 里，已有安装就会一直用旧内核。真实日志在
  2026-12-16 05:33、05:43、05:49 三次启动都写 `running 0.2.3-alpha.2`（宿主已是新包 fp9116）；05:33
  前端资产因此仍是旧内核的 `index-BtxxnGTn.js`，新桌面插件调用 `rankByName` 时报
  `is not a function`，settings.section 空。20.11 那次真实产物冒烟用的是全新临时 HOME，不带用户已有的
  `dependencies.json`，所以没有暴露这个问题。此前「第一次空白、之后正常」不能作为已修复依据：真实实例
  在换包后仍会沿用旧内核，必须直接检查内核入口/版本。
- 修法（`nixos/packages/deepseek-harness-desktop/default.nix` 的 `postFixup`）：启动包装
  `wrapProgram --run "$out/bin/.dsh-fixdeps"` 在宿主进程之前执行 helper。helper 用包闭包里的 jq
  （`${jq}/bin/jq`，不依赖 PATH）只改 `dsh`/`pnpm` 两个键，保留 `node` 与其它字段；发生改动前按
  `dependencies.json.bak-时间戳` 备份，写临时文件后 rename 原子替换；JSON 无法解析或两个键缺失时原样
  保留并写一行日志；重复启动幂等。这是 Nix 下 store 路径随包变化的适配（上游把 `overridable` 设计为
  可覆盖）。jq 已加入包的函数参数，字符串插值会把它的 store 路径写进 helper；测试副本上的 helper 实际
  使用 `/nix/store/…-jq-1.8.2-bin/bin/jq`，单测在没有把 jq 放进 PATH 的情况下也能跑通；真实构建的闭包
  可在出包后用 `nix-store -q --references` 复核。
- 验证（2026-12-16，台式机 Xvfb，临时 HOME + 换包前数据副本；测试实例使用独立端口与独立内核副本，
  不占用用户正在运行的内核路径、端口或 PID 记录）：先用「当前包 + 同款 helper/渲染层补丁」的测试
  副本，在「旧 profile 链接 + 旧 `dependencies.json` + 旧 Electron 缓存」副本上首次启动，再跑全新
  HOME 回归：
  - 内核进程命令行的 `bin.js` 入口 = 当前包 `resources/dsh/.../lib/bin.js`，`dsh --version` =
    `0.2.2-rc.5`；`dependencies.json` 的 dsh/pnpm = 当前包。
  - 设置 → 模型：`settingsFound=true`、`desktopSidebarFound=true`（设置容器带
    `data-slot-sidebar="dsh-tauri-ui"`）、`desktopReturnToApp=true`（桌面壳的「返回应用」文案）、
    `dataSlotErrors=[]`、文本含「添加模型提供商」、`rendererPatchMissing=false`；frontend 日志无
    renderer patch 缺失、`rankByName`/`slot entry crashed`、无 `ERROR` 行。
  - 实际点「添加模型提供商」→ 选内置提供商 openai + 填假密钥 → 保存：列表出现 openai，点「编辑 openai」
    能打开编辑表单；`.dsh/.credentials.yaml` 出现对应 `OPENAI_API_KEY: <假密钥>`，
    `profiles/desktop/cordis.patch.yml` 出现 `openai` 提供商记录。这验证了用户可见的「新增配置」动作，
    不只是页面有文字。
  - 回归入口：`smoke-test-nix-package.sh` 新增 `SEED_BACKUP`/`SEED_HOME`/`STALE_DSH`/`STORE_TEMPLATE`/
    `SMOKE_PORT`，直接断言内核入口/版本、`dependencies.json` 回写、桌面侧栏标记、无 renderer/rankByName
    报错、添加/编辑动作；`smoke-test-stale-deps.sh` 是自包含的旧映射回归（先注入已知存在的旧内核路径，
    再跑同一套断言）；`test-fixdeps.sh` 覆盖 helper 的 JSON 改写、幂等和无效 JSON/缺键保护。在用户可能
    有应用运行的机器上，使用 `SEED_BACKUP`+`SMOKE_PORT` 或 `STORE_TEMPLATE`+`SMOKE_PORT` 隔离内核路径
    与端口。
  - 真实重建产物 `/nix/store/z0ghl8d54drpdld14p4zp113krbxqdd5-deepseek-harness-desktop-0.34.0`
    （`nix hash path` = `sha256-Y3zdjfhiKa8flhQRESNwU8Swvw5ZPcw9XOn76gwXXrg=`）于 2026-12-16 出包并复制
    到台式机；同一套严格命令在换包前副本（`final-preswap`）与全新 HOME（`final-fresh`，
    `STORE_TEMPLATE`+`SMOKE_PORT=3199`）各跑一遍，均 RC=0：`rendererPatchMissing=false`、
    `desktopSidebarFound=true`、`desktopReturnToApp=true`、`dataSlotErrors=[]`、添加→保存→列表→编辑全过、
    frontend ERROR=0、内核入口/版本为产物路径/z0gh…/0.2.2-rc.5、deps 回写；`test-fixdeps` 对真实 helper
    通过，产物 `nix-store -q --references` 含 jq 商店路径。证据在台式机
    `/tmp/dsh343-repro/final-preswap/`、`/tmp/dsh343-repro/final-fresh/`。此前测试副本的验证仍成立，但
    上线凭据以这轮真实产物为准。
- 渲染层导出补丁（2026-12-16 授权并入）：npm 0.2.2-rc.5 的
  `@deepseek-ai/dsh-client-ui-renderer/lib/client.js` 没有导出 `SlotOutlet`，导致 `dsh-tauri-ui` 的
  桌面设置侧栏保持关闭、模型页落到官方回退对话框。与官方 0.34.0 桌面离线包的 asar 内核比较
  （同版本 0.2.2-rc.5；范围是 renderer 包、web-frontend 的 index 资产与相关 patch）：只有该
  `lib/client.js` 不同（官方 53,779B、npm 53,746B，差 33 字节 ` exports.SlotOutlet = SlotOutlet;`），
  官方在 `patches/dsh-client-ui-renderer.mjs` 的 `exports.apply = apply;` 后插入；web-frontend 两个
  index 资产 hash 相同，双方都没有 `dsh-client-ui-primitives` 包。桌面包装的 installPhase 现在在内核
  拷入 `resources/dsh` 后对副本做同样的定点插入（npm 固定输出树目录/文件只读，先在 `sed` 前
  `chmod u+w` 目标目录与文件）：要求存在 `function SlotOutlet(`、锚点（允许锚点中间
  空白；npm 压缩文件实际写成 `exports.apply=apply;`）恰好命中一次、且文件里尚无 `SlotOutlet` 导出，
  否则让构建失败并打印原因；写入后再核对导出恰好一次。这是官方桌面 0.34.0 同版本内核的架构无关 JS
  补丁，目的是让桌面壳渲染层（dsh-tauri-ui）按设计启用，不再落到官方回退对话框（设置容器带
  `data-slot-sidebar="dsh-tauri-ui"` 和「返回应用」文案）。已在 npm 文件副本上验证插入结果与官方 asar
  补丁后文件逐字节相同，重复运行会被拒绝。
- 教训：只跑全新 HOME 的冒烟覆盖不了已有安装的 `dependencies.json`；桌面换包验证必须带旧映射、旧
  profile 链接和旧缓存，并直接断言实际内核入口与版本，不能只看页面文字；测试实例不得与用户实例共用
  内核路径、端口或 PID 记录。
