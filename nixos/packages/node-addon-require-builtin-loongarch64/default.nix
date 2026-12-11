# node-addon-require-builtin 的 LoongArch64 平台包：从源码构建（#82 后续，2026-12-11）
#
# 背景（docs/20）：dsh 内核启动必需的原生插件 node-addon-require-builtin 没有 loong64 平台包。此前桌面包里用的是
# 入库的预编译件（nixos/packages/dsh-core-loong64/prebuilt/）。这个输出用 Nix 沙箱从上游源码构建同一份插件，
# 带仓库里的三个龙芯补丁（nixos/patches/dsh-node-addon-loongarch/）：
#   0001 给原生插件加 LoongArch64 运行时探测（上游 PR 的内容，13 个文件）
#   0002 接受 Electron 43.7.7 的运行时指纹
#   0003 龙芯解码器接受 clang 编出的内核函数形状
# 其中 0002 与 0003 合起来就是「这个插件在龙芯上认可哪些 Electron 版本」的唯一来源，两处都得认同一个版本
# （少一处运行时就拒绝加载——2026-12-10 桌面版起不来就是 0002 缺）。本文件在求值期直接解析这两个补丁的文本，
# 把版本集合经 passthru 交出去（acceptedElectronVersions），deepseek-harness-desktop 用它断言自己所用的 Electron 版本；
# 解析只读文本、不改任何派生项输入，产物路径不受影响（#98）。
# 产物是一个可以直接放进 node_modules 的平台包目录：
#   $out/node-addon-require-builtin-linux-loong64-gnu/{index.js,package.json,README.md,prebuilds.json,prebuilt/linux-loong64-gnu-napi-v9.node}
# 与上游 npm 上的 x64 平地包同构，也与 prebuilt/ 里那一份同构——替换时把整个目录覆盖过去即可。
#
# 构建方法照上游 scripts/build.ts 的 buildWithNodeGyp：在 packages/native 下跑 node-gyp rebuild，
# GYP_DEFINES 带 narb_backend=napi narb_product=require-builtin，LTO 关闭。binding.gyp 里用
# `require('node-addon-api')` 取头文件目录，所以要有 node-addon-api 这个包（这里直接取 npm 上的同版本 8.9.0，
# 与上游 pnpm-lock 钉的版本一致），经 NODE_PATH 让 node 找得到；node 头文件用 nixpkgs 的 nodejs 自带的。
# 不走上游的 pnpm install + tsx：那要联网装整个工作区的开发依赖，而编译这个 .c 文件集合只需要头文件和 node-gyp。
{
  lib,
  stdenv,
  nodejs,
  python3,
  fetchgit,
  fetchurl,
}:

let
  version = "0.1.10";
  # 上游打 0.1.9 发布标签的提交；平台包的版本号上游随后升到 0.1.10（见 packages/require-builtin/linux-loong64-gnu/package.json）
  rev = "a58d3599a2e551d7d706d1ff796c9fd4bbaff63c";

  electronFingerprintPatch = ../../patches/dsh-node-addon-loongarch/0002-accept-electron-43.7.7-runtime-fingerprint.patch;
  electronGetterShapePatch = ../../patches/dsh-node-addon-loongarch/0003-loong64-accept-electron-clang-getter-shape.patch;

  # 求值期从补丁文本里取出所有匹配 regex 第 1 个分组的字符串（只看补丁新增的「+」行）。
  # Nix 的正则是 POSIX 扩展语法：没有 \n \t \+ \{ 这类转义，换行用 "\n" 字符串本身，特殊字符用 [+] [{] [.]，
  # 空白用 [[:space:]]。
  captureAll = regex: text:
    map builtins.head (builtins.filter builtins.isList (builtins.split regex text));
  # 0002 新增到运行时指纹表 kElectronProfiles 的 Electron 版本：形如 `+    {"43.7.7", 24, 21, 0, …`
  fingerprintVersions = captureAll "\n[+][[:space:]]*[{]\"([0-9]+[.][0-9]+[.][0-9]+)\"," (builtins.readFile electronFingerprintPatch);
  # 0003 给龙芯解码器加的 getter 形状样本：形如 `+    {"loong64", "electron-43.7.7-loong64", …`
  getterShapeVersions = captureAll "\n[+][^\n]*\"electron-([0-9]+[.][0-9]+[.][0-9]+)-loong64\"" (builtins.readFile electronGetterShapePatch);

  # 两处补丁必须认同一组版本；不自洽时在这里就报错，别等到用户双击
  acceptedElectronVersions =
    if fingerprintVersions == getterShapeVersions then fingerprintVersions
    else throw ''
      node-addon-require-builtin-loongarch64：两个 Electron 补丁不自洽——
        运行时指纹表（0002）认 {${lib.concatStringsSep ", " fingerprintVersions}}，
        龙芯 getter 形状（0003）认 {${lib.concatStringsSep ", " getterShapeVersions}}。
        两处要同时有同一个版本，插件才会在龙芯 Electron 下加载；请补齐缺的那一处。'';

  # binding.gyp 要的头文件包（纯 JS/头文件，npm 上没有龙芯之分），与上游 pnpm-lock 钉的版本一致。
  # 用 let 绑定、在构建脚本里以 ${node_addon_api} 引用（Nix 字符串里的 ${} 是 Nix 的插值，不是 shell 变量）
  node_addon_api = fetchurl {
    url = "https://registry.npmmirror.com/node-addon-api/-/node-addon-api-8.9.0.tgz";
    hash = "sha256-Gbh+LOOnf+wBIayX19sIiq4oqs//SBratQ1fYbcOaPQ=";
  };
in
stdenv.mkDerivation {
  pname = "node-addon-require-builtin-linux-loong64-gnu";
  inherit version;

  src = fetchgit {
    url = "https://github.com/deepseek-ai/dsh-node-addon-require-builtin";
    inherit rev;
    hash = "sha256-48SWhkHOM0BOpeWWYqLs49GUNgMKz3mekGnkpzEzNmY=";
  };

  patches = [
    ../../patches/dsh-node-addon-loongarch/0001-native-add-LoongArch64-loong64-runtime-probing.patch
    electronFingerprintPatch
    electronGetterShapePatch
  ];

  # 供 deepseek-harness-desktop 做求值期断言（见文件头）；passthru 不进派生项哈希
  passthru = {
    inherit acceptedElectronVersions electronFingerprintPatch electronGetterShapePatch;
  };

  nativeBuildInputs = [
    nodejs
    python3
  ];

  enableParallelBuilding = true;

  postUnpack = ''
    naa="$NIX_BUILD_TOP/node-addon-api-pkg"
    mkdir -p "$naa/node_modules"
    tar xf "${node_addon_api}" -C "$naa"
    mv "$naa/package" "$naa/node_modules/node-addon-api"
  '';

  buildPhase = ''
    runHook preBuild

    export npm_config_nodedir="${nodejs}"
    export npm_config_python="${python3}/bin/python3"
    export NODE_PATH="$NIX_BUILD_TOP/node-addon-api-pkg/node_modules"
    export NARB_BACKEND=napi
    export NARB_PRODUCT=require-builtin
    export GYP_DEFINES="narb_backend=napi narb_product=require-builtin enable_lto=false enable_thin_lto=false lto_jobs="

    # npm 自带的 node-gyp（与上游 scripts/build.ts 用的是同一个工具）
    node_gyp="${nodejs}/lib/node_modules/npm/node_modules/node-gyp/bin/node-gyp.js"
    test -f "$node_gyp" || { echo "找不到 node-gyp: $node_gyp"; exit 1; }
    node "$node_gyp" rebuild \
      --directory=packages/native \
      --enable-lto=false --enable-thin-lto=false --lto-jobs=

    test -f packages/native/build/Release/require_builtin.node \
      || { echo "node-gyp 没有产出 require_builtin.node"; find packages/native/build -maxdepth 2 | head; exit 1; }

    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall

    # 上游仓库在这个提交里没有 linux-loong64-gnu 这个平台包目录（它是随发布脚本生成的）；
    # 元数据从 x64 平台包照搬，只改架构名和版本号——与手工安装脚本（patches/dsh-node-addon-loongarch/install.sh）的做法一致。
    tpl=packages/require-builtin/linux-x64-gnu
    out="$out/node-addon-require-builtin-linux-loong64-gnu"
    mkdir -p "$out/prebuilt"
    for f in index.js package.json README.md prebuilds.json; do
      sed -e 's/x64/loong64/g' -e 's/"version": "0\.1\.9"/"version": "${version}"/' "$tpl/$f" > "$out/$f"
    done
    cp packages/native/build/Release/require_builtin.node "$out/prebuilt/linux-loong64-gnu-napi-v9.node"
    chmod -R u+w "$out"
    grep -q '"loong64"' "$out/package.json" && grep -q 'loong64' "$out/prebuilds.json" \
      || { echo "平台包元数据生成有误"; cat "$out/package.json" "$out/prebuilds.json"; exit 1; }

    runHook postInstall
  '';

  # 原生模块靠 RPATH 找 glibc / libstdc++；由 Nix 的自动补链接处理
  dontStrip = true;

  meta = {
    description = "LoongArch64 (linux-loong64-gnu) N-API build of node-addon-require-builtin for dsh";
    homepage = "https://github.com/deepseek-ai/dsh-node-addon-require-builtin";
    platforms = [ "loongarch64-linux" ];
    license = lib.licenses.mit;
  };
}
