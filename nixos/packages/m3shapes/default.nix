# m3shapes —— Caelestia Shell 依赖的 Material 3 Expressive 形状库（Qt6 QML 模块）
#
# 来源：github:soramanew/m3shapes 的 nix/default.nix（rev 32ad9ce，Apache-2.0），原样 vendor。
# 为什么 vendor 而不是直接引用上游 flake：见 docs/07-caelestia-build.md §2——上游 flake 用
# `systems.flakeExposed` 决定输出平台，在官方 nixpkgs 下没有 loongarch64-linux；
# 把表达式拿进来用本地 pkgs.callPackage 构建，就不受它的 nixpkgs 输入限制。
# 改动：源码从 `./..`（flake 自身目录）改为 fetchFromGitHub 固定 rev + narHash。
{
  lib,
  stdenv,
  cmake,
  ninja,
  qt6,
  fetchFromGitHub,
  debug ? false,
  withExamples ? false,
}:
let
  version = "1.0.0";
in
stdenv.mkDerivation {
  inherit version;
  pname = "m3shapes";

  # 与上游 shell flake 锁定的 rev 一致
  src = fetchFromGitHub {
    owner = "soramanew";
    repo = "m3shapes";
    rev = "32ad9ce328bb77ed349b40a3be10ee9ea610b8ab";
    hash = "sha256-YZelgEZflFNwGutX4/tIzBdbOeghJgE2oDw0uWYGxns=";
  };

  nativeBuildInputs = [
    cmake
    ninja
  ];
  buildInputs = [
    qt6.qtbase
    qt6.qtdeclarative
    qt6.qtshadertools
  ];

  dontWrapQtApps = true;

  cmakeBuildType = if debug then "Debug" else "RelWithDebInfo";

  cmakeFlags = [
    (lib.cmakeFeature "INSTALL_QMLDIR" qt6.qtbase.qtQmlPrefix)
    (lib.cmakeBool "M3SHAPES_BUILD_EXAMPLES" withExamples)
  ];

  dontStrip = debug;

  meta = {
    description = "A Qt6 library for Material 3 Expressive shapes";
    homepage = "https://github.com/soramanew/m3shapes";
    license = lib.licenses.asl20;
    platforms = lib.platforms.linux;
  };
}
