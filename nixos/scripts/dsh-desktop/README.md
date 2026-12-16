# 原生 DSH 桌面（龙芯）验证脚本

这些脚本是 2026-12-10 在龙芯台式机（192.168.50.14，root）上手工打通原生 DSH 桌面时用的，
整体说明见 `docs/20-dsh-desktop.md`。路径都按当时台式机上的目录写死（/root/…），换机器要改。

| 脚本 | 作用 |
|---|---|
| `build-host-from-source.sh` | 用 nix-shell + cargo 从源码编 Rust 宿主（nice 19），Electron 版本用环境变量指定、缓存离线预置 |
| `build-require-builtin-addon.sh` | 给内核的 require-builtin 插件源码打龙芯补丁并重新编出 .node（npx pnpm@9.15.9） |
| `build-oxide-module.sh` | 从 tailwindcss 4.3.3 源码编 @tailwindcss/oxide 的龙芯 N-API 模块 |
| `smoke-test-headless.sh` | 在 buildFHSEnv 里用 Xvfb 无头启动桌面、抓帧缓冲截图；`SMOKE_BUNDLED=1` 验「随包内核」布局，默认验「本地内核」 |
| `cdp-inspect.mjs` | 通过 Electron 远程调试端口（9222）读页面文字、点按钮（node ≥ 22，自带 WebSocket） |
| `smoke-launch-root-instance.sh` | 在 tmux 里启动一次 `smoke-test-nix-package.sh`（先清理 root 自己上一次的实例；只按 root 用户 + 商店路径匹配，不按进程名，避免误杀用户正在用的窗口） |
| `smoke-test-nix-package.sh` | 直接运行 Nix 构建出来的包（`OUT=<商店路径>`），无头确认「随包内核」布局能进主界面 |
| `publish-to-unstable-cache.sh` | 在笔记本打包机上把包的闭包签名写入 unstable 缓存并同步到服务器（手工发布路径，见脚本头） |
| `cleanup-root-smoke.sh` | 清理 root 自己的冒烟进程和临时目录（按用户 root + 商店路径匹配；放在脚本文件里执行，避免 ssh 命令行自匹配把自己杀掉） |
| `verify-system-addon.mjs` | 验证 dsh 内核树里的 `@deepseek-ai/node-addon-system-linux-loong64` 平台包：flock 真锁争用（子进程必须 EAGAIN、释放后必须拿到）+ Landlock 启动器探测（必须不是 unusable）。用法：`node verify-system-addon.mjs <内核树>/…/node_modules/@deepseek-ai/node-addon-system` |
| `verify-pull-on-laptop.sh` | 在笔记本（缓存节点）上验证 unstable 缓存里的新桌面包：以 unstable 公钥为信任锚，把整个闭包拉进一次性商店并校验签名。它没有参与构建、不受 nix narinfo 负缓存影响（在构建机上验证要先清缓存，脚本已代劳，见 docs/20） |
| `verify-pull-from-unstable-cache.sh` | 以 unstable 公钥为信任锚，把包的闭包从服务器拉进一次性商店并校验（发布后的端到端验证） |
| `build-nix-package.sh` | 用 Nix 沙箱构建 `.#deepseek-harness-desktop`（正式的打包路径，见 `packages/deepseek-harness-desktop/`） |
| `check-electron-whitelist.sh` | 只求值、不构建：证明「桌面包的 Electron 版本」与「内核原生插件认可的版本」在求值期被强制一致（见下一节） |

`../kernel-build-chain.sh` 是另一条线（内核构建）：先编内核包，成功后自动编系统闭包。

## Electron 版本与内核插件白名单的一致性检查

桌面版能不能起来，取决于包里的 Electron 运行时版本是否在 dsh 内核原生插件 `node-addon-require-builtin` 认可的范围里。
在龙芯上这由两个补丁共同决定：`nixos/patches/dsh-node-addon-loongarch/0002-…runtime-fingerprint.patch`（运行时指纹表）
和 `0003-…clang-getter-shape.patch`（龙芯解码器认的 getter 形状），两处都得认同一个版本，少一处运行时就拒绝加载
（2026-12-10 桌面版起不来，就是 0002 缺了 43.7.7）。

配方里的做法是**求值期断言**：`packages/node-addon-require-builtin-loongarch64/default.nix` 在求值时解析两个补丁文本，取出
都认的版本集合（`passthru.acceptedElectronVersions`，并断言两处补丁自身一致）；`dsh-core-loong64` 原样透传；
`deepseek-harness-desktop` 里的 `electronVersion` 不在集合里就 `throw`，报错写明「Electron X 不在内核原生插件认可的版本里」
和两边各认哪些版本。断言通过时不改任何派生项输入，产物路径与改动前完全一致。

```bash
# 在龙芯机器上（有 nix、能取到 flake.lock 里钉的 nixpkgs 即可；纯求值，不构建）
bash nixos/scripts/dsh-desktop/check-electron-whitelist.sh
bash nixos/scripts/dsh-desktop/check-electron-whitelist.sh --expect-path /nix/store/…-deepseek-harness-desktop-0.34.0
```

四个用例，全部只跑 `nix eval`：① 正向——真实配方求值通过，打印产物路径与白名单；② 把 `electronVersion` 改成 44.7.0
（官方有、龙芯补丁不认）→ 求值必须失败并指明 44.7.0 与白名单；③ 改成 99.0.0 → 同上；④ 删掉 0003 里 43.7.7 的 getter
样本 → 两处补丁不自洽，求值必须失败。任何一条不符预期脚本以非零退出；反向用例都在临时拷贝上改，不碰真实仓库。
升 Electron 或 dsh 内核时的顺序：先给两处补丁加上新版本，再改桌面包的 `electronVersion`；忘了就会在这里或求值时被拦下。

## 龙芯上桌面应用只用随包内核

行为：宿主补丁 `nixos/patches/dsh-electron-loongarch/0004-loong64-desktop-uses-bundled-core-only.patch` 在
`src/service/core/local.rs` 的 `local_core()` 开头对 loongarch64 直接返回「没有本地内核」（`cfg!` 编译期常量，其它架构不变）。
效果：龙芯上桌面应用启动一律用随包内核（`$out/lib/DSH Tauri/resources/dsh/`），不去探测、不去使用本机 PATH 或用户目录里的
`dsh`；设置里显式选过「本地内核」也只会被忽略、不会被改写。原因：本机 `npm i -g` 的 dsh 带的原生插件未必认这个 Electron
运行时（求值期断言只保证随包内核与它同步）。所以**桌面应用不依赖本机 dsh**——对本机那份执行 `npm update -g` 不再影响桌面版；
终端里的 `dsh` 命令（CLI shim）是另一条路，不在本补丁范围内。

升级注意：换 Electron 或 dsh 内核时，随包内核仍然要满足求值期断言；本机 dsh 与桌面版从此无关，不必再手工替换它的插件文件。

验证命令（在龙芯机上，纯求值）：`bash nixos/scripts/dsh-desktop/check-electron-whitelist.sh`。
三组对照的冒烟（无头、不预置设置、进主界面为准）用 `smoke-test-nix-package.sh`（OUT=新包路径），分别在三份 env 下跑：
冒烟脚本自带 Xvfb 并设置 DISPLAY，2026-12-11 起包装层默认走 X11 后端，无头冒烟不受影响；若绕过脚本手工经 SSH 启动应用，
环境里没有图形会话变量时需自备 X 服务（如 Xvfb），指向真实会话则要同时带上 DISPLAY 与 XAUTHORITY（权限文件每次会话不同，
可从该会话的进程环境里取）；两者缺一会启动失败。
(a) 默认 PATH（本机有打过补丁的 dsh）；(b) PATH 前置一个临时目录，里面放一份未打补丁的官方 `dsh`；(c) PATH 里没有 dsh、HOME 指向空目录。
判定：三组都进主界面，且 harness 进程的入口都在包内 `resources/dsh/node_modules/@deepseek-ai/dsh/lib/bin.js`（不在用户目录）。

## 龙芯上 GPU 进程不再崩溃：默认走 X11（XWayland）后端（2026-12-11）

问题：桌面应用在 Wayland 会话里启动时，GPU 进程会崩 3 次（`exit_code=132`，SIGILL）后退回软件渲染，图片区域出现噪点（「花屏」）。
根因（用上游调试符号把 core 符号化到源码行）：GPU 进程在 viz 合成出帧时，把 Wayland 的 DMA-BUF native pixmap 导入成 EGLImage，
在 `ui/ozone/common/native_pixmap_egl_binding.cc` 的 `NativePixmapEGLBinding::InitializeFromNativePixmap` 里撞上求值期检查——
第 188 行的 `CHECK_LE(plane 数, 4)`，以及 `PushEGLIntOrDie` 里 `base::checked_cast<EGLint>` 对 DMA-BUF offset / modifier 的检查
（`base/numerics/safe_conversions.h:105`）。这是 Chromium 150 的 Wayland 导入路径在本机（AMD RX 580 / Mesa 26.3.1 / 龙芯）上的问题，
不是沙箱、不是 Mesa、不是内核。

修法：包装层默认给宿主传 `--ozone-platform=x11`（`wrapProgram --set-default TAURI_RUNTIME_ELECTRON_ARGS`），让应用经 XWayland
以 X11 后端运行，绕开这条 Wayland DMA-BUF 导入路径；GPU 加速保留（实测 WebGL2 的 renderer 是
`ANGLE (AMD, Radeon RX 580 …, OpenGL 4.6)`，GPU 进程崩 0 次）。用户想用原生 Wayland 时环境变量优先：
`TAURI_RUNTIME_ELECTRON_ARGS=--ozone-platform=wayland deepseek-harness-desktop`。

升级注意：换 Electron 版本后要重新确认这一条——若上游修好了 Wayland 导入路径，可以去掉这个默认值。
验证命令：真机会话启动后日志里 `GPU process exited unexpectedly` 应为 0；页面里 `webgl2` 的 UNMASKED_RENDERER 应是 AMD 硬件渲染器。

## 启动包装回写依赖映射、渲染层导出补丁与冒烟回归（2026-12-16）

宿主启动时优先使用用户目录 `~/.local/share/dsh-tauri/dependencies.json` 里的旧内核绝对路径；
Nix 换包后旧 store 路径仍在时，已有安装会继续用旧内核。`deepseek-harness-desktop` 的启动包装现在
在宿主前运行 `.dsh-fixdeps`，用包闭包里的 jq 只把 `dsh`/`pnpm` 改回当前包，保留其它字段，按时间戳
备份并原子替换；JSON 无效或键缺失时不改并写日志。完整说明与背景见
[`docs/20-dsh-desktop.md`](../../../docs/20-dsh-desktop.md) §20.12。

`installPhase` 还在内核拷入后镜像了官方桌面 0.34.0 对同版本内核的 33 字节 renderer 补丁：
在 `resources/dsh/node_modules/@deepseek-ai/dsh-client-ui-renderer/lib/client.js` 的
`exports.apply=apply;` 后插入 ` exports.SlotOutlet = SlotOutlet;`（锚点允许空白，要求恰好一次且
尚无已有导出；否则构建失败暴露漂移）。没有它 dsh-tauri-ui 的桌面设置侧栏不会启用，模型页会落在
官方回退对话框。测试副本上插入结果与官方 asar 的内核文件逐字节一致。

回归脚本：

- `smoke-test-nix-package.sh`：常规包级冒烟。可选 `SEED_BACKUP=<换包前备份根>`、`SEED_HOME=<整理好的
  HOME 副本>`、`STALE_DSH`/`STALE_PNPM`（注入旧映射）、`STORE_TEMPLATE`（给全新 HOME 放 `.store.dat`）、
  `SMOKE_PORT=<端口>`（配合已有 `.store.dat` 用隔离端口）。除页面文本外，还直接断言内核进程实际
  `bin.js` 入口与 `dsh --version` 属于当前包、`dependencies.json` 的 dsh/pnpm 已回写、设置页无
  `data-slot-error`，设置容器必须带 `data-slot-sidebar="dsh-tauri-ui"` 和「返回应用」桌面文案
  （不是官方回退对话框），并实际添加一个提供商（openai + 假密钥）保存、检查凭据/设置文件、再打开
  编辑。frontend 日志中的 renderer patch 缺失、`rankByName`/slot crash/`ERROR` 都视为失败。
- `smoke-test-stale-deps.sh`：自包含的旧映射回归（先跑 `test-fixdeps.sh`，再启动当前包对着一个已知
  存在的假旧内核路径，断言内核实际入口/版本和依赖回写）。构建机可直接用它；在用户可能有应用运行的
  机器上同时给 `STORE_TEMPLATE=<某副本的 .store.dat>` 与 `SMOKE_PORT=3199`，或改用 `SEED_BACKUP`。
- `test-fixdeps.sh`：`.dsh-fixdeps` 的 JSON 行为单测（只改两个键、保留其它字段、时间戳备份、无效
  JSON/缺键不改并写日志、重复运行幂等）。

测试实例不要与用户正在运行的应用共用内核路径、端口或 PID 记录；`smoke-test-nix-package.sh` 在旧映射
指向 `/nix/store/...` 且当前包没有启动包装改写时，会在启动前直接拒绝，避免误用商店旧路径。
