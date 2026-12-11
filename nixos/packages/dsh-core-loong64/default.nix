# dsh 内核（npm 包 @deepseek-ai/dsh）的 LoongArch64 可用版本 = 纯 JS 的 npm 包 + 两个龙芯原生平台包
#
# 背景（docs/20）：DeepSeek Harness 桌面壳在运行时需要 dsh 内核；官方「内核发行版」只有 x64 / arm64。
# npm 上的 @deepseek-ai/dsh 本体是纯 JS、龙芯能装，但它的两个原生依赖没有 loong64 平台包：
#   - node-addon-require-builtin-linux-loong64-gnu（内核启动必需）
#   - @deepseek-ai/node-addon-system-linux-loong64（会话写租约的 flock 插件、沙箱 Landlock 启动器）
# 这两个平台包分别由同级输出 node-addon-require-builtin-loongarch64、node-addon-system-loongarch64 从源码构建，经参数传进来。
# require-builtin 插件只认特定的 Electron 版本（运行时指纹表 + 龙芯 getter 形状，见它的文件头）；这里用 passthru 把
# 它认可的版本集合原样透传给 deepseek-harness-desktop 做求值期断言（#98），不改 installPhase，产物路径不受影响。
#
# 布局：$out/lib/node_modules 是一棵完整的 node_modules 树——入口是 node_modules/@deepseek-ai/dsh/lib/bin.js，
# 它的依赖有的在 dsh/node_modules/ 下面，有的被 npm 提升到这一层（2026-12-11 实测：带锁文件安装后
# @deepseek-ai/cordis、node-addon-native-custom-loader、undici、zod 等被提升到顶层）。所以这里必须整棵树一起带走：
# 第一版只拷了 @deepseek-ai/dsh 这一个目录，提升到顶层的依赖丢了，内核启动就报
# `Cannot find package '@deepseek-ai/cordis'`。DSH 桌面的清单把内核入口写成
# `node_modules/@deepseek-ai/dsh/lib/bin.js`、托管根写成 `$Resources/dsh`，桌面包把这里的 lib/ 整个放到
# resources/dsh/ 即可。
{
  lib,
  stdenv,
  nodejs,
  python3,
  callPackage,
  # dsh 内核启动必需的原生插件的龙芯平台包（flake 输出 node-addon-require-builtin-loongarch64，
  # $out/node-addon-require-builtin-linux-loong64-gnu/）。属性名带连字符，调用方要显式按名字传。
  node-addon-require-builtin-loongarch64,
  # 会话写租约的 flock 插件 + Landlock 启动器的龙芯平台包（flake 输出 node-addon-system-loongarch64，
  # $out/@deepseek-ai/node-addon-system-linux-loong64/）。同样要显式按名字传。
  node-addon-system-loongarch64,
}:

stdenv.mkDerivation {
  pname = "dsh-core-loongarch64";
  inherit (callPackage ./npm.nix { }) version;

  # 纯 JS 的内核本体（按锁文件 npm ci 装出来的固定输出）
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

    entry="$core/lib/node_modules/@deepseek-ai/dsh/lib/bin.js"
    [ -f "$entry" ] || { echo "内核入口缺失: $entry"; exit 1; }

    # 整棵 node_modules 树一起带走（原因见文件头）
    mkdir -p "$out/lib"
    cp -a "$core/lib/node_modules" "$out/lib/node_modules"
    # 商店里的路径是只读的（目录 555），拷过来后要放开写权限才能往里补文件
    chmod -R u+w "$out"

    top="$out/lib/node_modules"
    nm="$top/@deepseek-ai/dsh/node_modules"

    # 覆盖/补上两个龙芯原生平台包。放哪里取决于「谁按名字去 require 它」：
    #   - require-builtin 的平台包是被 node-addon-native-custom-loader 按名字 require 的，这个加载器在带锁文件的
    #     树里被提升到了顶层，所以平台包也放顶层（从加载器的位置向上找，第一站就是顶层的 node_modules）。
    #     为了稳妥，dsh/node_modules 下原本可能有的同名目录一并清掉，避免解析到没打补丁的那份。
    #   - node-addon-system 的平台包是被 dsh 自己按名字 require 的（它就在 dsh/node_modules 下），放回原位。
    rm -rf "$top/node-addon-require-builtin-linux-loong64-gnu" "$nm/node-addon-require-builtin-linux-loong64-gnu"
    rm -rf "$top/@deepseek-ai/node-addon-system-linux-loong64" "$nm/@deepseek-ai/node-addon-system-linux-loong64"
    # 目标名要写全（cp 进目标目录时自己起名）
    cp -a "${node-addon-require-builtin-loongarch64}/node-addon-require-builtin-linux-loong64-gnu" "$top/node-addon-require-builtin-linux-loong64-gnu"
    cp -a "${node-addon-system-loongarch64}/@deepseek-ai/node-addon-system-linux-loong64" "$nm/@deepseek-ai/node-addon-system-linux-loong64"
    rmdir "$top/@deepseek-ai" 2>/dev/null || true

    test -f "$top/node-addon-require-builtin-linux-loong64-gnu/prebuilt/linux-loong64-gnu-napi-v9.node"  || { echo "require-builtin 平台包里没有 .node"; exit 1; }
    test -f "$nm/@deepseek-ai/node-addon-system-linux-loong64/bin/glibc/system.node" || { echo "system 平台包里没有 system.node"; exit 1; }

    runHook postInstall
  '';

  # 内核原生插件认可的 Electron 版本（来自 node-addon-require-builtin-loongarch64 的 passthru，求值期从补丁文本解析）；
  # passthru 不进派生项哈希。flock/Landlock 插件（node-addon-system）是纯 N-API、没有运行时版本检查，不需要。
  passthru = {
    inherit (node-addon-require-builtin-loongarch64)
      acceptedElectronVersions
      electronFingerprintPatch
      electronGetterShapePatch
      ;
  };

  # node-pty（终端功能依赖，龙芯同样没有预编译件）：npm 自带 node-gyp，给了 nodejs 的头文件目录就不用联网。
  # 这是普通派生项，编出来的 .node 的 RPATH 指向商店里的 glibc / gcc 是允许的（固定输出里才不行）。
  # `npm rebuild` 要在有 package.json 和锁文件的工程目录里跑，所以先把 node_modules 挪进一个临时工程目录再挪回来。
  postInstall = ''
    export HOME="$TMPDIR"
    export npm_config_cache="$TMPDIR/npm-cache"
    export npm_config_update_notifier=false npm_config_fund=false npm_config_audit=false
    export npm_config_nodedir="${nodejs}"
    pty="$out/lib/node_modules/@deepseek-ai/dsh/node_modules/node-pty"
    [ -f "$pty/binding.gyp" ] || { echo "找不到 node-pty 的 binding.gyp"; exit 1; }
    env="$TMPDIR/env"
    mkdir -p "$env"
    cp "${./package.json}" "$env/package.json"
    cp "${./package-lock.json}" "$env/package-lock.json"
    # 预编译平台包是从商店拷来的只读文件；mv 跨设备时要先删源端，删不掉会失败，所以先放开写权限
    chmod -R u+w "$out/lib/node_modules"
    mv "$out/lib/node_modules" "$env/node_modules"
    ( cd "$env" && npm rebuild --no-audit --no-fund node-pty )
    mv "$env/node_modules" "$out/lib/node_modules"
    test -f "$pty/build/Release/pty.node"  || { echo "node-pty 没有编出 pty.node"; find "$pty/build" -maxdepth 2; exit 1; }
    # gyp 的构建记录带构建机路径，运行时用不到
    find "$pty" -type f \( -name "*.target.mk" -o -name "config.gypi" -o -path "*/build/Makefile" \) -delete
  '';

  meta = {
    description = "dsh core (@deepseek-ai/dsh) with LoongArch64 native addon packages";
    homepage = "https://github.com/deepseek-ai/deepseek-harness";
    platforms = [ "loongarch64-linux" ];
    # @deepseek-ai/dsh 自身的许可证以 npm 包里的 LICENSE 为准；这里只做再分发登记
    license = lib.licenses.unfreeRedistributable;
    sourceProvenance = with lib.sourceTypes; [
      binaryBytecode
    ];
  };
}
