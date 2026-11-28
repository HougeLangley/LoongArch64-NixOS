# Caelestia Shell —— quickshell 桌面 shell（QML/C++，含 QML 插件与 extras 库）
#
# 来源：github:caelestia-dots/shell 的 nix/default.nix（rev 77a7e1e7，GPL-3.0），按 loongarch64 适配后 vendor。
# 与上游的差别（全部有记录，见 docs/07-caelestia-build.md §2）：
#   1. 源码从 flake 自身目录 `./..` 改为 fetchFromGitHub 固定 rev + narHash；
#   2. quickshell 用 nixpkgs 自带的 0.3.2（已命中龙芯缓存），不再依赖上游 flake 的 git.outfoxxed.me 输入；
#      上游用 `quickshell.withModules [...]` 把 m3shapes/qtimageformats/qtmultimedia 塞进包装器的
#      QML/插件搜索路径，nixpkgs 的 quickshell 没有 withModules，这里改为在启动器 makeWrapper 里直接
#      用 --prefix 把同样三个模块的 QML 导入目录 / Qt 插件目录加进环境变量，效果等价；
#   3. caelestia-cli 换成本仓库 vendor 的版本（去掉 dart-sass 硬依赖）。
{
  lib,
  stdenv,
  fetchFromGitHub,
  makeWrapper,
  makeFontsConf,
  fish,
  ddcutil,
  brightnessctl,
  networkmanager,
  lm_sensors,
  swappy,
  wl-clipboard,
  libqalculate,
  bash,
  hyprland,
  material-symbols,
  rubik,
  nerd-fonts,
  qt6,
  quickshell,
  aubio,
  libcava,
  fftw,
  pipewire,
  xkeyboard-config,
  cmake,
  ninja,
  pkg-config,
  caelestia-cli,
  m3shapes,
  debug ? false,
  withCli ? false,
  extraRuntimeDeps ? [ ],
}:
let
  version = "1.0.0";

  runtimeDeps =
    [
      fish
      ddcutil
      brightnessctl
      networkmanager
      lm_sensors
      swappy
      wl-clipboard
      libqalculate
      bash
      hyprland
    ]
    ++ extraRuntimeDeps
    ++ lib.optional withCli caelestia-cli;

  fontconfig = makeFontsConf {
    fontDirectories = [
      material-symbols
      rubik
      nerd-fonts.caskaydia-cove
    ];
  };

  cmakeBuildType = if debug then "Debug" else "RelWithDebInfo";

  rev = "77a7e1e7acd35581dd278cd97de25f1e889c0a7c";
  cmakeVersionFlags = [
    (lib.cmakeFeature "VERSION" version)
    (lib.cmakeFeature "GIT_REVISION" rev)
    (lib.cmakeFeature "DISTRIBUTOR" "nix-flake")
  ];

  src = fetchFromGitHub {
    owner = "caelestia-dots";
    repo = "shell";
    inherit rev;
    hash = "sha256-YD3Kr0WBlw72iaQIMPXB5dgNOLFaqAzVOazD9nbMEKI=";
  };

  # extras / plugin 都在仓库根目录的顶层 CMakeLists.txt 上配置（ENABLE_MODULES 切换模块），
  # 所以三者都用整个仓库做 cmake 源；上游用 lib.fileset 只挑子目录，效果相同。
  extras = stdenv.mkDerivation {
    inherit cmakeBuildType;
    name = "caelestia-extras${lib.optionalString debug "-debug"}";
    inherit src;

    nativeBuildInputs = [
      cmake
      ninja
    ];

    cmakeFlags =
      [
        (lib.cmakeFeature "ENABLE_MODULES" "extras")
        (lib.cmakeFeature "INSTALL_LIBDIR" "${placeholder "out"}/lib")
      ]
      ++ cmakeVersionFlags;
  };

  plugin = stdenv.mkDerivation {
    inherit cmakeBuildType;
    name = "caelestia-qml-plugin${lib.optionalString debug "-debug"}";
    inherit src;

    nativeBuildInputs = [
      cmake
      ninja
      pkg-config
    ];
    buildInputs = [
      qt6.qtbase
      qt6.qtdeclarative
      qt6.qtmultimedia
      qt6.qtshadertools
      libqalculate
      pipewire
      aubio
      libcava
      fftw
      lm_sensors
    ];

    dontWrapQtApps = true;
    cmakeFlags =
      [
        (lib.cmakeFeature "ENABLE_MODULES" "plugin")
        (lib.cmakeFeature "INSTALL_QMLDIR" qt6.qtbase.qtQmlPrefix)
      ]
      ++ cmakeVersionFlags;
  };

  # 上游 withModules 的等价物：三个模块的 QML 导入目录 + Qt 插件目录
  qmlImportPath = lib.makeSearchPathOutput "out" qt6.qtbase.qtQmlPrefix [
    m3shapes
    qt6.qtmultimedia
  ];
  qtPluginPath = lib.makeSearchPathOutput "out" qt6.qtbase.qtPluginPrefix [
    qt6.qtimageformats
    qt6.qtmultimedia
  ];
in
stdenv.mkDerivation {
  inherit version cmakeBuildType src;
  pname = "caelestia-shell${lib.optionalString debug "-debug"}";

  nativeBuildInputs = [
    cmake
    ninja
    makeWrapper
    qt6.wrapQtAppsHook
  ];
  buildInputs = [
    quickshell
    extras
    plugin
    xkeyboard-config
    qt6.qtbase
  ];
  propagatedBuildInputs = runtimeDeps;

  cmakeFlags =
    [
      (lib.cmakeFeature "ENABLE_MODULES" "shell")
      (lib.cmakeFeature "INSTALL_QSCONFDIR" "${placeholder "out"}/share/caelestia-shell")
    ]
    ++ cmakeVersionFlags;

  dontStrip = debug;

  # 上游：把 PAM 模块路径改成 NixOS 的位置（fprintd/howdy/visage 生物识别解锁）
  prePatch = ''
    substituteInPlace assets/pam.d/fprint \
      --replace-fail pam_fprintd.so /run/current-system/sw/lib/security/pam_fprintd.so
    substituteInPlace assets/pam.d/howdy \
      --replace-fail pam_howdy.so /run/current-system/sw/lib/security/pam_howdy.so
    substituteInPlace assets/pam.d/visage \
      --replace-fail pam_visage.so /run/current-system/sw/lib/security/pam_visage.so
  '';

  postInstall = ''
    makeWrapper ${quickshell}/bin/quickshell $out/bin/caelestia-shell \
      --prefix PATH : "${lib.makeBinPath runtimeDeps}" \
      --prefix QML2_IMPORT_PATH : "${qmlImportPath}" \
      --prefix QT_PLUGIN_PATH : "${qtPluginPath}" \
      --set FONTCONFIG_FILE "${fontconfig}" \
      --set CAELESTIA_LIB_DIR ${extras}/lib \
      --set CAELESTIA_XKB_RULES_PATH ${xkeyboard-config}/share/xkeyboard-config-2/rules/base.lst \
      --add-flags "-p $out/share/caelestia-shell"

    mkdir -p $out/lib
    ln -s ${extras}/lib/* $out/lib/
  '';

  passthru = {
    inherit plugin extras;
  };

  meta = {
    description = "A fluid, morphing shell for your Linux desktop";
    homepage = "https://github.com/caelestia-dots/shell";
    license = lib.licenses.gpl3Only;
    mainProgram = "caelestia-shell";
    platforms = lib.platforms.linux;
  };
}
