# libLoL（LoongArch on LoongArch）用户空间部分 —— 龙芯"旧世界"ABI 兼容运行时
#
# 背景（docs/11）：腾讯 QQ / 微信、金山 WPS 的官方龙芯包是"旧世界"ABI（引用 GLIBC_2.27/2.28 等旧符号版本、
# 解释器 /lib64/ld.so.1），nixpkgs/上游 glibc 的 loongarch64 是"新世界"（只有 GLIBC_2.36）。
# AOSC-OS 的 liblol = 内核模块 la_ow_syscall（见 ../la-ow-syscall）+ 本包：一套带旧符号版本的"预加载"库
# （重映射过的 libc / libstdc++ 等 + 兼容加载器）。旧世界程序经它启动就能解析到旧符号版本。
#
# 做法：直接重打包 AOSC 发布的 Debian 版预编译产物（1.2 MB，loongarch64 新世界二进制）。
# 源码构建（要编一份补丁 glibc + 打过补丁的 patchelf）是后续工作，见 docs/11。
# 旧世界程序在 NixOS 上的启动方式：三个重打包包在 installCheck 阶段把每个可执行文件的解释器改成
# $out/preload/ld.so.1、并把 $out/preload 放到 RUNPATH 最前（而不是靠 /lib64/ld.so.1 这个 NixOS 上不存在的路径）。
{
  lib,
  stdenvNoCC,
  fetchurl,
  dpkg,
  autoPatchelfHook,
  stdenv,
}:

let
  # AOSC-Dev/liblol debian/v0.1.11-1（2026-10 发布页唯一带 loong64 产物的版本）
  version = "0.1.11";
  src = fetchurl {
    url = "https://github.com/AOSC-Dev/liblol/releases/download/debian/v0.1.11-1/liblol_${version}-1_loong64.deb";
    hash = "sha256-eMGmOe0HBPozMqa+Do4cYeSDZ7QLR+PgphucCFEGG/U=";
  };
  # 与预加载库同源的 GCC 运行时（AOSC 的 gcc-runtime-16，基于同一份 AOSC glibc 构建）。
  # 为什么不能直接用 nixpkgs 的 libstdc++（#47 教训）：nixpkgs 的 libstdc++/libgcc_s 自带 RUNPATH 指向
  # glibc-2.44 的 ld-linux-loongarch-lp64d.so.1，被装进旧世界进程后形成"两个加载器"，多线程程序
  # （WPS 的 ksolaunch / wpscloudsvr / wpsoffice）在新线程启动时于 libc 里空指针解引用（SIGSEGV 0x3d8/0x71）。
  # AOSC 版没有 RUNPATH，其 NEEDED ld-linux-loongarch-lp64d.so.1 会解析到 $out/preload 自带的同名加载器。
  gccRuntime = fetchurl {
    url = "https://repo.aosc.io/debs/pool/stable/main/g/gcc-runtime-16_16.2.0-0_loongarch64.deb";
    hash = "sha256-KyFliqe/He9OZfOZxwV2I6Lm66L1MYGdhrJXoRjGWKM=";
  };
in
stdenvNoCC.mkDerivation {
  pname = "liblol";
  inherit version;

  inherit src;
  # 这些库本身是新世界二进制（只引用 GLIBC_2.36），按常规 autoPatchelf 处理即可
  nativeBuildInputs = [
    dpkg
    autoPatchelfHook
  ];
  # 作为派生器属性进入沙箱输入（不能放进 nativeBuildInputs：stdenv 会把非目录文件当 hook 去 source）
  inherit gccRuntime;
  buildInputs = [ (lib.getLib stdenv.cc.cc) ]; # autoPatchelf 兜底用
  unpackCmd = "dpkg -x $src .";
  sourceRoot = ".";
  dontBuild = true;

  installPhase = ''
    runHook preInstall
    mkdir -p $out/preload
    cp -a usr/lib/loongarch64-debian-linux-gnuow/preload/. $out/preload/
    # deb 里的 libstdc++.so.6 是指向系统目录的悬空链接；改用同源的 AOSC gcc-runtime-16（见上）
    dpkg -x ${gccRuntime} gccrt
    GRT=$(dirname "$(find gccrt -name 'libstdc++.so.6.0.*' | head -1)")
    rm -f $out/preload/libstdc++.so.6 $out/preload/libgcc_s.so.1
    cp -L $GRT/libstdc++.so.6.0.36 $out/preload/libstdc++.so.6 # deb 里没有 .so.6 链接，直接用带版本号的实文件
    cp -L $GRT/libgcc_s.so.1 $out/preload/libgcc_s.so.1
    cp -a usr/share/doc/liblol $out/share/doc/ 2>/dev/null || true
    runHook postInstall
  '';

  meta = {
    description = "libLoL (LoongArch on LoongArch) user-space old-world ABI compatibility runtime (prebuilt)";
    homepage = "https://github.com/AOSC-Dev/liblol";
    license = lib.licenses.lgpl21Plus; # 衍生自 glibc
    platforms = [ "loongarch64-linux" ];
    sourceProvenance = with lib.sourceTypes; [ binaryNativeCode ];
  };
}
