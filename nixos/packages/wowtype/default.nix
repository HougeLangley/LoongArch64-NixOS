# WowType —— 微信输入法风格的 fcitx5 拼音输入法（Human 指定：https://github.com/Gloridust/WowType）
#
# 来源：上游仓库自带的表达式 nix/package.nix（tag v0.7.14，2026-11-25 发布；2026-11-29 用 GitHub API 实取为最新 release，
# 与 main 上的 nix/package.nix 逐字节一致）。GPL/MIT/Apache 等多重许可，词库 rime-ice 为 GPL-3.0（见 meta.license）。
#
# 为什么 vendor 而不是直接引用上游 flake：上游 flake.nix 把 systems 写死为 x86_64-linux / aarch64-linux，
# 没有 loongarch64-linux 输出；而 nix/package.nix 本身是平台无关的（meta.platforms = platforms.linux，
# 依赖只有 rust / cmake / fcitx5 / gtk4 / libadwaita / python3-pygobject，龙芯上全部可用）。
# 改动（仅此三处，其余逐行保留）：
#   1. 源码从 flake 自身目录（lib.fileset.toSource root=../.）改为 fetchFromGitHub 固定 tag + narHash；
#   2. 表达式里引用仓库内文件的路径改成 ${src}/…（Cargo.lock、cmakeDir）。注意 postInstall 里的 ../target、../README.md
#      保持上游写法不变：nixpkgs 的 cmake 钩子固定在源码根目录下 mkdir build && cd build 再执行 cmake，
#      所以那里 ../ 就是仓库根目录（cargo 产物 ../target/release、README 在 ../README.md）；
#   3. 版本号仍从 ${src}/core/Cargo.toml 读（与上游一致），词库包与哈希沿用上游钉的 2026.11.11.8。
{
  lib,
  stdenv,
  fetchurl,
  fetchFromGitHub,
  rustPlatform,
  cargo,
  rustc,
  cmake,
  kdePackages,
  pkg-config,
  gobject-introspection,
  wrapGAppsHook4,
  fcitx5,
  alsa-lib,
  gtk4,
  libadwaita,
  python3,
}:

let
  # 2026-11-29 用 GitHub API 实取：/repos/Gloridust/WowType/releases/latest → v0.7.14（2026-11-25）
  version = "0.7.14";
  tag = "v${version}";
  src = fetchFromGitHub {
    owner = "Gloridust";
    repo = "WowType";
    inherit tag;
    hash = "sha256-XARDMPlHIcGguuZ2yMhTyvrvX+3Rq+/pCj1c5RCFKw4=";
  };
  # 与上游一致：版本号以仓库内 core/Cargo.toml 为准，钉死不一致时评估期就报错
  cargoVersion = (lib.importTOML "${src}/core/Cargo.toml").package.version;

  # 词库不在 git 里：用发布页上的词库压缩包（scripts/package-deb.sh data 打的），按哈希固定（沿用上游钉的版本）
  dataVersion = "2026.11.11.8";
  data = fetchurl {
    url = "https://github.com/Gloridust/WowType/releases/download/v0.6.0/wowtype-data-rime-ice-${dataVersion}.tar.gz";
    hash = "sha256-uF18Z955bV8tjfrNdc6m4tbVPDNSqi6ZC5qqSnEFVkA=";
  };

  pythonEnv = python3.withPackages (ps: [ ps.pygobject3 ]);
in
assert cargoVersion == version;
stdenv.mkDerivation {
  pname = "wowtype";
  inherit version src;

  cargoDeps = rustPlatform.importCargoLock { lockFile = "${src}/Cargo.lock"; };

  nativeBuildInputs = [
    rustPlatform.cargoSetupHook
    cargo
    rustc
    cmake
    kdePackages.extra-cmake-modules
    pkg-config
    gobject-introspection
    wrapGAppsHook4
  ];

  buildInputs = [
    fcitx5
    alsa-lib
    gtk4
    libadwaita
    pythonEnv
  ];

  # 自检工具默认去 /usr/share/wowtype 找词库，改成本包的目录
  postPatch = ''
    substituteInPlace core/src/bin/check.rs \
      --replace-fail /usr/share/wowtype "$out/share/wowtype"
  '';

  # 插件静态链接 Rust 核心：CMake 配置时 target/release/libwowtype_core.a 必须已经在。
  # 上游 CMakeLists 用 ${CMAKE_CURRENT_SOURCE_DIR}/../target/release/libwowtype_core.a 推导位置，在它自己的
  # flake 里成立（源码树就是构建树）；源码换成只读的 store 路径后要显式指定（见 preConfigure 末尾）。
  preConfigure = ''
    cargo build --release --frozen --offline -p wowtype-core
    # 在 shell 里展开 $PWD（写进 cmakeFlags 的 $PWD 会被当成字面量传给 cmake）
    cmakeFlagsArray+=("-DWOWTYPE_CORE_LIB=$PWD/target/release/libwowtype_core.a")
  '';

  cmakeDir = "${src}/fcitx5-addon";
  cmakeFlags = [
    (lib.cmakeFeature "WOWTYPE_VERSION" version)
    # fcitx5 的 CMake 配置里这个目录指向 fcitx5 自己的 store 路径，要装进本包
    (lib.cmakeFeature "FCITX_INSTALL_PKGDATADIR" "${placeholder "out"}/share/fcitx5")
  ];

  postInstall = ''
    rm -rf "$out/include"
    for bin in wowtype-check wowtype-show wowtype-sync; do
      install -Dm755 "../target/release/$bin" "$out/bin/$bin"
    done

    mkdir -p data
    tar -xzf ${data} -C data
    install -Dm644 -t "$out/share/wowtype" data/lexicon.tsv data/english.txt data/words.lm
    # 数据清单（docs/DATA.md「数据版本标记」）：REV=6 起的词库包里才有，钉的还是旧包时没有
    if [ -f data/DATA-MANIFEST ]; then
      install -Dm644 -t "$out/share/wowtype" data/DATA-MANIFEST
    fi
    # 整句增强模型 nnlm.bin：词库包里有才装；没有时插件只是不做整句增强
    if [ -f data/nnlm.bin ]; then
      install -Dm644 -t "$out/share/wowtype" data/nnlm.bin
    fi
    install -Dm644 ../README.md "$out/share/doc/wowtype/README.md"
    install -Dm644 data/SOURCE.txt "$out/share/doc/wowtype/DATA-SOURCE.txt"
    echo ${dataVersion} > "$out/share/doc/wowtype/DATA-VERSION"
    install -Dm644 data/LICENSE "$out/share/licenses/wowtype/LICENSE.rime-ice"
    # 五笔码表（rime-wubi，LGPL-3.0）：词库包里有才装
    if [ -f data/wubi86.tsv ]; then
      install -Dm644 -t "$out/share/wowtype" data/wubi86.tsv
      install -Dm644 -t "$out/share/doc/wowtype" data/WUBI-SOURCE.txt data/WUBI-AUTHORS
      install -Dm644 data/WUBI-LICENSE "$out/share/licenses/wowtype/LICENSE.rime-wubi"
    fi

    # 设置界面：用带 PyGObject 的 Python，词库路径指到本包
    substituteInPlace "$out/bin/wowtype-config" \
      --replace-fail '#!/usr/bin/python3' '#!${pythonEnv.interpreter}' \
      --replace-fail /usr/share/wowtype "$out/share/wowtype" \
      --replace-fail /usr/share/doc/wowtype "$out/share/doc/wowtype"
  '';

  # 只给设置界面套 GTK 环境（GI_TYPELIB_PATH 等），别的 ELF 不用
  dontWrapGApps = true;
  postFixup = ''
    wrapGApp "$out/bin/wowtype-config"
  '';

  passthru = {
    inherit data dataVersion;
  };

  meta = {
    description = "WeChat-style pinyin input method for fcitx5, with bundled dictionaries and language model";
    homepage = "https://github.com/Gloridust/WowType";
    license = with lib.licenses; [
      mit
      asl20
      unicode-30
      gpl3Only # 词库（rime-ice）
      cc-by-sa-40 # 词级语言模型 words.lm、整句增强模型 nnlm.bin
      lgpl3Only # 五笔码表 wubi86.tsv（rime-wubi）
    ];
    platforms = lib.platforms.linux;
    mainProgram = "wowtype-config";
  };
}
