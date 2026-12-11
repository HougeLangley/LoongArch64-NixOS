# 19. 内核 7.3.8 优化升级：clang-23 + full-LTO + PREEMPT_RT

> 读者：需要复现或继续维护龙芯台式机内核构建的人。本文所有结论都有命令输出或源码行号作证。
> 状态（2026-12-11 00:35）：**已上线——台式机运行在 7.3.8（clang-23 + full-LTO + PREEMPT_RT）上，GNOME 与微信/QQ 正常，回滚启动项（第 41 代，7.3.7）实测可启动。同口径对照显示它的 CPU 吞吐比 7.3.7 低 7–9%（延迟明显更好）；Human 知情后决定保留实时内核（§19.7.6）。**构建、验证、部署的完整记录见 §19.7；八个坑见 §19.3。
>
> 本文在 2026-12-10 13:50 做过一次重要更正：之前写的「full-LTO 已开启」不成立，原因与修法见 §19.3 的踩坑 3–5。

## 19.1 目标（Human 2026-12-10 指令）

「内核要开始进行优化，编译打包全面采用 clang-23，即最新版本构建，采用 full-lto 并加入 rt 功能打包，最终更新我的龙芯台式机，完成本轮次。」

拆成可验收的条件：

1. 内核升级到 **7.3.8**（kernel.org stable）。
2. 全量用 **clang-23** 构建（CC=clang 23.1.5、LD=ld.lld、AR/NM/OBJCOPY/STRIP 用 llvm 版）。
3. **full-LTO**（`CONFIG_LTO_CLANG_FULL`）。
4. **RT**（`CONFIG_PREEMPT_RT`，自 6.12 起在主线，无需额外补丁）。
5. 构建验证 + 台式机 `nixos-rebuild` 更新 + 服务/体验验证 + 回滚路径。

「clang-23」的范围本文按原话理解为**内核及其模块**（含树外的 la_ow_syscall 模块，它和内核用同一组工具链参数）。把整机所有软件包都换成 clang 编译是另一件大工程（要在 stdenv 层面替换并重建上千个包），不在本轮。

## 19.2 可行性核查（读 7.3.8 源码实测）

| 条件 | 结果 | 证据 |
|---|---|---|
| kernel.org 7.3.8 存在 | ✅ | `sha256sums.asc`：`92e118f37ec9971bb20f91144cc5907fac4af7899f60109681ce2462e0e22eec` |
| LoongArch 支持 clang LTO | ✅ | `arch/loongarch/Kconfig:67-68` `select ARCH_SUPPORTS_LTO_CLANG` + `_THIN` |
| LoongArch 支持 RT | ✅ | `arch/loongarch/Kconfig:73` `select ARCH_SUPPORTS_RT` |
| 内核有 PREEMPT_RT 选项 | ✅ | `kernel/Kconfig.preempt:92` `config PREEMPT_RT`（依赖 `EXPERT && ARCH_SUPPORTS_RT`） |
| 内核有 full-LTO 选项 | ✅ | `arch/Kconfig:850` `config LTO_CLANG_FULL`（依赖 `HAS_LTO_CLANG`） |
| `HAS_LTO_CLANG` 的全部前提 | ⚠️ 有两个坑 | `arch/Kconfig:823-829`：`CC_IS_CLANG && LD_IS_LLD && AS_IS_LLVM`、AR/NM 是 llvm 版、`ARCH_SUPPORTS_LTO_CLANG`、`!FTRACE_MCOUNT_USE_RECORDMCOUNT`、`!GCOV_KERNEL` |
| nixpkgs 支持 clang 内核 | ✅ | `pkgs/os-specific/linux/kernel/common-flags.nix` 按 `stdenv.cc` 取 CC/LD/AR/NM；`generic.nix:223-233` 在 `stdenv.cc.isClang` / `stdenv.cc.bintools.isLLVM` 时分别校验 `CONFIG_CC_IS_CLANG=y` / `CONFIG_LD_IS_LLD=y` |
| nixpkgs 有 clang-23 | ✅ | `pkgs.llvmPackages_23` = clang **23.1.5**（本机 `nix eval` 实测） |

## 19.3 配方（`nixos/packages/linux-kernel-org/default.nix`）

```nix
let
  llvm = pkgs.llvmPackages_23;
  clangLld = llvm.clangUseLLVM.override { bintools = llvm.bintools; };   # clang + ld.lld + llvm-ar/nm
  clangLldStdenv = pkgs.overrideCC pkgs.stdenv clangLld;
in
linuxPackages_latest.kernel.override {
  stdenv = clangLldStdenv;                 # clang-23 全量构建
  extraConfig = ''
    PREEMPT_RT y                           # RT（答案文件格式，见踩坑 2）
    LTO_CLANG_FULL y                       # full-LTO
    FUNCTION_TRACER n                      # 与 LTO 互斥，见踩坑 4
    DYNAMIC_FTRACE n
    FUNCTION_GRAPH_TRACER n
    SCHED_TRACER n
    STACK_TRACER n
  '';
  argsOverride = {                         # 版本/源码跟随 kernel.org stable
    version = "7.3.8";
    modDirVersion = "7.3.8";
    src = fetchurl { url = "mirror://kernel/linux/kernel/v7.x/linux-7.3.8.tar.xz";
                     sha256 = "sha256-kuEY837JlxuyD5EUTMWQf6xK94mfYBCWgc4kYuDiLuw="; };
  };
}
```

`nixos/flake.nix` 的实例化要把 `pkgs` 传进去：
`linux-kernel-org = import ./packages/linux-kernel-org { inherit (pkgs) lib linuxPackages_latest fetchurl pkgs; }`

### 复现时会遇到的八个坑（都是 2026-12-10 实测）

1. **`CONFIG_EXPERT=y` 不能作为普通配置行写**：nixpkgs 的 `common-config.nix` 已经用 `EXPERT = option yes` 开启，写成 config 行会报 `invalid config line: CONFIG_EXPERT=y`。
2. **`extraConfig` 是「答案文件」格式**：每行 `NAME ANSWER`（如 `PREEMPT_RT y`），不是 Kconfig 的 `CONFIG_…=y`；写成 `CONFIG_PREEMPT_RT=y` 会报 `invalid config line`。
3. **`llvmPackages_23.stdenv` 开不了 LTO——它的链接器是 GNU bfd**。实测该 stdenv 给内核的参数是 `LD=/nix/store/…-binutils-2.46/bin/ld`，产物配置里没有 `CONFIG_LD_IS_LLD`。而 `clangUseLLVM` 直接拿来也不行：它自带的 bintools 取自 `bootBintools`（本 nixpkgs 里是 GNU binutils，实测 `stdenv.cc.bintools.isLLVM = false`），所以要像上面那样显式换成 `llvm.bintools`。换完后实测 `LD=/nix/store/…-llvm-binutils-23.1.5/bin/ld`、`CONFIG_LD_IS_LLD=y`、`CONFIG_LLD_VERSION=230105`。
4. **LoongArch 上「函数级 ftrace」和 LTO 互斥**。`HAS_LTO_CLANG` 有 `depends on !FTRACE_MCOUNT_USE_RECORDMCOUNT`；`kernel/trace/Kconfig:907-912` 里 `FTRACE_MCOUNT_USE_RECORDMCOUNT` 在 `DYNAMIC_FTRACE=y` 且没有 objtool/fentry 替代机制时自动为 y；LoongArch 7.3.8 只 select 了 `HAVE_C_RECORDMCOUNT`（`arch/loongarch/Kconfig:136`）。所以只要开着 `DYNAMIC_FTRACE`，Kconfig 提问时 LTO 那一题只剩「None」一个选项。nixpkgs 的 `common-config.nix:982-987` 默认把 `FUNCTION_TRACER`、`SCHED_TRACER`、`STACK_TRACER` 设为 yes，而后两者会 `select FUNCTION_TRACER`，因此三个都要显式答 n。
   - 代价：内核函数级跟踪器（function / function_graph / sched / stack 这些 tracer）不可用。
   - 不受影响：kprobes、tracepoint 事件（`EVENT_TRACING`/`TRACING`）、perf 采样、eBPF 追踪（`BPF_SYSCALL`/`BPF_EVENTS`）、`KALLSYMS`。微信/QQ 依赖的 la_ow_syscall 模块只依赖 `KPROBES`。
   - 这个取舍已上报 Human；若 Human 更想要 ftrace，把上面五行 `n` 删掉并去掉 `LTO_CLANG_FULL y` 即回到无 LTO 构建。
5. **不要看配方写了什么，要看产物配置**。nixpkgs 的 `generate-config.pl` 对条件不满足的答案不报错，只在构建日志里留一行 `warning: unused option: NAME`（本架构本来就有四十多行同类警告，很容易被淹没——第一次构建就是这样漏掉的）。核验方法见 §19.6。
6. **full-LTO 在龙芯上会倒在整核链接**（第一次构建 15:49 实测，编译 16131 个单元全过之后）：
   `ld: error: <unknown>:0: sys_capget changed binding to STB_GLOBAL`（一串，20 个后停止），失败在 `LD vmlinux.o`。
   根因：`kernel/sys_ni.c` 用 `COND_SYSCALL()` 给每个系统调用生成兜底别名，龙芯没有 `asm/syscall_wrapper.h`，
   走的是通用写法——模块级内联汇编 `.weak sys_xxx` + `.set sys_xxx, sys_ni_syscall`；同一个 `sys_xxx` 在别处有真正的强定义。
   平时强弱符号并存没问题，但 full-LTO 把所有内建目标文件并进同一个代码生成单元，链接器的集成汇编器就看到同一个符号
   既是代码生成的全局定义又是汇编里的弱别名。核对方法：`llvm-nm` 看 `kernel/sys_ni.o` 位码里 `sys_capget` 是 `W`（弱）、
   `kernel/capability.o` 里是 `T`（强），而被点名的正好都是这种；没被点名的 `sys_getpid` 在 sys_ni.o 里没有弱别名。
   x86 / arm64 / riscv 不受影响（它们的 COND_SYSCALL 是 C 语言的弱函数），所以这是上游在龙芯上没人跑过 full-LTO 留下的坑。
   解法：补丁 `nixos/patches/kernel/0001-loongarch-lto-build-sys_ni.o-without-LTO.patch`，只让 `sys_ni.o` 不做 LTO
   （`CFLAGS_REMOVE_sys_ni.o += $(CC_FLAGS_LTO)`），配方里用 `kernelPatches` 挂上。配置不变。
   第二次构建（16:01 起）带着这个补丁重跑，结果见 §19.7。
7. **树外模块自己的构建脚本可能读不了位码**（系统闭包第一次构建实测）：`la_ow_syscall` 的 `Kbuild` 先编一个探测对象
   `feat_test.o`，再用 `objdump -t` 看符号表；full-LTO 下 `.o` 是位码，objdump 报
   `The file was not recognized as a valid object file`。修法：只给探测对象加 `-fno-lto`
   （`nixos/packages/la-ow-syscall/0001-build-feat_test-probe-without-LTO.patch`）。
8. **「靠内核内部调用某函数来探测它的地址」这类技巧会失效**（真机重启后实测）：`la_ow_syscall` 初始化时注册一个 kprobe，
   指望注册过程中内核内部调用 `kallsyms_lookup_name`、在处理函数里记下地址；LTO 把 `kallsyms_lookup_name` 内联进了调用方，
   探测永远摸不到，模块初始化返回 -EINVAL 且只记调试级日志 → 表现为微信 / QQ 起不来。修法：用模块自带的回退口，
   启动时从 `/proc/kallsyms` 读地址、用模块参数 `kallsyms_lookup_name_addr=` 传入（`nixos/modules/kernel.nix` 里的
   `la-ow-syscall.service`，排在显示管理器之前）。写这个服务时踩了两回同样的坑：给服务加可执行文件要用 NixOS 单元的
   顶层 `path = [ … ]` 选项；写进 `serviceConfig`（无论大小写）都会变成 systemd 自己的 `Path=`（要填目录），结果 `awk` 找不到。

另一个连带的取舍后果（不是坑，但要知道）：龙芯上 ftrace 与 LTO 二选一，关掉 ftrace 之后**依赖 ftrace 的 eBPF 追踪类程序挂不上**
（fentry / fexit / LSM BPF；BPF trampoline 建立在 ftrace 之上）。表现为开机日志里 systemd 记一条
`bpf-restrict-fs: Failed to link 'restrict_filesystems' LSM BPF program: Operation not supported`，
即 `RestrictFileSystems=` 沙箱加固不生效（本机没有服务在用它）；cgroup、socket 等其它 BPF 类型不受影响。

## 19.4 构建环境与本轮经过

- 构建机：**台式机 192.168.50.14**（龙芯 3A6000，8 核，64 GiB 内存）。原定用笔记本 192.168.50.244，它自 10:50 起离线（iwd 漫游扫描后没连回来，16:20 前后自行恢复，期间没有重启），而 full-LTO 链接吃内存，64 GiB 的台式机本来也更合适。
- 优先级：`nice -n 10`。本机的 `nix build` 不经 nix-daemon、直接在调用它的进程树下跑构建，所以 nice 会传到每个编译进程（`ps -o ni` 实测为 10）。并行跑的低优先级任务（dsh 的 cargo 构建）用 `nice -n 19`。
- **15:49 第一次构建在整核链接阶段失败**（见 §19.3 第 6 个坑）：13:52 启动，编译阶段约 1 小时 45 分（16131 个编译单元），
  随后 `LD vmlinux.o`（full-LTO 合并全部位码）跑了约 11 分钟后报错。16:01 带补丁从头重跑；同样请勿重启。
- **12:52 的重启**：台式机在 12:52:39 被重启（journal：`reboot requested from client PID 438229 ('.gnome-session-')`，即桌面会话里发起的重启）。当时已编译约 2 小时的内核构建、dsh 的 cargo 构建和三个看守脚本全部被杀。Nix 的构建目录不跨重启保留，重启后只能从头再来——**构建期间（约 3 小时）请不要重启或关机**。
- 构建入口（在台式机上，tmux 会话 `k83lto`）：
  - 脚本 `/root/k83-run.sh`：先 `nix build -L --keep-failed --no-link --print-out-paths .#linux-kernel-org`（日志 `/root/k83-kernel.log`），成功后自动 `nix build … '.#nixosConfigurations.loongarch64.config.system.build.toplevel'`（日志 `/root/k83-sys.log`）；总日志 `/root/k83-run.log`，结束标记 `K83_EXIT=<rc>`。
  - 工作目录 `/root/nixos-git/nixos`（见 §19.5）。
- 单独构建的内核包和系统闭包里的内核是同一个派生项（`nix eval …config.boot.kernelPackages.kernel.drvPath` 与 `.#linux-kernel-org.drvPath` 相同），所以内核只需编一次。

## 19.5 部署计划

**部署目标与入口（2026-12-10 核实并更正）**

- 台式机当前运行的系统是 `nixos-system-loongarch64-27.05…`（`/nix/var/nix/profiles/system-32-link`，2026-12-04 18:05 切换），对应 flake 的**默认配置 `loongarch64`** = GNOME 桌面 + 国产/重型应用（`nixos/flake.nix` 里 `mkSystem [ gnome.nix heavy-apps.nix ]`）。
- 不要部署 `loongarch64-gnome`：那个变体是 `mkSystem [ gnome.nix ]`，**不含** QQ/微信/LibreOffice/Telegram，切过去等于把这些软件从台式机上拿掉。
- 部署源是 `/root/nixos-git`（仓库 `github.com/HougeLangley/LoongArch64-NixOS` 的克隆，提交 e03527d + 本地身份回填），flake 在 `/root/nixos-git/nixos`。`/root/nixos` 是不含此前返工内容的旧副本，只拿来做过实验，**不能**当部署源。

**步骤**

1. 内核产物配置核验（§19.6 的脚本），记录构建耗时与体积（vmlinuz.efi / vmlinux / modules）。
2. 构建系统闭包 `.#nixosConfigurations.loongarch64.config.system.build.toplevel`。
3. `nix store diff-closures /run/current-system <新闭包>`：确认变化只有内核、la_ow_syscall 模块及其派生项（initrd 等），没有别的包被换掉。
4. 等用户确认时机后 `nixos-rebuild boot --flake .#loongarch64`（用 `boot` 而不是 `switch`：换内核必须重启才生效，`boot` 只把新代次写成下次启动的默认项，不动当前会话），然后重启。
5. 重启后验证：`uname -r`（7.3.8）、`/proc/config.gz` 的 RT/LTO 项、`systemctl is-system-running`、`lsmod | grep la_ow_syscall`、桌面会话与常用应用。
6. 回滚：systemd-boot 启动菜单保留旧代次（超时 5 秒，按键后可选），选回 7.3.7 的上一代即可；进系统后 `nixos-rebuild switch --rollback` 可把默认项改回去。

## 19.6 产物核验脚本（构建完成后在台式机上执行）

```bash
# 内核包的三个输出路径在 /root/k83-kernel.log 末尾（--print-out-paths 各占一行：out / dev / modules）
mapfile -t O < <(grep -E '^/nix/store/.*-linux-7\.3\.8(-dev|-modules)?$' /root/k83-kernel.log | tail -3)
CFG="${O[1]}/lib/modules/7.3.8/build/.config"
for opt in CC_IS_CLANG LD_IS_LLD AS_IS_LLVM LTO LTO_CLANG LTO_CLANG_FULL PREEMPT_RT PREEMPTION \
           FUNCTION_TRACER DYNAMIC_FTRACE FTRACE_MCOUNT_USE_RECORDMCOUNT LTO_NONE KPROBES KALLSYMS; do
  printf '%-36s %s\n' "CONFIG_$opt" "$(grep -E "^(# )?CONFIG_$opt(=| is)" "$CFG" || echo '（配置里没有这一项）')"
done
```

判定标准：`CC_IS_CLANG`、`LD_IS_LLD`、`AS_IS_LLVM`、`LTO`、`LTO_CLANG`、`LTO_CLANG_FULL`、`PREEMPT_RT`、`PREEMPTION`、`KPROBES`、`KALLSYMS` 全部 `=y`；`FUNCTION_TRACER`、`DYNAMIC_FTRACE`、`FTRACE_MCOUNT_USE_RECORDMCOUNT`、`LTO_NONE` 全部「is not set」。

在配置阶段就能先验（不必等编译）：`nix build --no-link --print-out-paths .#linux-kernel-org.configfile` 给出的文件就是最终的 `.config`，约 3 分钟出结果，先用上面的循环核对。

## 19.7 构建与部署结果

### 19.7.1 构建（2026-12-10，台式机 192.168.50.14，nice 10）

| 项 | 结果 |
|---|---|
| 内核构建 | ✅ 第二次构建 16:01:36 → 18:40:44（约 2 小时 39 分）；派生项 `/nix/store/z84v4bf6pahy2a7gb7f2aqi2l5rwsbmc-linux-7.3.8.drv` |
| 阶段耗时 | 编译 16131 个单元约 1 小时 50 分；`LD vmlinux.o`（full-LTO 合并全部位码）约 14 分钟，链接器单线程、常驻内存峰值 19.5GB；模块 LTO 链接 + BTF 约 20 分钟；安装压缩几分钟 |
| 输出 | `…-linux-7.3.8`（34MB：`vmlinuz.efi` 24,269,312 字节、`System.map` 10.9MB）、`…-linux-7.3.8-dev`（594MB：未剥离 `vmlinux` 481MB + 树外模块编译用的头文件树）、`…-linux-7.3.8-modules`（119MB：6142 个 xz 压缩的 .ko） |
| 产物 `.config`（直接读产物） | `CC_IS_CLANG=y`、`LD_IS_LLD=y`、`AS_IS_LLVM=y`、`CC_VERSION_TEXT="clang version 23.1.5"`、`LTO=y`、`LTO_CLANG=y`、`LTO_CLANG_FULL=y`、`LTO_NONE` 未设、`PREEMPT_RT=y`、`PREEMPTION=y`、`PREEMPT_DYNAMIC=y`、`FUNCTION_TRACER` 未设、`KPROBES=y`、`KALLSYMS=y`、`MODVERSIONS=y`、`MODULE_COMPRESS_XZ=y` |
| 版本串 | `vmlinux` 里：`Linux version 7.3.8 (nixbld@localhost) (clang version 23.1.5, LLD 23.1.5) #1-NixOS SMP PREEMPT_RT` |
| 树外模块 `la_ow_syscall` | ✅ 随新内核重编（`vermagic=7.3.8 SMP preempt_rt mod_unload modversions LOONGARCH 64BIT`，编译器 clang 23.1.5）；需补丁 `nixos/packages/la-ow-syscall/0001-build-feat_test-probe-without-LTO.patch`（见 19.7.2） |

第一次构建（13:52 → 15:49）倒在 `LD vmlinux.o`，根因与补丁见 §19.3 第 6 个坑；失败日志留在台式机 `/root/k83-kernel.attempt1-lto-vmlinuxo-failed.log`。

### 19.7.2 第二处 LTO 带来的问题：树外模块的探测对象

系统闭包第一次构建时 `la_ow_syscall`（微信/QQ 依赖的旧世界系统调用兼容模块）失败：

```
objdump: error: 'feat_test.o': The file was not recognized as a valid object file
make: *** [Kbuild:29: feat_test.syms] Error 1
```

它的 `Kbuild` 先把 `feat_test.c` 编成 `feat_test.o`，再用 `$(OBJDUMP) -t` 看符号表来判断内核版本特性；full-LTO 下 `.o` 是 LLVM 位码，objdump 读不了。
补丁 `nixos/packages/la-ow-syscall/0001-build-feat_test-probe-without-LTO.patch`：只给这个探测对象加 `CFLAGS_feat_test.o += -fno-lto`（它不参与模块链接），其余对象照常用 LTO。

### 19.7.3 系统闭包与变化面

- 闭包：`/nix/store/vh7yzzyv2kklfravsvmfddq1a75i6b30-nixos-system-loongarch64-27.05.20261127.6aa9dfb`（18:45:17；`initrd` 26,078,990 字节；闭包 26.07GB，现运行系统 26.09GB）。
- `nix store diff-closures /run/current-system <新闭包>` 全文只有三行（台式机 `/root/k83-diff.txt`）：
  `initrd-linux: 7.3.7 → 7.3.8`、`la_ow_syscall`（重编）、`linux: 7.3.7 → 7.3.8`。桌面、国产应用、其他驱动都不变。

### 19.7.4 启动验证（虚拟机）

用新闭包里的 `vmlinuz.efi` 与 `initrd` 直接启动 `qemu-system-loongarch64 -M virt -cpu la464 -smp 4 -m 2048`（串口日志 `/root/k83-vm-direct.log`）：
内核启动、4 核上线、PCI 枚举、initrd 解包、`Run /init`、systemd 262 在 initrd 里运行，直到「等待根设备 /dev/nvme0n1p2」（虚拟机里没有硬盘，预期行为）。
局限：qemu 的 virt 机器不覆盖真机上的 amdgpu（RX580）、r8168/r8169 网卡、NVMe 在实时内核下的表现，这一层靠真机重启验证，systemd-boot 菜单保留旧代次可回退。

### 19.7.5 真机部署（2026-12-10 20:16–20:35，Human 授权「随时可以重启」）

| 步骤 | 时间 | 结果 |
|---|---|---|
| `nixos-rebuild boot --flake /root/nixos-git/nixos#loongarch64` | 20:16 | ✅ 第 33 代（7.3.8）成为下次默认启动项；运行的仍是第 32 代 |
| 第一次重启 | 20:16:48 → 20:17:55 可登录 | ✅ 进入 `Linux version 7.3.8 … PREEMPT_RT`；GNOME 会话、amdgpu、网卡正常；**但 `la_ow_syscall` 加载失败**（见 §19.3 第 8 个坑） |
| 修复模块加载（`la-ow-syscall.service`）并 `nixos-rebuild switch` | 20:21–20:24 | ✅ `SWITCH_RC=0`（前三次因服务的 PATH 写法以状态码 4 失败，属配置写法问题） |
| 第二次重启 | 20:24:17 → 20:25:07 可登录 | ✅ 模块于 20:24:48 由服务加载成功，显示管理器 20:24:49 启动 |
| 国产应用 | 20:29–20:31 | ✅ 无头启动微信（25 秒时 10 个进程）、QQ（9 个进程），均停在登录二维码界面（`docs/images/83-kernel-7.3.8-rt-{wechat,qq}-login-loongarch64.png`） |

重启后的核对结果（台式机 `/root/k83-evidence/after-reboot2-7.3.8.txt`）：

- `uname -a` = `Linux loongarch64 7.3.8 #1-NixOS SMP PREEMPT_RT`；`/proc/config.gz`：`CC_VERSION_TEXT="clang version 23.1.5"`、`LD_IS_LLD=y`、`LTO_CLANG_FULL=y`、`PREEMPT_RT=y`、`PREEMPT_DYNAMIC=y`。
- `systemctl is-system-running` = running，失败服务 0；显卡 amdgpu（HDMI 连接、renderD128）；网卡 enp2s0 UP；GNOME Wayland 会话在座位上。
- 启动耗时：内核 1.89 s + initrd 2.63 s + 用户空间 14.1 s = 18.6 s；`graphical.target` 用户空间 13.2 s（第一次重启 19.3 s，新代次首启缓存全冷）。旧内核 7.3.7 的单次样本是 11.1 s；各一个样本，差别主要在 `NetworkManager-wait-online` 的网络等待，不在内核部分。
- 内核 err 级日志：与 7.3.7 相同的两条硬件探测报错（i8042、loongson3_cpufreq，旧内核同样失败），无 oops / 调用栈 / 锁死；多出一条 ftrace 取舍带来的 `bpf-restrict-fs` 记录（见上）。
- 配置没有缩水：把 nixpkgs 的基础配置与运行中内核配置逐项比对，**共有选项 0 个取值不同**；差异只有新内核才有的 clang/LTO/RT 选项和主动关掉的函数级跟踪器。
- 实时性实测（22:12，内核已连续运行 107 分钟；`cyclictest -m -S -p 90 -i 1000 -D 20s`，8 个线程各绑一核、间隔 1 毫秒、实时优先级 90；证据 `cyclictest-{idle,load}.txt`）：
  - 空载：各核平均 1 微秒，最大 6–8 微秒。
  - 加压（8 个满载计算线程 + 全盘文件遍历排序，负载 6.3）：各核最大 12–342 微秒（三个核在 240–340 微秒，其余 ≤ 62 微秒）。
  说明实时线程在这种压力下没有被普通任务饿到毫秒级。**没有旧内核（非实时）的同口径数据**，这里只给绝对值，不作快慢对比。
- 基准留档（本机今后对比用，`bench-7.3.8-rt.txt`）：7z 单线程 3791 MIPS、多线程 22811 MIPS。**没有旧内核上的同口径基准**；要给出严谨的快慢对比，需重启回第 32 代跑同一组基准再切回来。
- 已发布到 stable 二进制缓存（20:46）：台式机 `nix copy` 新系统闭包到笔记本 → 笔记本用 stable 密钥签名写入 `/srv/loongarch64nix-cache`（新增 30 条 narinfo）→ rsync 到服务器。外面核对 `…/cache/xz9gwws6….narinfo`（内核）、`w4asssxs…`（模块）、`3xnrxdrb…`（la_ow_syscall）、`ip1fhmln…`（台式机系统顶层）均 HTTP 200 且带 `loongarch64nix-cache-1` 签名。这样配方合并进公开仓库后，夜间发布管线直接命中缓存，不必在笔记本上从头编十几个小时。台式机没有开自动升级，不会被夜间发布切回旧内核。
- 回滚（22:56 更新）：当晚 21:50 前后有人清理了系统代次，第 30–33、37、38 代连同 7.3.7 的旧系统路径一起被删掉了，开机菜单里一度**没有** 7.3.7 的入口。我用「当前配置 + 12-04 的 7.3.7 内核配方」重建了一个回滚启动项（全部命中缓存，33 秒）：现在开机菜单是第 42 代（7.3.8，默认，当前运行）、**第 41 代（7.3.7，同一套用户空间、只换内核）**、第 40、39 代（7.3.8）。重建方法：复制部署树的 `nixos/` 到 `/root/nixos-rollback/nixos`，把 `packages/linux-kernel-org/default.nix`、`modules/kernel.nix`、`packages/la-ow-syscall/default.nix` 换成提交 `e03527d` 的版本（给旧配方加一个 `pkgs,` 参数以兼容当前 flake 的调用），`nixos-rebuild boot`，再用正常部署树 `nixos-rebuild switch` 切回。菜单上限 10 项。

### 19.7.6 新旧内核同口径性能对照（2026-12-11 00:08–00:29，结论：实时内核的吞吐低 7–9%，延迟明显更好）

做法：同一套用户空间（第 41 代 = 当前配置 + 7.3.7 内核配方；第 42 代 = 7.3.8），各启动一次；等系统安静（1 分钟负载 < 1.0），
每项重负载测试前冷却 60 秒（温度 51–56 °C，两边一致）。证据在台式机 `/root/k83-evidence/bench-7.3.7.txt`、`bench-7.3.8.txt`、`bench-preempt-lazy-7.3.8.txt`。

| 项目 | 7.3.7（gcc，非实时） | 7.3.8（clang + LTO + 实时） | 差异 |
|---|---|---|---|
| 7z 单线程 压缩/解压（MIPS）第 1 次 | 4200 / 4194 | 3837 / 3831 | −8.6% |
| 7z 单线程 第 2 次 | 4210 / 4202 | 3842 / 3837 | −8.7% |
| 7z 多线程 压缩/解压 | 3349 / 24840 | 3122 / 22917 | −6.8% / −7.7% |
| 启动：内核 + initrd | 1.73 + 2.46 秒 | 1.91 + 2.65 秒 | +0.4 秒 |
| 启动：到图形界面（用户空间） | 19.1 秒（另一次 12.3 秒） | 16.1 秒（另几次 13.2 / 19.3 秒） | 波动大，无结论 |
| 实时线程调度延迟 `cyclictest`（空载 / 加压最大值） | 未取到 | 6–8 微秒 / 12–342 微秒 | 实时内核有亚毫秒级保证 |
| Electron 43.7.7 的 GPU 进程 | 崩 3 次后退回软件渲染 | 同样崩 3 次 | 与内核无关 |
| `preempt=lazy`（实时内核放宽抢占点，一次性启动参数） | — | 单线程 3813 / 3809；多线程 3091 / 22958 | 与默认的实时模式一样，救不回吞吐 |

解读：

- **CPU 吞吐上新内核没有变快，而是慢了 7–9%**。两个内核 HZ 都是 250，差异不来自时钟频率；主要成本是实时抢占模型本身（全抢占、中断线程化、更重的锁）。clang + full-LTO 只优化内核自身代码，对应用吞吐没有可测的收益；`preempt=lazy` 也无济于事。
- 换来的是**延迟**：实时线程在满负载下仍有亚毫秒级响应。对「重负载下桌面不拖、音频不出爆音」有利；对编译、压缩这类纯计算任务不利。
- 这与「内核足够快、性能足够好」的目标有张力，取舍要由使用者决定。可选：A. 保持实时内核（低延迟，吞吐 −7–9%）；B. 保留 clang + LTO 构建、去掉 `PREEMPT_RT`（吞吐应回到旧内核水平，放弃亚毫秒级实时性；需重编内核约 2 小时 40 分，且尚未实测）。
- 遗留：没有「clang + LTO、非实时」这一档的数据，所以目前分不清 7–9% 里有多少来自实时模型、多少来自编译器差异（判断上主要来自实时模型）。

**使用者的决定（Human，2026-12-11 00:56，经 PMO 转达）：保留实时内核（选项 A）作为最终形态，不做非实时变体。** 所以 7–9% 的吞吐损失是知情选择的代价；「clang + LTO、非实时」那一档的数据不再需要。

没有做的 / 留给以后的：

- 龙芯上「可打补丁的函数入口」支持，以便在 LTO 内核上重新打开 ftrace（恢复 fentry/fexit/LSM eBPF）。
- 两个树外补丁（`sys_ni.o`、`la_ow_syscall` 的探测对象）尚未反馈上游。

## 19.8 内核升级操作清单（kernel.org 出了新版时照着做）

这一页把上面各节的做法收成一份可以逐项打勾的清单，给第一次接手的人。前提：夜间巡检提示「kernel.org 有比配方新的稳定版」（`nixos/scripts/kernel/check-kernel-update.sh`，见 19.9）。

**先想清楚要不要升。** 同系列的补丁版（7.3.8 → 7.3.9）风险小；换系列（7.3 → 7.4）要重新过一遍补丁适配和启动验证，工作量接近 12-10 那一轮。Human 已定案保留实时内核（clang-23 + full-LTO + PREEMPT_RT），升级不改变这个形态。

1. **改两处**（都在 `nixos/packages/linux-kernel-org/default.nix`）：
   - `version = "7.3.8";`（2026-12-11 时在第 36 行）改成新版本号；
   - `sha256 = "sha256-…";`（第 97 行附近，源码包 `linux-${version}.tar.xz` 的哈希）改成新版源码包的哈希。取哈希：`nix-prefetch-url --type sha256 https://cdn.kernel.org/pub/linux/kernel/v7.x/linux-<新版本>.tar.xz`（要代理时先设 `https_proxy`）；也可以先填一串假哈希，让构建在下载那一步报出正确的值再填回去。
2. **先花三分钟看配置**：`nix build --no-link --print-out-paths .#linux-kernel-org.configfile` 给出最终的 `.config`，用 19.6 的那段循环核对 clang / LTO / 实时各项。配置阶段就过不了，说明新版本的 Kconfig 改了选项名，不用往下走。
3. **确认两个补丁还适用**（新版本可能让它们冲突，冲突会在打补丁阶段直接失败，不会带病编完）：
   - `nixos/patches/kernel/0001-loongarch-lto-build-sys_ni.o-without-LTO.patch`；
   - `nixos/packages/la-ow-syscall/0001-build-feat_test-probe-without-LTO.patch`。
4. **编内核**：上一轮在台式机上编（8 核、64 GiB，`nice 10`，2 小时 39 分；full-LTO 合并全部位码那一步单线程、常驻内存约 19.5 GB）。在台式机上编就先确认没人在用它、三小时内不会有人重启，然后用 `nixos/scripts/kernel/build-chain.sh`（先编内核包，成功后自动编系统闭包；日志 `/root/k83-kernel.log`、`/root/k83-sys.log`）。今后更合适的做法是在笔记本上编、发布到 stable 缓存、台式机只拉取（见 Thread seq 10 的会议意见）。
5. **逐项核验产物**：`nixos/scripts/kernel/verify-build-output.sh` 会在构建一结束就读产物 `.config` 的关键项、体积、模块数，写 `/root/k83-verify.log`；也可以手工按 19.6 核对。判定标准见 19.6。
6. **构建系统闭包并看变化面**：`nix build '.#nixosConfigurations.loongarch64.config.system.build.toplevel'`，然后 `nix store diff-closures /run/current-system <新闭包>`——变化应该只有内核、`la_ow_syscall` 模块及其派生项（initrd 等）；有别的包被换掉就先停下来查原因。
7. **留回滚入口**（在切换之前做）：确认开机菜单里还有当前运行的这一代（`bootctl list | grep NixOS`）；给它加回收保护，免得被垃圾回收或被人清代次清掉——做法同 `nixos/scripts/kernel/protect-rollback-entry.sh`（给当前系统闭包和当前内核各加一个 GC 根；脚本里写的是 12-10 那一代的路径，照着换成当前的）。
8. **试启动**：至少在虚拟机里用新闭包的 `vmlinuz.efi` 与 `initrd` 启动一次（19.7.4 的 qemu 命令，看到 initrd 解包、运行到等根设备为止）；换内核必须真机重启才生效，所以**真机的第一次启动就是试启动**——挑 Human 同意的时间，用 `bootctl set-oneshot nixos-<哈希>.conf` 只启动一次（注意用条目文件名，不是代次号；一次性启动被用掉后默认项自动回到原来那一代）。
9. **登记放行、再切换**（走 `docs/22-deploy-gate.md` 的门槛）：
   ```bash
   G=/root/deploy/deploy-gate.sh
   $G release --closure /nix/store/<新系统闭包> --operator <名字> --note "虚拟机启动到等根设备；真机一次性启动通过" --evidence "/root/k83-evidence/…"
   $G switch --operator <名字> --dry-run     # 核对通过后
   $G switch --operator <名字>               # 换内核用 boot：$G switch --operator <名字> --closure <新系统闭包> -- nixos-rebuild boot --flake /root/nixos-git/nixos#loongarch64
   ```
   换内核时原有命令用 `nixos-rebuild boot`（只把新代次写成下次启动的默认项，不动当前会话），然后重启。
10. **重启后确认**（一样都不能少）：
    - `uname -r` 是新版本；`/proc/version` 里仍是 `clang version 23.1.5, LLD 23.1.5`；`/proc/config.gz` 里 `LTO_CLANG_FULL=y`、`PREEMPT_RT=y`；
    - `systemctl is-system-running` 是 running，失败服务 0；
    - **模块加载**：`bash nixos/scripts/kernel/watch-desktop-state.sh --once` 这一行应以 `la_ow=已加载` 结尾、退出码 0；再 `lsmod | grep la_ow_syscall`、`systemctl status la-ow-syscall.service` 看一眼。12-10 第一次重启就是在这里翻的车（见 19.3 第 8 个坑）：模块靠服务从 `/proc/kallsyms` 取地址再插入，内核一换，那个函数的地址甚至是否存在都可能变；
    - 国产应用能起：`nixos/scripts/kernel/apps-headless-launch-test.sh`（无头启动微信、QQ 各 25 秒，停在登录二维码界面就算通过）；
    - 桌面、显卡、网络正常（`journalctl -b -k -p warning` 里没有新出现的硬件报错；已知的那几条见 19.7.5）。
11. **收尾**：把这一轮的版本、耗时、体积、核验结果补进本文档 19.7；旧内核的回滚代按 19.8.1 的约定处理；新闭包发布到 stable 缓存（19.7.5 的发布步骤）。

### 19.8.1 回滚代的清理约定（只写进文档；2026-12-11 尚未清理任何东西）

- **约定**：新内核连续稳定运行满 7 天——这 7 天里 `watch-desktop-state.sh` 的日志没有出现「告警」行、`systemctl is-system-running` 一直是 running、`la_ow_syscall` 一直已加载、没有从开机菜单选回旧内核——之后由负责人删掉回滚代的回收保护，并做一次垃圾回收。
- **怎么做**：
  1. 确认：`journalctl --list-boots` 里这 7 天每次启动的内核都是新版本；`bootctl list` 里回滚代还在（说明没人靠它救过场）。
  2. 删回收保护：`rm /nix/var/nix/gcroots/k83-rollback-<版本>` 和 `/nix/var/nix/gcroots/k83-rollback-tree-<版本>`（现在的是 `k83-rollback-7.3.7` 与 `k83-rollback-tree-7.3.7`，分别指向 12-10 22:58 那一刻的第 41 代系统闭包 `2xmqvwif…` 和 7.3.7 内核 `srl69xwi…`）。
  3. 回收：走部署门槛的回收子命令，避免和别人的切换撞车——`/root/deploy/deploy-gate.sh gc --operator <名字> -- nix-collect-garbage`。它会回收所有没被引用的路径；旧的开机入口随代次一起被清掉是预期的。之后 `df -h /nix` 看一眼余量。
  4. 把「已于某日清理」记在这里。
- **现状数字（2026-12-11 实测，只读）**：台式机 `/nix` 所在盘 232G，已用 186G（85%），剩 35G。回滚代（第 41 代，7.3.7）与当前系统（第 45 代）不共用的路径共 33 个、自身合计约 1.6 GiB；但其中约 1.4 GiB 是当时那版旧的 DSH 桌面包（第 39–41 代都用它，所以只删回滚代的回收保护未必能释放这部分，要等这几代都清掉），**内核本身相关的只有约 200 MiB**（7.3.7 的模块 139 MiB、内核 33 MiB、initrd 25 MiB）。也就是说清掉回滚代对磁盘余量的直接帮助不大，它的意义在于让开机菜单和系统代次回到正常的新陈代谢。
- **core 保留上限（2026-12-11 配置，同日随第 54 代切换生效）**：台式机的 core 文件此前没有任何保留上限，堆积到 4.1G（清理一次 1.1G 后仍 3.0G），主要来源是微信 OCR 子进程每天成批崩溃。已在 GNOME 桌面模块（`modules/desktop/gnome.nix`）声明 `systemd.coredump.settings.Coredump`（`extraConfig` 选项在 loong-master 已移除，勿再使用）：`MaxUse=2G`——core 总量封顶，约 3G 的存量说明 2G 足够保留最近的崩溃现场；`KeepFree=20G`——系统盘 232G，至少留 20G 空闲，保证系统与 `/nix` 不被 core 挤占。切换后实测（2026-12-11 22:40）：`/etc/systemd/coredump.conf` 为 `KeepFree=20G` / `MaxUse=2G`。只影响台式机（GNOME 变体），笔记本不加载该模块。

## 19.9 内核线的两项自动检查（2026-12-11）

之前这条线有两处没人自动看。现在：

| 检查 | 怎么做 | 谁来做 | 在哪看结果 |
|---|---|---|---|
| kernel.org 有没有比配方新的稳定版 | `nixos/scripts/kernel/check-kernel-update.sh`：取 kernel.org 最新稳定版，与配方里的版本比对。只检查、不下载、不改配方、不升级 | 夜间巡检（笔记本，每天 02:30） | 状态目录的 `kernel-update.json`（随状态页同步到分发服务器）；有新版、取不到时另有一条错误级别的系统日志 |
| 台式机上 `la_ow_syscall` 模块有没有加载 | `nixos/scripts/kernel/watch-desktop-state.sh --once`（原有五项之后多了一项 `la_ow=`；未加载时行首「!! 告警」） | 夜间巡检经 ssh 把看守脚本喂给台式机只读地跑一次，不往台式机装任何东西；台式机上的循环看守也每 5 分钟看一次 | 状态目录的 `desktop-state.json`；未加载、系统状态异常、连不上台式机时有错误级别的系统日志 |

- 巡检脚本 `nixos/cache-node/check-updates.sh` 只在运行时加载 `nixos/scripts/kernel/kernel-line-checks.sh`，检查逻辑在那份文件里（源码副本更新后即生效，不用重新切换）；**巡检脚本自己的改动要经提交、推送、笔记本切换才在生产上生效**。
- 「取不到」永远明说：查不到 kernel.org、连不上台式机、源码副本里还没有这两个脚本，都是一条告警，不会被说成「没有新版」或「正常」。
- 同一次顺手修掉了巡检里两个老问题（都在 `check-updates.sh`）：nvchecker 2.x 的记录文件带一层 `{"version": 2, "data": {…}}` 外壳，以前没解，导致「有变化的包」从来没算对过；一条都没查到、或个别条目没查到（例如 2026-12-11 02:30 那次 `kernel-stable` 因域名解析超时没有结果）以前被当成「没有变化」，现在都发告警并点名。巡检自身的退出码不变（仍是 0），不会让后面的发布停下来。
- 告警怎么看到：`journalctl -t loongarch64nix-check-updates -p err`（笔记本），或看状态页上的两个 JSON 文件。目前告警链路到不了人（当时的结论：webhook 端点待 Human 决定），所以这些告警暂时只落在系统日志和状态页上。
- 自测：`nixos/scripts/kernel/test-check-kernel-update.sh`、`test-watch-desktop-state.sh`、`test-kernel-line-patrol.sh`，都用临时目录和替身，不碰系统、不联网（第一支末尾有一项可选的真实查询，默认不跑）。
