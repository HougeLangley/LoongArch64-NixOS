# LibreOffice（无 Java、关 Skia）—— 龙芯 loongarch64 构建（#51）
#
# 背景（docs/07 §16、docs/11 §8）：Human 2026-12-01 拍板弃用 WPS 365（新建文档卡死，根因二未解）改用 LibreOffice。
# nixpkgs loong-master 自带 LibreOffice 26.8.3.1，表达式已有 `withJava ? true`；默认求值在龙芯上直接失败
# （openjdk 没有 loongarch64），因此这里 withJava=false。Skia 图形后端按观澜的调研（docs/11 §8.4）关闭：
# Skia 构建假定 clang，nixpkgs 龙芯 stdenv 是 GCC；关掉后走默认的 Cairo/Gen 后端。
# AOSC 的参考配方（aosc-os-abbs app-productivity/libreoffice，26.8.1.1）在龙芯上的要点里，
# 实测（docs/07 §16）：本体在 8 核满载下于 sd/source/ui/func/fuarea.cxx 触发 GCC 16.2 内部错误（段错误），
# 改 `--cores 4` 降并行度后通过；nixpkgs 的 doCheck=true 会在构建期跑完整套 C++ 单元测试（unitcheck，数小时），
# 这是本体阶段耗时的大头，不是卡死。
# NOLTO 只针对 MIPS loongson3（loongarch64 照常 LTO）、-fPIC 与 LO_CLANG_CC=gcc 都是针对 Skia/clang 的绕行，
# 关掉 Skia 后不再需要；Firebird la64 补丁只影响 Base 的 Firebird 驱动，nixpkgs 表达式默认不启用。
{
  libreoffice,
  libreoffice-unwrapped,
  libmwaw,
  clangStdenv,
}:

libreoffice.override {
  unwrapped = (libreoffice-unwrapped.override {
    withJava = false;
    # libmwaw 0.3.23 的 Canvas5Image.cxx 在龙芯上触发 GCC 16.2 编译器内部错误（段错误，#51 实测）；
    # 与 telegram-desktop 同类（docs/07 §12.4），只给这一个依赖换 clang stdenv（clang 21.1.8，libstdc++ ABI 兼容）
    libmwaw = libmwaw.override { stdenv = clangStdenv; };
  }).overrideAttrs (old: {
    configureFlags = (old.configureFlags or [ ]) ++ [ "--enable-skia=no" ];
  });
}
