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

`../kernel-build-chain.sh` 是另一条线（#83 内核）：先编内核包，成功后自动编系统闭包。
