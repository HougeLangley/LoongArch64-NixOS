# linux 跟随 kernel.org stable 的最新补丁版（#62 自动更新管线的演示包；输出名 linux-kernel-org / linuxPackages-kernel-org）
#
# 为什么需要它：loong-master 的 nixpkgs 里 linuxPackages_latest 来自自动生成的 kernels-org.json，更新有滞后
# （2026-12-02 实测：kernel.org stable 当时 7.3.7，nixpkgs 仍钉 7.3.6；2026-12-10 已到 7.3.8）。
# 本包用 argsOverride 把 mainline.nix 的版本/源码换成 kernel.org 当前 stable，其余（补丁集、构建脚本、
# 龙芯相关配置）全部沿用 nixpkgs 的 7.3 分支表达式——"更新 = 改版本号 + 源码哈希"，补丁集适用性由构建验证。
#
# 版本与哈希由 nixos/cache-node/check-updates.sh 巡检、人工放行后改这里（内核属于高风险包类，默认不自动构建，
# 见 docs/14）。哈希来源：https://cdn.kernel.org/pub/linux/kernel/v7.x/sha256sums.asc（GPG 签名的清单）。
#
# #83（2026-12-10）：内核优化升级——clang-23 全量构建 + full-LTO + RT 功能：
#   1. stdenv 换成「全 LLVM 工具链」：CC=clang 23.1.5、LD=ld.lld、AR/NM/OBJCOPY/STRIP=llvm-*。
#      必须用带 LLVM binutils 的 stdenv（clangUseLLVM），不能用 llvmPackages_23.stdenv：
#      后者的 ld 是 GNU bfd，内核 7.3.8 的 arch/Kconfig 里 HAS_LTO_CLANG 要求
#      `CC_IS_CLANG && LD_IS_LLD && AS_IS_LLVM` 且 AR/NM 是 llvm 版，任一不满足时 LTO_CLANG_FULL
#      这个答案会被 Kconfig 静默丢弃（构建日志里只有一行 `warning: unused option: LTO_CLANG_FULL`，
#      产物 .config 是 CONFIG_LTO_NONE=y——2026-12-10 首次构建实测踩中，编译 2 小时后才发现）。
#      nixpkgs 的 common-flags.nix 按 stdenv.cc 取工具；generic.nix 在 stdenv.cc.bintools.isLLVM 时
#      强制校验 CONFIG_LD_IS_LLD=y，等于给这个坑加了道闸。
#   2. CONFIG_LTO_CLANG_FULL=y：LoongArch 在 7.3.8 的 arch/loongarch/Kconfig 已 select
#      ARCH_SUPPORTS_LTO_CLANG(_THIN)（实测），full-LTO 条件见上一点。
#   3. CONFIG_PREEMPT_RT=y：RT 自 6.12 起在主线（kernel/Kconfig.preempt），依赖 EXPERT 且 LoongArch
#      select 了 ARCH_SUPPORTS_RT（实测），所以同时打开 EXPERT。
# 验收以产物 .config 为准（不看配方写了什么）：CONFIG_CC_IS_CLANG / LD_IS_LLD / LTO_CLANG_FULL /
# PREEMPT_RT 四项都必须是 =y，核验脚本见 docs/19。
# 注意：full-LTO 下树外模块 la_ow_syscall 的特性探测要单独补丁（nixos/packages/la-ow-syscall/0001-*.patch），见 docs/19 §19.7.2。
# 回滚：systemd-boot 菜单保留最近代次（timeout 5），选回 gcc/7.3.7 的上一代即可。
{
  lib,
  pkgs,
  linuxPackages_latest,
  fetchurl,
}:

let
  version = "7.3.8";

  # 全 LLVM 工具链的 stdenv（clang + lld + llvm binutils）。llvmPackages_23.stdenv 只是「clang + GNU bfd」，
  # 开不了 LTO，原因见文件头第 1 点。libc++/compiler-rt 等运行库对内核无影响（内核编译不带 libc）。
  # 注意：llvmPackages_23.clangUseLLVM 自带的 bintools 取自 bootBintools（本 nixpkgs 里是 GNU binutils，
  # 2026-12-10 实测 stdenv.cc.bintools.isLLVM=false、LD 仍是 bfd），所以要显式换成本套 LLVM 自己的 bintools。
  llvm = pkgs.llvmPackages_23;
  clangLld = llvm.clangUseLLVM.override { bintools = llvm.bintools; };
  clangLldStdenv = pkgs.overrideCC pkgs.stdenv clangLld;
in
linuxPackages_latest.kernel.override {
  # clang-23 全量构建（#83）
  stdenv = clangLldStdenv;

  # full-LTO + RT（#83）。EXPERT 已由 nixpkgs 的 common-config.nix 以 "option yes" 开启
  # （generate-config.pl 不接受把 EXPERT 当普通 config 行写，故这里不重复设置）。
  # 注意：nixpkgs 的 extraConfig 是「答案文件」格式（NAME ANSWER），不是 Kconfig 的 CONFIG_...=y 格式
  # （generate-config.pl 逐行解析 "NAME ANSWER"，写成 CONFIG_ 行会报 invalid config line）。
  # 条件不满足的答案不会报错，只在构建日志里留一行 "warning: unused option: NAME"。
  #
  # 为什么关掉函数级 ftrace（2026-12-10 实测的硬约束，二选一）：
  #   arch/Kconfig 的 HAS_LTO_CLANG 有 `depends on !FTRACE_MCOUNT_USE_RECORDMCOUNT`；而
  #   kernel/trace/Kconfig 的 FTRACE_MCOUNT_USE_RECORDMCOUNT 在 DYNAMIC_FTRACE=y 且本架构没有
  #   objtool/fentry 替代机制时自动为 y。LoongArch 7.3.8 只 select 了 HAVE_C_RECORDMCOUNT
  #   （arch/loongarch/Kconfig:136），所以只要开着 DYNAMIC_FTRACE，LTO 就选不上（第二轮提问只剩
  #   "None" 一个选项）。recordmcount 处理不了 LTO 的 bitcode 目标文件，这是上游的硬限制。
  #   代价：内核函数级跟踪器（function / function_graph / irqsoff 等）不可用；kprobes、tracepoint
  #   事件、perf 采样、eBPF 追踪不受影响（la_ow_syscall 依赖的 KPROBES 仍在）。
  #   nixpkgs 的 common-config.nix 默认把 FUNCTION_TRACER / SCHED_TRACER / STACK_TRACER 设为 yes，
  #   而后两者会 `select FUNCTION_TRACER`（kernel/trace/Kconfig），所以三个都要显式答 n 才关得掉。
  #   要换回 ftrace：删掉下面几行 n 并把 LTO_CLANG_FULL 改回默认（即回到无 LTO 构建）。
  extraConfig = ''
    PREEMPT_RT y
    LTO_CLANG_FULL y
    FUNCTION_TRACER n
    DYNAMIC_FTRACE n
    FUNCTION_GRAPH_TRACER n
    SCHED_TRACER n
    STACK_TRACER n
  '';

  # 7.3.8 在龙芯上做 full-LTO 时的一个链接期硬错误（2026-12-10 实测，详见补丁文件头）：
  # kernel/sys_ni.c 用模块级内联汇编给每个系统调用生成 `.weak sys_xxx / .set sys_xxx, sys_ni_syscall`
  # 兜底别名；full-LTO 把所有内建目标文件并进同一个代码生成单元后，链接器的集成汇编器会看到同一个
  # 符号既是代码生成的全局定义（真正的系统调用）又是汇编里的弱别名，报 20+ 个
  # `ld: error: <unknown>:0: sys_capget changed binding to STB_GLOBAL` 并中止在 `LD vmlinux.o`。
  # x86/arm64/riscv 不受影响（它们的 COND_SYSCALL 是 C 语言的弱函数，不是内联汇编）。
  # 修法：让 sys_ni.o 这一个文件不做 LTO（它的弱别名留在独立的目标文件里，由常规的强弱符号解析处理）。
  kernelPatches = [
    {
      name = "loongarch-lto-build-sys_ni.o-without-LTO";
      patch = ../../patches/kernel/0001-loongarch-lto-build-sys_ni.o-without-LTO.patch;
    }
  ];

  argsOverride = {
    inherit version;
    modDirVersion = version;
    src = fetchurl {
      url = "mirror://kernel/linux/kernel/v7.x/linux-${version}.tar.xz";
      # sha256sums.asc: 92e118f37ec9971bb20f91144cc5907fac4af7899f60109681ce2462e0e22eec
      sha256 = "sha256-kuEY837JlxuyD5EUTMWQf6xK94mfYBCWgc4kYuDiLuw=";
    };
  };
}
