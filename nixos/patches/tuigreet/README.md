# tuigreet-loongarch64（下游 fork 计划与构建验证，#70）

Human 决策：上游 tuigreet 的 issue #261 被维护者关闭并明确要求停止沟通（「疑似 LLM 沟通」事件，
详见 `docs/09-upstream-feedback.md` §3/§9/§11），因此按 Human 指示建立 fork 双线维护——① 同步上游所有新内容；
② 保持 LoongArch64 兼容。

本目录存放 fork 的维护脚本与验证记录；fork 仓库本体建在 Human 的 GitHub 账号下。

## 1. 上游状态（2026-12-02 实测）

| 上游版本 | 依赖 | 龙芯构建 | 备注 |
|---|---|---|---|
| **master** `1587ae83`（2026-11-25） | `utmpx 0.2.0` | ✅ **零补丁**：`cargo build --release` 2m13s，产物 `tuigreet 0.11.0 (loongarch64-unknown-linux-gnu)` | 上游提交 `8863b04c8`（2026-11-21）用 `utmpx` 替换了已归档的 `utmp-rs` |
| **tag 0.11.2**（2026-11-25，nixpkgs 在用） | `utmp-rs 0.4.0` | ✅ 需要一行补丁：`utmp-raw 0.4.0` 的 `lib.rs` 缺 `loongarch64` cfg 分支，会被 `compile_error!` 挡住 | 本目录 `../utmp-raw-loongarch64.patch`；构建产物 `tuigreet 0.11.2.r0.g01dfb27 (loongarch64-unknown-linux-gnu)` |

结论：**上游 master 已经不需要龙芯补丁**，发新 tag 后 nixpkgs 侧的一行补丁即可退役；fork 的长期价值
转为「保持一条在龙芯上验证过的线 + 每次同步后的回归构建」。

## 2. Fork 仓库与分支模型

- 仓库：<https://github.com/HougeLangley/tuigreet-loongarch64>（Human 账号下的 fork；2026-12-02 建仓并推送）。
- 分支：
  - `master`：跟随上游，不提交龙芯改动（当前 `1587ae8`，干净基线，便于 diff）；
  - `loongarch64`：上游 master + fork 文档/回归脚本/补丁历史（`cf88e6a`，已推送）；
  - `loongarch64-v0.11.2`：tag 0.11.2 + vendored `utmp-raw` 补丁（`d09d07b`，与当前 nixpkgs 包装对齐用，已推送）。
- 发布 tag：`loongarch64-v0.11.2`（`d09d07b`）；后续按 `loongarch64-vX.Y.Z` 规则递增，tag 注释写上游 commit 与验证环境。

## 3. 上游同步机制

- **频率**：每 1–2 周一次，或上游发新 tag 时立即同步。
- **步骤**：`git fetch upstream && git checkout loongarch64 && git merge upstream/master`；冲突时优先保留
  上游实现，只在上游仍未修的地方保留龙芯补丁；上游已修的补丁删除并在 `CHANGES.md` 记一行。
- **回归**：同步后跑 `./build-fork.sh [ref]`（见 §5），输出 `REGRESSION_OK` 才更新 tag。
- **发布**：回归通过后打 `loongarch64-vX.Y.Z` tag，README 记录上游 commit、rustc 版本、内核与构建时间。

## 4. 与桌面集成（现状 = 已对齐，切换有门槛）

- 现状：`nixos/modules/desktop/hyprland.nix` 用 nixpkgs 的 tuigreet 0.11.2，并在 cargo registry 里用
  `../utmp-raw-loongarch64.patch` 打一行补丁；登录链 = greetd → cage → foot → tuigreet。
- **对齐结论**：fork 的 0.11.2 线与现有包装用的是**同一份补丁（字节相同）**，构建产物同为 0.11.2，
  行为一致 → 当前包装与 fork 对齐，不需要改动正在用的登录链。
- **切换计划**：等上游发布含 `utmpx` 的新 tag（>0.11.2）后，把包装切到 fork 的 `loongarch64-vX.Y.Z`
  产物（nixpkgs 侧去掉 registry 补丁）。**不**现在切到上游 master 构建的 0.11.0-dev——那是开发版，
  不适合放进日常登录链。
- **桌面验证**：切换时需 Human 在登录界面确认（退出会话/重启后登录一次）——GUI 动作，脚本无法代替。

## 5. 构建与验证脚本

```sh
# 从上游 master 构建（预期零补丁）
./build-fork.sh master /tmp/tuigreet-master

# 从 tag 0.11.2 构建（预期自动 vendor utmp-raw 并打补丁）
./build-fork.sh 0.11.2 /tmp/tuigreet-0.11.2
```

脚本做的事：clone 指定 ref → 若 `Cargo.toml` 仍依赖 `utmp-rs 0.4.0`，从 crates.io 取 `utmp-raw 0.4.0`、
应用 `../utmp-raw-loongarch64.patch`、用 `[patch.crates-io]` 接进来 → `cargo build --release` →
`tuigreet --version` → 打印 `REGRESSION_OK`。

**2026-12-02 实测记录（台式机 3A6000，rustc 1.99.1 / cargo 1.99.0）**：
- master：2m13s，`tuigreet 0.11.0 (loongarch64-unknown-linux-gnu)`；
- 0.11.2（vendor + 补丁）：构建成功，`tuigreet 0.11.2.r0.g01dfb27 (loongarch64-unknown-linux-gnu)`。

**推送后从 GitHub fork 克隆复跑（同日）**：
- `loongarch64` 分支：`ci/build-loong64.sh` → `tuigreet 0.11.0 (loongarch64-unknown-linux-gnu)`、
  `REGRESSION_OK cf88e6a loongarch64`（零补丁）；
- `loongarch64-v0.11.2` 分支：`cargo build --release` 1m45s → `tuigreet loongarch64.rv0.11.2.0-gd09d07b
  (loongarch64-unknown-linux-gnu)`。

**已知行为（非我们引入）**：在**非 TTY** 环境跑 `tuigreet --version`，退出时 crossterm 工作线程会打一行
`panicked at … crossterm-0.29.0/src/event/read.rs:39:30: reader source not set`（进程退出码仍为 0）。
nixpkgs 的 tuigreet 0.11.2 二进制同样如此；greetd 下是真实 TTY，不受影响。

**网络抖动**：`build-fork.sh` 的 cargo 依赖下载偶发失败（退出码 101，发生在 vendor/补丁步骤之后），
原样重跑一次即可（脚本 `set -e` 无内建重试；已列入后续改进）。

## 6. 与上游的关系

- **只做下游维护**：不向上游仓库发帖、提问、提 PR，不评论 issue #261（维护者已明确要求停止沟通并警告封禁）。
- 若上游主动接受龙芯补丁或发版含修复（如 `utmpx` 已修），删除对应补丁并在 `CHANGES.md` 与 `docs/09` 记录。
- 上游若来询问，按 docs/09 的教训：短、人话、只讲事实。

## 7. 待办

- [x] Human 在 GitHub 账号下 Fork 出 `tuigreet-loongarch64` 仓库（2026-12-02 建仓）；
- [x] 推送 `loongarch64` 分支（`cf88e6a`）、`loongarch64-v0.11.2` 分支与 tag（`d09d07b`）；`master` 保持上游 `1587ae8`；
- [ ] 上游发新 tag（含 `utmpx`）后切换桌面包装并请 Human 在登录界面确认一次。
