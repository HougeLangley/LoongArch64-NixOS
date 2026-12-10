# la_ow_syscall —— 龙芯"旧世界"ABI 的系统调用兼容内核模块（AOSC-Dev/la_ow_syscall）
#
# 背景（docs/11）：腾讯 QQ / 微信、金山 WPS 的官方龙芯包都是"旧世界" ABI 构建，新世界内核缺几组旧世界
# 系统调用语义；AOSC-OS 的 liblol 方案 = 本内核模块（内核空间）+ 补丁 glibc（用户空间，见 ../liblol）。
# 加载由 modules/kernel.nix 配置（boot.extraModulePackages + boot.kernelModules，Human 2026-11-30 批准，#34 落地）。
# 要求内核 CONFIG_KPROBES=y、CONFIG_KALLSYMS=y（本机 7.3.6 两者都开，实取）。
{
  lib,
  stdenv,
  fetchFromGitHub,
  kernel,
}:

stdenv.mkDerivation {
  pname = "la_ow_syscall";
  version = "0.1.1-unstable-2026-03-09";

  src = fetchFromGitHub {
    owner = "AOSC-Dev";
    repo = "la_ow_syscall";
    # master @ 2026-03-09（最后推送），VERSION 文件为 0.1.1
    rev = "492c16dc5f6d2a8606b25077086a42cb4b0347ea";
    hash = "sha256-dRlldPqASoNOTzp+6gl0U3GXN+YmIDpQ+sVYKW53G3A=";
  };

  nativeBuildInputs = kernel.moduleBuildDependencies; # 新版 nixpkgs 的名字（旧版叫 moduleBuildInputs）

  # #83：内核换成 full-LTO 之后，.o 都是 LLVM 位码，上游 Kbuild 里「用 objdump 看 feat_test.o 的符号表来
  # 探测内核特性」这一步会报 "The file was not recognized as a valid object file"；让这个探测对象单独不做 LTO
  patches = [ ./0001-build-feat_test-probe-without-LTO.patch ];

  # 不用 kernel.makeFlags：那是通用构建器配合 O= 构建目录用的，拼进自定义 make 会报 "empty variable name"
  KDIR = "${kernel.dev}/lib/modules/${kernel.modDirVersion}/build";

  enableParallelBuilding = true;

  # kernel.commonMakeFlags：内核自己那组工具链参数 + cmd_sign=kmodigest（nixpkgs 用它替代 sign-file，做确定性的
  # 模块签名并生成 <模块>.ko.cer；不需要内核构建时的签名密钥，对树外模块同样适用）
  commonMakeFlags = kernel.commonMakeFlags;

  buildPhase = ''
    runHook preBuild
    # 标准的树外模块构建方式：进内核构建目录、把本目录作为 M= 传入
    make -C "$KDIR" "M=$PWD" $commonMakeFlags "-j$NIX_BUILD_CORES" modules
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    # 用 kbuild 的 modules_install：经 cmd_sign=kmodigest 签名并写出 la_ow_syscall.ko.cer。
    # NixOS 的模块聚合器（kmod/aggregator.nix）要求每个树外模块旁有 <模块>.ko.cer，装配 linux-<ver>-modules
    # 时 cat 它们拼成 modules.cer；缺了会报 "cat: extra/la_ow_syscall.ko.cer: No such file"（#34 首轮实测）。
    # 不能不带 commonMakeFlags 直接 make：那会走内核自带的 sign-file，而 kernel.dev 里没有签名密钥（二轮实测）。
    export INSTALL_MOD_PATH="$out"
    make -C "$KDIR" "M=$PWD" $commonMakeFlags modules_install
    # 内核 CONFIG_MODULE_COMPRESS=y 时装出来的可能是 .ko.xz 与同名 .cer；聚合器按 "X.ko.cer" 找，统一成这个名字
    for cer in "$out"/lib/modules/"${kernel.modDirVersion}"/extra/*.cer; do
      base="''${cer%%.ko*}.ko.cer"
      [ "$cer" = "$base" ] || cp "$cer" "$base"
    done
    runHook postInstall
  '';

  meta = {
    description = "Linux kernel module for compatibility with LoongArch's old-world ABI";
    homepage = "https://github.com/AOSC-Dev/la_ow_syscall";
    license = lib.licenses.gpl2Only;
    platforms = [ "loongarch64-linux" ];
  };
}
