# Chromium 上游对 LoongArch64 的态度与提交门槛调查（只读）

日期：2026-12-13。范围：官方政策、LoongArch 历史、其它架构先例、逐条门槛对照、建议与最小路径。
**本调查没有向上游发帖、建 issue 或提交任何东西；AOSC 一途按 Human 2026-12-13 决定不提交。**
## 0. 结论（先看这里）
- **对「完整新架构支持（new port）」：仍是否定的高门槛，不是个人敌意。** 2022-11-21 Chrome eng-review
  已作决定（[issue 42390814](https://issues.chromium.org/issues/42390814) 的评论原文：“Per Chrome eng-review
  decision on 2022-11-21.”）；[issue 40218663](https://issues.chromium.org/issues/40218663)「want new
  architecture loongarch supported」的 comment 7 被社区转述为“Chromium has rejected loongarch support since
  2022”（[Debian 邮件，2025-05](https://lists.debian.org/debian-loongarch/2025/05/msg00001.html)）。今天
  官方工具链的承诺范围仍是 **4+ CPUs（arm/arm64/x86/x64）**（`docs/toolchain_support.md`），
  `docs/supported_platforms.md` 也未把 LoongArch 列为支持架构。
- **对「单点 ifdef 修复」：政策明确友好。** `docs/contributing.md` 原文：“adding one ifdef branch for an
  unsupported architecture has negligible cost and is likely fine”。2022 年 [CL 3529910](https://chromium-review.googlesource.com/c/chromium/src/+/3529910)
  的 LoongArch `LaunchProcess` 支持、2025 年 [CL 6532449](https://chromium-review.googlesource.com/c/chromium/src/+/6532449)
  的 target triple 支持都已合并；V8 至今有活跃的 Loong64 补丁流（2026-12 仍有 merged/NEW CL）。
- **建议**：**不提交完整「新架构适配」**（继续按 Human 决定自行维护）；**1 行 sandbox 修复可以选择单独提交**
  作为社区 bugfix（需 Human 本人完成 CLA/Gerrit；见 §4）。若不想承担评审往返，继续自维护完全可行——代价只是
  每次 Chromium 升级时 rebase 这一行。
## 1. 官方政策原文
### 1.1 支持级别（`docs/supported_platforms.md`，2026-12-13 取源）
- “To keep this cost manageable the Chromium project is **very conservative in adding new supported
  platforms and products**, with additions requiring approval by Chrome ATLs (chrome-atls-discuss@google.com).”
- 定义：**officially supported** = “there are bots on Chromium's waterfall and commit queue that build and
  run tests on that platform”；**community supported** = “the community sends patches to unbreak things,
  and we accept these patches unless they introduce undue cost in the judgment of the local owners”；
  **unsupported** = “Actively blocked from working upstream”。
- Linux 一节原文：“We occasionally get patches for different architectures, or for the gcc build, and we
  **typically accept those patches**. We do not support downstream forks of Chromium and we typically won't
  entertain patches for those.”

### 1.2 代码贡献门槛（`docs/contributing.md` §Code guidelines，2026-12-13 取源）

- “When you are adding support for a **new OS, architecture, compiler/STL implementation, platform, or
  simply a new top-level directory**, please send an email to **chrome-atls@google.com and get approval**.”
- “we will accept only things that are used by the Chromium project … and things whose benefit to Chromium
  outweighs any cost increase in maintaining Chromium's supported toolchains, architectures, and platforms
  (**e.g. adding one ifdef branch for an unsupported architecture has negligible cost and is likely fine**,
  but introducing new abstractions or changes to higher level directories has a high cost…).”
- “All contributors must have valid **Gerrit/Google accounts** … and complete the **contributor license
  agreement**.” 首次贡献还要在 `AUTHORS` 里加本人/组织条目（评审者会核对 CLA）。

### 1.3 工具链（`docs/toolchain_support.md`，2026-12-13 取源）

- 工具链面向 “7+ platforms … targeting **4+ CPUs (arm, arm64, x86, x64)**”；新 build config 要“Talk to
  the toolchain team”，有 clang ToT/CQ bot 的配置才有“不因 clang roll 被破坏”的保证；没有 bot 的配置
  “we won't revert toolchain updates”，只尽力帮修。

### 1.4 V8 的明确先例（`https://v8.dev/docs/ports`，2026-12-13 取源）

- 页面按架构列出处理方式；**“Loong64 (not officially supported): The Loong64 team will do the port.
  Contact/CC the team … v8-loongarch64-ports@chromium.org”**。同页 MIPS、PPC、s390、RISC-V、x87 也都是
  “not officially supported + 各自 team 负责”，Loong64 与它们同级，不是被单独封杀。

## 2. 历史与现状时间线

| 日期 | 事件 | 含义 |
|---|---|---|
| 2022-05-06 | [CL 3529910](https://chromium-review.googlesource.com/c/chromium/src/+/3529910) “feat: Add loongarch support in LaunchProcess” **MERGED** | 单点 LoongArch ifdef 补丁可被接收（评审：Code-Review+1 + CQ） |
| 2022-11-21 | Chrome eng-review 对 [issue 42390814](https://issues.chromium.org/issues/42390814) 的决定 | 完整 new port 被否/不纳入官方支持（原话见 §0） |
| 2025-05-12 | [CL 6532449](https://chromium-review.googlesource.com/c/chromium/src/+/6532449) “[loong64][build] Add loongarch64 target triple info” **MERGED**（main） | 构建配置层单点补丁仍可合入 |
| 2026-03 至 12 | V8 持续有 `[loong64]` 补丁 merged / 新上传（如 #8960152、#8947617 均 MERGED，2026-12 更新；2026-12-13 仍有 NEW） | V8 层社区移植活跃，非冻结 |
| 2026-12-13 | `sandbox/linux/seccomp-bpf-helpers/syscall_sets.cc` 的 `__loongarch__` 出现 **0 次**；`build/toolchain/linux/BUILD.gn` 有 `clang_loong64`/`gcc_loong64` 工具链（7 处 loong）；`build/config/compiler/BUILD.gn` 把 loong64 列入 FORTIFY 例外（1 处） | 部分构建支持已在，但沙箱分类仍缺这一行；浏览器整体仍非官方支持 |

## 3. 逐条门槛对照（完整 new port vs 我们的 1 行修复）

| 门槛（原文见 §1） | 完整新架构支持 | 我们的 1 行 ifdef |
|---|---|---|
| Chrome ATL 邮件审批（chrome-atls@google.com） | **需 Human 发邮件申请**；无批准不能进 | 单行 ifdef 按 contributing “likely fine”，通常不需要按 new port 申请；如评审要求再补 |
| 官方支持需 waterfall + CQ bots | **不满足**：我们没有 LoongArch Chromium CI/bots | 不要求（社区补丁不要求 bots） |
| 成本规则：不得引入新抽象/高层目录改动 | **不满足**：完整移植会动 build/、sandbox/、base/ 等多处 | **满足**：只给既有 mmap 分支加一个架构宏 |
| CLA + Gerrit/Google 账号 | 不满足，必须 **Human 本人**签（团队不能代签） | 同左（必须 Human） |
| AUTHORS 条目 | 需加（Human/组织名义） | 需加（Human/组织名义） |
| OWNERS 评审 | 需要多个目录 OWNERS 长期评审 | 需要 sandbox OWNERS 一两位；范围小、易评审 |
| 构建/测试证据 | 要全量构建、测试与长期回归；无 loong bot 要自证 | 需重编后 `verify-sandbox.sh` PASS + 复现日志（周二具备） |
| 长期维护承诺（engineer accountability） | 需要团队/基础设施承诺 | 不需要官方承诺；接收后我们继续跟 upstream |
| 下游 fork 限制（“不接收下游 fork 的补丁”） | 不适用（要上游化整包） | 补丁本身是干净 upstream 改动，不带 AOSC 分支语义 |

## 4. 建议与最小可行路径

**建议（明确）**：

1. **不提交「新架构适配」完整移植**。依据：2022-11-21 eng-review 已否；官方支持要求 Chrome ATL 批准 +
   waterfall/CQ bots + 长期 accountability，我们都没有；完整移植会违反“no new abstractions/high-level changes”
   的成本规则。继续按 Human 决定自行维护（AOSC 不提交；Chromium 不提交完整移植）。
2. **1 行 sandbox 修复可选单独提交**（不绑定完整移植）。它符合 contributing 的“one ifdef likely fine”，
   也有 2022/2025 两个合并先例。是否值得花 Human 的 CLA/评审时间，由 Human 定；不提交也不影响我们自维护。

**若 Human 决定提交这 1 行（最小路径）**：

1. Human 本人：Google 账号 + 签 ICLA（或公司 CCLA），在 `AUTHORS` 加条目；团队不能代签、不能代持账号。
2. 在 `issues.chromium.org` 建一个 issue：现象（非 root 带沙箱即崩）、`seccomp-bpf failure nr=0xde`、调用栈/
   反汇编、最小补丁、重编后 `verify-sandbox.sh` PASS 的证据（无 loong CI，必须自证）。
3. 用 `git cl upload` 或 Gerrit 网页上传 CL（`chromium-review.googlesource.com`，不是 GitHub PR），
   描述里 `Bug: <issue>`；CC `v8-loongarch64-ports@chromium.org` 仅用于 V8 相关，本补丁找 sandbox OWNERS。
4. 等 Code-Review/CQ；如被要求“先按 new port 走 ATL 审批”，**停**——那等于完整移植，按建议 1 放弃并自维护。
5. 预计周期：顺利数天到数周；无 loong bot 时评审可能要求更多自测证据。失败不丢人，回退为自维护。

## 5. 不确定性

- 2022-11-21 的完整决定原文未能从公开页面直接取得全文（只取到评论首句与 issue 标题/社区转述）；结论以
  “官方今天仍不把 LoongArch 列为支持架构 + 单点补丁仍可合入”这一可核事实为准。
- Chrome ATL 对“单行 ifdef 是否需要审批”没有逐字案例；按 contributing 原文属 likely fine，但评审者可能
  保守要求走审批——这是提交的主要不确定性。
- V8 的活跃不等于 Chromium 浏览器整体支持；两者政策分开。

## 6. 来源（2026-12-13 访问）

- 支持级别：<https://chromium.googlesource.com/chromium/src/+/main/docs/supported_platforms.md>
- 贡献/CLA/成本规则：<https://chromium.googlesource.com/chromium/src/+/main/docs/contributing.md>
- 工具链：<https://chromium.googlesource.com/chromium/src/+/main/docs/toolchain_support.md>
- V8 移植政策：<https://v8.dev/docs/ports>
- 2022 决定：<https://issues.chromium.org/issues/42390814>、<https://issues.chromium.org/issues/40218663>
- Debian 社区转述：<https://lists.debian.org/debian-loongarch/2025/05/msg00001.html>
- 已合并单点先例：<https://chromium-review.googlesource.com/c/chromium/src/+/3529910>、
  <https://chromium-review.googlesource.com/c/chromium/src/+/6532449>
- V8 loong64 变更查询：<https://chromium-review.googlesource.com/changes/?q=loong64+status:merged>
- 上游源码：<https://chromium.googlesource.com/chromium/src/+/main/sandbox/linux/seccomp-bpf-helpers/syscall_sets.cc>、
  <https://chromium.googlesource.com/chromium/src/+/main/build/toolchain/linux/BUILD.gn>、
  <https://chromium.googlesource.com/chromium/src/+/main/build/config/compiler/BUILD.gn>
