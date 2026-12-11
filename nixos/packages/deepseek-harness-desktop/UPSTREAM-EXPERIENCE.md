> 待 Human 过目的草稿，未经主理人不得外发。
> 日期：2026-12-12。

（标题建议：龙芯 LoongArch64 上从源码构建桌面的经验——Electron 版本指定、插件指纹与 X11 后端）

我们在 NixOS（LoongArch64，Loongson 3A6000）上用社区移植版 Electron 43.7.7（darkyzhou/electron-loong64）
把 deepseek-harness-desktop 从源码构建成功并日常运行。给构建链打了三处龙芯补丁：

- `electron-rs` 认 `loongarch64` 架构（原白名单只有 x64/arm64/ia32/armv7l）；
- 构建期 Electron 版本改为可用环境变量指定——官方写死 44.7.0，龙芯只有社区 43.7.7；
- 内核原生插件 `node-addon-require-builtin` 的 Electron 指纹白名单加 43.7.7（配套解码器 getter 形状补丁）。

上游需要知道的三件事：

1. **构建期 Electron 版本要可指定**。`electron-rs` 里版本是写死的；龙芯社区移植版版本号落后官方一个大
   版本，写死就无法在龙芯准备运行时。我们让版本可由环境变量指定（龙芯传 43.7.7），并由 0001 那处补丁
   把 loong64 指向社区移植版的下载源。
2. **内核原生插件要认这个 Electron 指纹**。`node-addon-require-builtin` 的白名单没有 43.7.7 时，插件在
   Electron 节点模式下拒绝加载，桌面起不来；而且指纹表和解码器 getter 形状两处必须认同一个版本。
   我们加了一个求值期断言（四用例、只跑 `nix eval`）：配方里的 Electron 版本不在两处补丁共同认可的
   集合里就直接报错；升版本时先改补丁再改版本号，忘了会被拦下。
3. **显卡进程在 Wayland 下会崩，默认应走 X11 后端**。现象：GPU 进程连崩 3 次（`exit_code=132`，
   SIGILL）后退回软件渲染，图片区域花屏；用调试符号把 core 定位到 Wayland DMA-BUF 导入 EGLImage
   路径上的求值期检查。修法：包装层默认给宿主传 `--ozone-platform=x11`（用户环境变量可覆盖），绕开
   该路径。修复后 GPU 进程零崩溃，WebGL2 是硬件渲染（AMD RX 580，OpenGL 4.6）。

构建耗时：宿主 `cargo build --release` 约 23 分钟（Loongson 3A6000，4 核 8 线程）。

限制：以上只在一台机器（3A6000 + AMD RX 580）上验证，未在官方 CI 跑过；Electron 用的是社区移植版而非
官方构建。
