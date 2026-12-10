# dsh 内核（npm 包 @deepseek-ai/dsh）的 LoongArch64 可用版本 = 纯 JS 的 npm 包 + 两个龙芯原生平台包
#
# 背景（docs/20）：DeepSeek Harness 桌面壳在运行时需要 dsh 内核；官方「内核发行版」只有 x64 / arm64。
# npm 上的 @deepseek-ai/dsh 本体是纯 JS、龙芯能装，但它的两个原生依赖没有 loong64 平台包：
#   - node-addon-require-builtin-linux-loong64-gnu（内核启动必需）
#   - @deepseek-ai/node-addon-system-linux-loong64（会话写租约的 flock 插件、沙箱 Landlock 启动器）
# 这两个平台包放在 ./prebuilt/ 里，来源与构建方法见 ./prebuilt/README.md。
#
# 布局：$out/lib 是一个 npm 全局安装前缀的 lib 目录（node_modules/@deepseek-ai/dsh/…）。DSH 桌面的
# 清单把内核入口写成 `node_modules/@deepseek-ai/dsh/lib/bin.js`、托管根写成 `$Resources/dsh`，
# 所以桌面包把这里的 lib/ 整个放到 resources/dsh/ 即可（与官方离线包的布局一致）。
{
  lib,
  stdenv,
  nodejs,
  python3,
  callPackage,
}:

stdenv.mkDerivation {
  pname = "dsh-core-loongarch64";
  inherit (callPackage ./npm.nix { }) version;

  # 纯 JS 的内核本体（固定输出的 npm 安装）
  core = callPackage ./npm.nix { };

  nativeBuildInputs = [
    nodejs
    python3
  ];

  # 源码在 $core 里、由 installPhase 自己拷，不走标准的解包阶段
  dontUnpack = true;
  dontBuild = true;
  dontStrip = true;
  dontPatchELF = true;
  dontAutoPatchelf = true;

  installPhase = ''
    runHook preInstall

    core="$core/lib/node_modules/@deepseek-ai/dsh"
    [ -f "$core/lib/bin.js" ] || { echo "内核入口缺失: $core/lib/bin.js"; exit 1; }

    mkdir -p "$out/lib/node_modules/@deepseek-ai"
    cp -a "$core" "$out/lib/node_modules/@deepseek-ai/dsh"
    # 商店里的路径是只读的（目录 555），拷过来后要放开写权限才能往里补文件
    chmod -R u+w "$out"

    # 覆盖/补上两个龙芯原生平台包
    nm="$out/lib/node_modules/@deepseek-ai/dsh/node_modules"
    rm -rf "$nm/node-addon-require-builtin-linux-loong64-gnu" "$nm/@deepseek-ai/node-addon-system-linux-loong64"
    # 注意目标名要写全：用路径字面量引用的目录进了商店后会改名为「哈希-目录名」，直接 cp 进目标目录会得到带哈希前缀的名字
    cp -a "${./prebuilt/node-addon-require-builtin-linux-loong64-gnu}" "$nm/node-addon-require-builtin-linux-loong64-gnu"
    # 路径字面量里不能有 @（Nix 把它当语法符号），所以这个目录要用字符串拼出来
    cp -a "${./prebuilt + "/@deepseek-ai/node-addon-system-linux-loong64"}" "$nm/@deepseek-ai/node-addon-system-linux-loong64"

    # 平台包里若带着指向上游工作区的软链（node_modules/node-addon-native-custom-loader → ../../../loader），
    # 在这里是悬空的；加载器实际由上一级 dsh 的 node_modules 提供（node 的解析会向上找），删掉以免通不过 noBrokenSymlinks
    rm -rf "$nm/node-addon-require-builtin-linux-loong64-gnu/node_modules"

    # 校验预编译件的哈希，防止仓库里的二进制被悄悄换掉
    ( cd "$nm/node-addon-require-builtin-linux-loong64-gnu/prebuilt" && printf '%s  %s\n' \
        "0c2064ea8cbc81755ba0c1f37bf2b81c7c239d573aedba04d3fa504a91e92bd5" "linux-loong64-gnu-napi-v9.node" | sha256sum -c )
    ( cd "$nm/@deepseek-ai/node-addon-system-linux-loong64/bin/glibc" && printf '%s  %s\n' \
        "cb8a8e55356df2a73bcf9bc8f8de8c786559da506b252b5a3cf98f1d64539bbf" "system.node" | sha256sum -c )

    runHook postInstall
  '';

  # node-pty（终端功能依赖，龙芯同样没有预编译件）：npm 自带 node-gyp，给了 nodejs 的头文件目录就不用联网。
  # 这是普通派生项，编出来的 .node 的 RPATH 指向商店里的 glibc / gcc 是允许的（固定输出里才不行）。
  postInstall = ''
    export HOME="$TMPDIR"
    export npm_config_cache="$TMPDIR/npm-cache"
    export npm_config_update_notifier=false npm_config_fund=false npm_config_audit=false
    export npm_config_nodedir="${nodejs}"
    core="$out/lib/node_modules/@deepseek-ai/dsh"
    [ -f "$core/node_modules/node-pty/binding.gyp" ] || { echo "找不到 node-pty 的 binding.gyp"; exit 1; }
    ( cd "$core" && npm rebuild --no-audit --no-fund node-pty )
    test -f "$core/node_modules/node-pty/build/Release/pty.node" \
      || { echo "node-pty 没有编出 pty.node"; find "$core/node_modules/node-pty/build" -maxdepth 2; exit 1; }
    # gyp 的构建记录带构建机路径，运行时用不到
    find "$core/node_modules/node-pty" -type f \( -name "*.target.mk" -o -name "config.gypi" -o -path "*/build/Makefile" \) -delete
  '';

  meta = {
    description = "dsh core (@deepseek-ai/dsh) with LoongArch64 native addon packages";
    homepage = "https://github.com/deepseek-ai/deepseek-harness";
    platforms = [ "loongarch64-linux" ];
    # @deepseek-ai/dsh 自身的许可证以 npm 包里的 LICENSE 为准；这里只做再分发登记
    license = lib.licenses.unfreeRedistributable;
    sourceProvenance = with lib.sourceTypes; [
      binaryBytecode
      binaryNativeCode
    ];
  };
}
