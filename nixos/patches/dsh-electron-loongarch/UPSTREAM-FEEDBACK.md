<!--
状态：待 Human 过目的草稿，未经主理人不得外发。
日期：2026-12-12
-->

# 反馈草稿一：发往 hairyf/electron-rs（评论，建议追加到其 #25）

> 结论先行：社区移植版 Electron 43.7.7 已经通过新的自定义镜像路径在真机上取用成功，配套补丁后在 NixOS 打包环境下完成构建并在 Loongson 3A6000 上运行。谢谢 #25 把这条路打通了。

- 实测环境：Loongson 3A6000、NixOS、新世界 glibc。下载使用 `ELECTRON_MIRROR` 指向 [darkyzhou/electron-loong64](https://github.com/darkyzhou/electron-loong64/releases)（其 release 附 `SHASUMS256.txt`，与 #25 的校验要求一致），版本 `43.7.7`，按官方校验和核对通过。
- 打包环境要点：我们的构建把 Electron 发行包作为固定输入预先放入缓存目录（等价于 `<mirror>/v<version>/` 布局），再由 electron-rs 按 #25 的逻辑解析；编译整个桌面应用（含本 crate）时在龙芯上需要调大 `RUST_MIN_STACK`（示例 512 MiB，Rust 1.99 在部分 crate 上默认栈会溢出）。
- 限制：以上仅一台机器、一次构建，未在官方 CI 上验证。
- 建议（先不开 PR）：`loong64` 的默认下载源可以考虑直接指向 darkyzhou 的社区版（省去使用者手动配置镜像）；如你们倾向保持官方源默认，这条仅作记录。

# 反馈草稿二：发往 hairyf/tauri-runtime-electron（评论，建议追加到其 #25）

> 结论先行：经 #25 的按平台指定版本机制消费 Electron 43.7.7 在 Loongson 3A6000 + NixOS 上可用；另有一条重要实测——43.7.7 在 Wayland 原生后端、AMD 显卡（RX 580）上 GPU 进程启动即崩，需要让应用走 X11 后端规避（GPU 加速保留）。供选型与文档参考。

- 崩溃形态：GPU 进程启动阶段立即以 SIGILL 退出（Chromium 的 `IMMEDIATE_CRASH`），连续三次后退回软件渲染，WebGL 不可用。
- 根因（已用上游调试符号符号化到 Chromium 源码行）：Wayland 合成器输出的 DMA-BUF native pixmap 在导入为 EGLImage 时触发求值期检查失败——`ui/ozone/common/native_pixmap_egl_binding.cc:188` 的 `CHECK_LE(plane 数, 4)`，以及 `PushEGLIntOrDie`（`base/numerics/safe_conversions.h:105` 的 `checked_cast<EGLint>`）对 DMA-BUF offset/modifier 的范围检查；三份 core 崩在同一地址。
- 规避与结果：应用侧改用 `--ozone-platform=x11`（XWayland）后绕开该导入路径；GPU 进程零崩溃，WebGL2 渲染器为 `ANGLE (AMD Radeon RX 580 … radeonsi, OpenGL 4.6)`——硬件加速保留。
- 建议：Electron 43.x 在 Wayland 原生后端的已知问题（含对 AMD GPU 的敏感性）值得在选型说明或文档中提示；受影响组合可优先考虑 X11 后端。

# 反馈草稿三：发往 dsh-tauri/deepseek-harness-desktop（在已关闭的 #1653 下跟进一条短评）

> 跟进：这个方向我们已经在龙芯真机上跑通了。

- Electron：社区移植版 43.7.7（[darkyzhou/electron-loong64](https://github.com/darkyzhou/electron-loong64/releases)，`SHASUMS256.txt` 校验通过）经自定义镜像路径取用，在 NixOS 打包环境完成桌面包构建，Loongson 3A6000 上正常运行。
- 配套改动：electron-rs 的 loong64 识别（已在其主分支上）与 tauri-runtime-electron 的版本/镜像按平台指定（其 PR #25 已合并）之外，我们另有少量本地补丁（默认目录型核心、只用随包核心），以及一条 `dsh-node-addon-require-builtin` 的 loong64 运行时探测（PR 素材已备，将另行提交）。
- 一条已知问题供选型参考：43.7.7 在 Wayland 原生后端 + AMD 显卡（RX 580）上 GPU 进程启动即崩（已符号化到 Chromium 的求值期检查），需走 X11 后端规避、硬件加速保留。

（同一话题只留这一条评论，不补发第二条。）
