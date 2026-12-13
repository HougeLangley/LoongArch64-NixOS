# Chromium 沙箱在 LoongArch 上拒绝 mmap：缺陷说明与向上游贡献的准备

> 本文是贡献准备材料，**没有实际向上游提交**。提交与否、用谁的账号、提交到哪个分支，由维护者决定。
> 对应本仓库补丁：[`0023-loongarch-is-mmap-syscall-set.patch`](0023-loongarch-is-mmap-syscall-set.patch)。
> 涉及版本：Chromium 158.0.8127.107（本仓库）；AOSC 当前 spec 为 148.0.7778.180（提交前需 rebase）。
> 关键术语：seccomp-BPF system call filter（系统调用过滤）、signals（信号）、sandbox helper（沙箱助手）。

## 1. 问题现象（Phenomenon）

- 在 LoongArch64 上，**非 root** 用户**不带** `--no-sandbox` 启动 Chromium 时，渲染进程/子进程启动即崩：
  早期表现为 SIGILL（`rc=132`），补上沙箱助手后表现为 SIGSYS（seccomp 拒绝系统调用）。
- 带 `--no-sandbox` 可正常启动；带 `--disable-seccomp-filter-sandbox`（只关 seccomp 过滤、保留其它沙箱）也可正常启动——
  说明问题在 seccomp-BPF 的系统调用分类，而不是用户命名空间或内核配置：构建机与台式机
  `user.max_user_namespaces` 均已启用，无 `unprivileged_userns_clone` 限制，内核侧无碍。
- 第一道坎是 Chromium/nixpkgs 的打包配置强制要求 `CHROME_DEVEL_SANDBOX` 指向 setuid 沙箱助手（`sandbox_sandbox_host`），
  未设置时会进 `CHECK` 陷阱（SIGILL，调用栈里 `bl getenv` 之后 `beqz` 跳进 0x38600400+break 的陷阱块；
  同形态共 121,592 处）。
  设置助手（nix store 里的文件需临时 `chmod 4755` 或由 `security.wrappers` 提供 setuid）后可越过；
  此时才暴露真正的第二道坎。
- 第二道坎（本缺陷）：沙箱子进程在分配线程栈（`mmap`，长度约 8 MB，`PROT_READ|PROT_WRITE`，
  `MAP_PRIVATE|MAP_ANONYMOUS|MAP_STACK`）时被 seccomp 过滤器直接 SIGSYS：
  `seccomp-bpf failure in syscall nr=0xde`（0xde = 222 = LoongArch 的 `mmap`）。

## 2. 根因（Root cause）

源码位置：`sandbox/linux/seccomp-bpf-helpers/syscall_sets.cc`，函数 `SyscallSets::IsMmap(int sysno)`：

```c
bool SyscallSets::IsMmap(int sysno) {
  switch (sysno) {
#if defined(__i386__) || defined(__x86_64__) || defined(__mips__) || \
    defined(__aarch64__)
    case __NR_mmap:
#endif
#if !defined(__LP64__)
    case __NR_mmap2:
#endif
      return true;
    default:
      return false;
  }
}
```

架构条件里没有 `__loongarch__`。在 LoongArch64 上：
`IsMmap(222)` 返回 `false` → `mmap` 落入「未知系统调用」分类 → seccomp 过滤器返回 `SECCOMP_RET_TRAP` →
`sigsys` 处理器发 SIGSYS，进程终止。`mmap` 本来是**允许**的地址空间操作
（同一文件的 `IsAllowedAddressSpaceAccess()` 已包含 `case __NR_mmap`），只是分类函数没把它认出来；
  进入 `IsMmap` 分支后**仍有 flags 白名单检查**（不是放开全部 mmap）。

证据要点：
- 调用栈/反汇编：`SyscallSets::IsMmap` 的判定分支不含 loongarch 条件；崩溃点发出的 seccomp 失败信息为
  `seccomp-bpf failure in syscall nr=0xde`；
- 对照实验：`--disable-seccomp-filter-sandbox` 后同一程序正常；
- 既有龙芯补丁的事实：AOSC 的 `0014-AOSCOS-sandbox-add-LoongArch-support.patch.loongarch64`
  （本仓库的 `0014-rebased.patch`）已经给 `syscall_sets.cc` 加了一批 `__loongarch__` 条件
  （本仓库版本为 28 处/30 行），**唯独漏了 `IsMmap`**。这不是新增架构支持，而是补齐遗漏。

## 3. 最小补丁（Minimal patch）

```diff
--- a/sandbox/linux/seccomp-bpf-helpers/syscall_sets.cc
+++ b/sandbox/linux/seccomp-bpf-helpers/syscall_sets.cc
@@ -491,7 +491,7 @@ bool SyscallSets::IsMmap(int sysno) {
   switch (sysno) {
 #if defined(__i386__) || defined(__x86_64__) || defined(__mips__) || \
-    defined(__aarch64__)
+    defined(__aarch64__) || defined(__loongarch__)
     case __NR_mmap:
 #endif
 #if !defined(__LP64__)
```

安全性：只把 LoongArch 纳入**既有的** `mmap` 允许分支，不改变其它架构的任何判定；`mmap` 在 LoongArch
上本来就是正常的地址空间操作，`IsAllowedAddressSpaceAccess()` 也已允许它。它不会让任何新系统调用在其它架构上被放行。

## 4. 验证方法（Verification）

1. 用打了补丁的源码重编 Chromium（本仓库需要约 40 小时全量重编；AOSC 按其构建流程重编）。
2. **判据**：以**非 root** 用户、**不带** `--no-sandbox`、headless
   `chromium --headless --dump-dom about:blank` 退出码 **0**、能输出 DOM、无 SIGSYS；
   同时确认 `CHROME_DEVEL_SANDBOX` 指向真实 setuid 助手（或未设置时走用户命名空间沙箱）。
3. 对照：`--disable-seccomp-filter-sandbox` 应同样正常；`--no-sandbox` 不作判据（它绕过整个沙箱）。
4. 日志：`journalctl -k` / `dmesg` 不应再出现该进程的 `seccomp-bpf failure`/SIGSYS 记录。
5. 反向验证：不打补丁的同版本二进制在相同条件下应复现 SIGSYS（用于上游 issue 的复现说明）。

> 本仓库的补丁目前只做了源码级/构建窗口准备，实机重编验证要等构建窗口完成后补；
> 向上游提交时应附上实际编译与运行验证结果（AOSC 维护者环境或我们的构建机均可）。

## 5. 与既有龙芯补丁的关系

- AOSC 包树的编号：`0013` = third_party-swiftshader 龙芯支持，**`0014` = sandbox 龙芯支持**
  （改 `syscall_sets.cc` 的就是它；本仓库对应 `0014-rebased.patch`），`0015` crashpad、`0016` dav1d、
  `0017` ffmpeg。本补丁是 `0014` 的**增量修复**：只补 `IsMmap` 一处遗漏，不重复、不覆盖 `0014`。
- 本仓库的补丁编号 `0023` 是接着 AOSC 现有系列（`0013`–`0022`）的下一号；提交 AOSC 时应保持同样的
  `git format-patch` 风格（From/Subject/Link/Signed-off-by）和 `.loongarch64` 后缀（仅龙芯构建应用）。
- loongson-community/nixpkgs 的 chromium 补丁目录目前没有这组 AOSC 龙芯补丁；它若采纳，需要同时引入
  `0014` 系列或至少本补丁并在补丁列表里接线（见下节）。

## 6. 预期影响与回退（Impact / Rollback）

- 影响：所有使用「AOSC 龙芯补丁集」或其它带 `0014` 的 Chromium 移植版的发行版/用户；修好后沙箱子进程不再
  因 `mmap` 被 SIGSYS 杀死，带沙箱启动可用。对 x86/ARM/MIPS/RISC-V 等其它架构零影响。
- 风险：极低。唯一变化是 `IsMmap` 在 LoongArch 上返回 `true`，这与 `IsAllowedAddressSpaceAccess` 的
  既有策略一致；若某下游有意把 `mmap` 当未知调用拒绝，它应显式改策略而不是依赖该遗漏。
- 回退：删除 `|| defined(__loongarch__)` 一行即可（行为回到「LoongArch 沙箱内 mmap 被 SIGSYS」）。

## 7. 上游提交位置与方式（只读查证，2026-12-13）

### 7.1 AOSC OS：`AOSC-Dev/aosc-os-abbs`（首选）

- 包目录：`app-web/chromium/`；补丁目录：`app-web/chromium/autobuild/patches/`。
- 命名/编号：`NNNN-<来源>-<领域>-<描述>.patch[.loongarch64]`，例如 `0013-AOSCOS-third_party-swiftshader-add-LoongArch-support.patch.loongarch64`、
  `0014-AOSCOS-sandbox-add-LoongArch-support.patch.loongarch64`；当前龙芯补丁到 `0022`。
  `.loongarch64` 后缀表示只在 LoongArch64 构建时应用。
- 建议新增：`0023-AOSCOS-sandbox-add-mmap-to-LoongArch-syscall-set.patch.loongarch64`
  （内容为 `git format-patch` 风格，含 From/Subject/Link/Signed-off-by；基于 `app-web/chromium/spec` 当前 `VER`
  的源码 rebase，148.0.7778.180；`0014` 已在该版本中，补丁上下文按函数定位）。
- 提交方式：GitHub PR 到 `AOSC-Dev/aosc-os-abbs`（该仓库用 GitHub PR/issue 流程，不是邮件列表）；PR 描述附：
  版本、复现步骤（非 root 不带 `--no-sandbox`）、SIGSYS/`syscall nr=0xde` 证据、验证结果、回退方式；
  若维护者要求先讨论，先开 issue 再 PR。目标分支按仓库当前稳定分支/维护者指引（`stable` 或 `devel`）。
- 注意：AOSC 的 spec 版本是 148，提交前必须在 148 源码上重新生成补丁并至少编译通过；不要假定 158 的
  行号/上下文可直接套用。

### 7.2 loongson-community/nixpkgs（暂不作为提交目标）

- 仓库：`loongson-community/nixpkgs`（我们的子 flake 用它的 `loong-master` 分支，锁在 09ecd413）；Chromium 包目录：
  `pkgs/applications/networking/browsers/chromium/`，补丁目录：`pkgs/applications/networking/browsers/chromium/patches/`。
- 现状（2026-12-13 只读核对）：该目录共 19 支补丁，全部是 nixpkgs 风格的版本补丁，**没有任何 loongarch/AOSC
  补丁**；`common.nix`/`browser.nix` 也不引用 AOSC 补丁集。AOSC 的 0013–0021 是本仓库子 flake 自己叠上去的，
  该 fork 不携带 AOSC 的龙芯补丁集；因此这里**没有现成的落点**直接补这一行。
- 结论：**暂不作为提交目标**。若以后该 fork 愿意支持，可开 GitHub issue 建议「采用 AOSC 的龙芯补丁集
  （0013–0021）」；在它带上 0014 之前，单独给一行 mmap 补丁没有意义。真正该提的是 AOSC（7.1）。

### 7.3 Chromium 上游（Gerrit）

- 源码：`sandbox/linux/seccomp-bpf-helpers/syscall_sets.cc`。这类架构缺项**先建 crbug issue**（附 strace/dmesg、
  崩溃栈与反汇编证据）；维护者认可后再走 `chromium-review.googlesource.com`（Gerrit CL，不是 GitHub PR），
  需要 Google 账号与 CLA；CL 描述里写 `Bug:` 与复现、验证、回退。
- **可核证据（2026-12-13 只读取源）**：Chromium `main` 的
  `sandbox/linux/seccomp-bpf-helpers/syscall_sets.cc` 里 `__loongarch__` 出现 **0 次**（`IsMmap` 的架构条件
  仍只有 `__i386__ || __x86_64__ || __mips__ || __aarch64__`）；AOSC 稳定分支的 `0014` 补丁里 `IsMmap`
  出现 **0 次**。关键词检索（Chromium/OpenEuler 等）只作为补充，结论以上述取源计数为准。
- 入口：问题跟踪已迁到 `issues.chromium.org`（先建 issue，附 strace/dmesg、崩溃栈与反汇编证据）；
  维护者认可后再走 `chromium-review.googlesource.com` 的 Gerrit CL（需 Google 账号与 CLA，不是 GitHub PR）。
  上游历史上接收过 LoongArch 补丁，但沙箱代码有 OWNERS 审查、需要复现/测试证据；即使上游接收，
  AOSC/下游补丁集仍需自行 backport 到 148/158 分支。

### 7.4 提交前检查清单

- [ ] 在 AOSC 当前 `app-web/chromium` 版本（148.0.7778.180）上 rebase 并编译通过；
- [ ] 非 root、不带 `--no-sandbox` 的 headless 运行验证（含 `--disable-seccomp-filter-sandbox` 对照）；
- [ ] PR/issue 附版本、复现步骤、SIGSYS 证据、补丁 diff、验证日志、回退说明；
- [ ] 不包含任何本仓库的卡号、内部路径、账号或凭证；用中性的示例路径；
- [ ] 明确补丁来源与 DCO/Signed-off-by 要求（AOSC 用 Signed-off-by；Chromium 用 CLA）。
