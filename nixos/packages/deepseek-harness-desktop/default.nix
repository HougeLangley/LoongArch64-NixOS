# deepseek-harness-desktop —— DSH 桌面（dsh-tauri）的 LoongArch64 原生包
#
# 安装布局与官方离线包（Deepseek.Harness.Desktop_Bundle_*.deb）完全一致：宿主按「可执行文件上一级的
# lib/DSH Tauri/」找资源与运行时（见上游 config/manifest.rs 与 tauri-runtime-electron/src/runtime.rs）：
#   $out/bin/deepseek-harness-desktop            Rust 宿主：从源码（v0.34.0）构建，带三个龙芯补丁
#   $out/lib/DSH Tauri/runtime/linux-loong64/    Electron 43.7.7（龙芯社区预编译包）+ electron-rs 桥接脚本；
#                                                构建期由上游构建脚本完成品牌化（主程序改名「DSH Tauri」）
#   $out/lib/DSH Tauri/resources/                清单 + 内置插件（node_modules）+ 捆绑 pnpm：取自官方同版本离线包
#   $out/lib/DSH Tauri/resources/dsh/            dsh 内核（清单的托管根 $Resources/dsh）：dsh-core-loongarch64
#   $out/lib/DSH Tauri/icons、$out/share/...     图标与桌面项（同上，来自官方包）
#
# 哪些东西不从源码重建、为什么（详见 docs/20）：
#   1. Electron：上游 Electron 没有 loongarch64 发行包，用龙芯社区移植版（darkyzhou/electron-loong64）。
#      内核原生插件 node-addon-require-builtin 只认特定的 Electron 版本，所以 electronVersion 与插件白名单
#      （两个龙芯补丁）必须在求值期就对上，对不上直接报错，见下面 electronWhitelistCheck。
#   2. resources 里的内置插件：前端完整构建（vite）在龙芯上还卡在 @tailwindcss/oxide 的原生模块；
#      这部分是与架构无关的 JS，官方包里就是同一提交（27f9236 / v0.34.0）的构建产物。
#   3. prebuilt/shell.mjs：应用在编译期用 include_str! 内嵌的壳层脚本，由 `pnpm build:shell` 产出
#      （2026-12-10 从同一提交构建，sha256 见 shell.mjsSha256）。
#   4. 官方离线包里带的 x64 asar 内核不能用，换成 dsh-core-loongarch64（纯 JS 的 npm 包 + 两个龙芯原生平台包）。
#
# 四个龙芯补丁（nixos/patches/dsh-electron-loongarch/）：electron-rs 认识 loongarch64；构建脚本的 Electron 版本可用环境变量指定；
# 宿主在龙芯上默认用「目录型」内核（官方没有龙芯的 asar 内核，默认 asar 会让启动把目录型内核退役掉）；
# 0004 让宿主在龙芯上不探测、不使用本机 PATH / 用户目录里的 dsh，只用随包内核（Human 决定只用桌面应用；
# 本机 dsh 的原生插件未必认这个 Electron 运行时，求值期断言只保证随包内核与它同步）。
{
  lib,
  stdenv,
  rustPlatform,
  fetchgit,
  fetchurl,
  autoPatchelfHook,
  makeWrapper,
  dpkg,
  unzip,
  xz,
  # 启动包装用 jq 解析并改写用户目录里的 dependencies.json
  jq,
  pkg-config,
  # ---- Rust 宿主：编译期经 pkg-config 找到的库 ----
  glib,
  gtk3,
  openssl,
  libx11,
  libxcb,
  libxtst,
  libxrandr,
  # ---- Electron 运行时需要的系统库（清单与 nixpkgs 的 electron 包一致）+ 托盘图标库 ----
  alsa-lib,
  at-spi2-atk,
  cairo,
  cups,
  dbus,
  expat,
  gdk-pixbuf,
  gtk4,
  nss,
  nspr,
  libxcomposite,
  libxdamage,
  libxext,
  libxfixes,
  libxkbfile,
  pango,
  pciutils,
  systemd,
  libnotify,
  pipewire,
  libsecret,
  libpulseaudio,
  speechd-minimal,
  libdrm,
  libgbm,
  libxkbcommon,
  libxshmfence,
  libGL,
  vulkan-loader,
  libayatana-appindicator,
  # ---- 龙芯专有件 ----
  dsh-core-loongarch64,
  tailwindcss-oxide-loongarch64,
}:

let
  version = "0.34.0";
  # 上游标签 v0.34.0 对应的提交
  rev = "27f92361eaa0d4109adbaefcb8ca71a6d9bf21bf";
  electronVersion = "43.7.7";

  # 与内核原生插件核对：dsh 内核启动必需的 node-addon-require-builtin 只认特定 Electron 版本——龙芯上要两处补丁
  # 都认同一个版本（nixos/patches/dsh-node-addon-loongarch/0002 运行时指纹表、0003 龙芯 getter 形状），少一处运行时
  # 就拒绝加载（2026-12-10 桌面版起不来就是 0002 缺）。版本集合由 dsh-core-loongarch64 经 passthru 透传、在求值期从
  # 补丁文本解析。这里必须命中；断言结果拼在 ELECTRON_RS_VERSION 后面——通过时是空串（不改 env 值、不改产物哈希），
  # 补丁文件头的版本行会被这里解析，勿改格式；要动补丁先看脚本目录 README 里换 Electron 版本那一条。
  # 不通过时 throw，任何求值/构建都会先撞上它，坏不到用户的双击上。
  electronWhitelistCheck =
    let
      accepted = dsh-core-loongarch64.acceptedElectronVersions or null;
    in
    if accepted == null then
      throw ''
        deepseek-harness-desktop：拿不到内核原生插件认可的 Electron 版本集合
        （dsh-core-loongarch64.acceptedElectronVersions 缺失）。dsh-core-loongarch64 是否还是本仓库的输出、
        并带着 node-addon-require-builtin-loongarch64 的 passthru？''
    else if builtins.elem electronVersion accepted then ""
    else
      throw ''
        deepseek-harness-desktop：Electron ${electronVersion} 不在 dsh 内核原生插件认可的版本里。
          桌面包用的 Electron：${electronVersion}（本文件的 electronVersion）
          插件 node-addon-require-builtin（龙芯补丁）两处都认的版本：{${lib.concatStringsSep ", " accepted}}
          （运行时指纹表 ${builtins.baseNameOf dsh-core-loongarch64.electronFingerprintPatch}；
            龙芯 getter 形状 ${builtins.baseNameOf dsh-core-loongarch64.electronGetterShapePatch}）
          带这个版本发布，桌面版会在启动时报「unsupported Electron runtime fingerprint」起不来。
          升 Electron 或 dsh 内核前，先给两处补丁加上这个版本，再改 electronVersion。'';

  productName = "DSH Tauri";
  # Rust 工程所在子目录（仓库根目录没有 Cargo.toml）
  cargoRoot = "apps/desktop/src-tauri";
  rustTarget = stdenv.hostPlatform.rust.rustcTarget;
  # 解压后 shell.mjs 的 sha256（校验 prebuilt/shell.mjs.xz）
  shell.mjsSha256 = "291679421e0f7933857f5fae7f2c7abfb46f7be7221340b647bdabdb4a821d74";

  # 仓库带 4 个子模块（crates/electron-rs、crates/tauri-runtime-electron 等都是子模块），必须一起取。
  src = fetchgit {
    url = "https://github.com/dsh-tauri/deepseek-harness-desktop";
    inherit rev;
    fetchSubmodules = true;
    hash = "sha256-+EVcnVN6lc+Z2PN9Vk30oRkwhFquESi0OfKTJ80g1sw=";
  };

  # 龙芯社区移植的 Electron（与上游发行包同一目录结构）
  electronZip = fetchurl {
    url = "https://github.com/darkyzhou/electron-loong64/releases/download/v${electronVersion}/electron-v${electronVersion}-linux-loong64.zip";
    hash = "sha256-zdZPsTZbqWXDYFViL07srW4w+4H1o7KoHspJlajviHU=";
  };

  # 官方同版本「离线包」：清单（内核托管根指向 $Resources/dsh、捆绑 pnpm）、内置插件、图标、桌面项。
  # 只取这些与架构无关的内容；它自带的 x64 asar 内核不用。
  officialBundle = fetchurl {
    url = "https://github.com/dsh-tauri/deepseek-harness-desktop/releases/download/v${version}/Deepseek.Harness.Desktop_Bundle_${version}.deb";
    hash = "sha256-YN0qaKZzFgWTlUs2sGkuwQx/qf1wQ3OeO1eXqsOLmMU=";
  };

  electronRuntimeLibs = [
    alsa-lib
    at-spi2-atk
    cairo
    cups
    dbus
    expat
    gdk-pixbuf
    gtk3
    gtk4
    nss
    nspr
    libx11
    libxcb
    libxcomposite
    libxdamage
    libxext
    libxfixes
    libxrandr
    libxkbfile
    pango
    pciutils
    stdenv.cc.cc
    systemd
    libnotify
    pipewire
    libsecret
    libpulseaudio
    speechd-minimal
    libdrm
    libgbm
    libxkbcommon
    libxshmfence
    libGL
    vulkan-loader
  ];
in
rustPlatform.buildRustPackage {
  pname = "deepseek-harness-desktop";
  inherit version cargoRoot;

  inherit src;
  # 构建时进入 Rust 工程子目录（cargoRoot 只用于取依赖与核对锁文件）
  buildAndTestSubdir = cargoRoot;
  cargoLock = {
    lockFile = "${src}/${cargoRoot}/Cargo.lock";
    outputHashes = {
      # 键是 Cargo.lock 里该依赖的「包名-版本」（本 nixpkgs 的 importCargoLock 约定）
      "fix-path-env-0.0.0" = "sha256-UygkxJZoiJlsgp8PLf1zaSVsJZx1GGdQyTXqaFv3oGk=";
    };
  };

  # 三个龙芯补丁（相对仓库根目录）
  patches = [
    ../../patches/dsh-electron-loongarch/0001-electron-rs-support-loongarch64.patch
    ../../patches/dsh-electron-loongarch/0002-tauri-runtime-electron-version-env.patch
    ../../patches/dsh-electron-loongarch/0003-tauri-default-directory-core-on-loongarch64.patch
    # 0004：龙芯上不探测本机 dsh，桌面应用只用随包内核（Human 决定「只用 DSH 桌面应用」）
    ../../patches/dsh-electron-loongarch/0004-loong64-desktop-uses-bundled-core-only.patch
  ];

  nativeBuildInputs = [
    pkg-config
    autoPatchelfHook
    makeWrapper
    dpkg
    unzip
    xz
  ];

  buildInputs = [
    glib
    gtk3
    openssl
    libx11
    libxcb
    libxtst
    libxrandr
    # 宿主运行时用 dlopen 加载托盘图标库（libappindicator-sys），缺失会直接 panic
    libayatana-appindicator
  ]
  ++ electronRuntimeLibs;

  env = {
    # 纯字符串可以直接放 env；带 shell 变量的值要放到 preBuild 里 export（env 里的 $ 不会被展开，
    # 第一次沙箱构建就是栽在这上面：XDG_CACHE_HOME 变成字面量 "$NIX_BUILD_TOP/xdg-cache"，不是绝对路径）
    # 末尾拼的是求值期断言的结果（见 electronWhitelistCheck）：通过时为空串，env 值与改动前完全相同
    ELECTRON_RS_VERSION = electronVersion + electronWhitelistCheck;
    # rustc 1.99 在龙芯上编某些 crate 会偶发栈溢出崩溃（"you can increase rustc's stack size by setting
    # RUST_MIN_STACK=…"；2026-12-10 同一份代码先在 png 0.18 上崩、设 64MB 后又在 pxfm 0.1.30 上崩；
    # 2026-12-11 设 256MB 时又在 moxcms 0.8.1 的元数据编码阶段崩），把编译线程栈放大到 512MB
    # （只是虚拟地址预留，按需提交）
    RUST_MIN_STACK = "536870912";
  };

  postUnpack = ''
    app="$sourceRoot/apps/desktop"
    # ① 编译期内嵌的壳层脚本（见文件头第 3 点）
    mkdir -p "$app/dist.shell"
    xz -dc "${./prebuilt/shell.mjs.xz}" > "$app/dist.shell/shell.mjs"
    ( cd "$app/dist.shell" && printf '%s  %s\n' '${shell.mjsSha256}' shell.mjs | sha256sum -c )
    # ② tauri.conf.json 的 build.frontendDist 指向 ../dist：release 构建只要求目录存在，
    #    界面资源运行时取自 resources/（dsh 内核提供），所以放一个占位文件
    mkdir -p "$app/dist"
    echo '<!doctype html><title>DSH</title>' > "$app/dist/index.html"
  '';

  preBuild = ''
    # cargoBuildHook 在子目录里构建，Cargo 产物目录是 <源码根>/target（源码根 = 构建顶目录下的 /build/<包名>-<提交>）
    targetRoot="$(pwd)/target"

    # ③ 预置 Electron 缓存：electron-rs 约定 <XDG_CACHE_HOME>/electron/<平台>-<架构>/<版本>/
    export XDG_CACHE_HOME="$NIX_BUILD_TOP/xdg-cache"
    dist="$XDG_CACHE_HOME/electron/linux-loong64/${electronVersion}"
    mkdir -p "$dist"
    unzip -q "${electronZip}" -d "$dist"

    # 应用清单把 target/electron 当资源（相对 Rust 工程目录），构建脚本会检查它是否存在；
    # 内容随后由 tauri-runtime-electron 的构建脚本（品牌化 + 桥接脚本）写到 <targetRoot>/electron/。
    # 这里先建一个空目录并把两处连起来，避免两个构建脚本并行时抢跑。
    mkdir -p "$targetRoot/electron/linux-loong64"
    mkdir -p "$cargoRoot/target"
    ln -sfn "$targetRoot/electron" "$cargoRoot/target/electron"
  '';

  doCheck = false;
  # Electron 自带的二进制保持官方原样（不剥离调试段），由 autoPatchelf 补 RPATH
  dontStrip = true;

  installPhase = ''
    runHook preInstall

    # cargoBuildHook 把产物放在 <源码根>/target（源码根 = /build/<包名>-<提交>，不是构建顶目录）
    target="$(pwd)/target/${rustTarget}/release"
    test -x "$target/deepseek-harness-desktop" || { echo "宿主二进制不存在: $target"; find "$NIX_BUILD_TOP/target" -maxdepth 3 -name 'deepseek-harness-desktop*' >&2; exit 1; }
    runtime="$(pwd)/target/electron/linux-loong64"
    test -x "$runtime/${productName}" || { echo "品牌化 Electron 不存在: $runtime"; ls -la "$runtime" >&2; exit 1; }
    test -f "$runtime/main.cjs" || { echo "桥接脚本 main.cjs 不存在" >&2; exit 1; }

    app="$out/lib/${productName}"
    official="$NIX_BUILD_TOP/official"
    dpkg-deb -x "${officialBundle}" "$official"
    ores="$official/usr/lib/${productName}/resources"
    for f in manifest.jsonc pnpm node_modules; do
      test -e "$ores/$f" || { echo "官方离线包里没有 resources/$f" >&2; exit 1; }
    done
    test -f "${dsh-core-loongarch64}/lib/node_modules/@deepseek-ai/dsh/lib/bin.js" || { echo "龙芯内核入口缺失" >&2; exit 1; }

    mkdir -p "$out/bin" "$app" "$out/share/applications"
    cp -a "$target/deepseek-harness-desktop" "$out/bin/"
    # 运行时按官方安装布局放在 runtime/linux-<架构>/ 下（与官方 deb 一致；宿主找不到平台子目录时才会退回 runtime/ 本身）
    mkdir -p "$app/runtime"
    cp -a "$runtime" "$app/runtime/linux-loong64"

    # 资源：清单（内核托管根 $Resources/dsh、捆绑 pnpm）+ 内置插件；不带官方包里的 x64 asar 内核
    cp -a "$ores/." "$app/resources/"
    rm -rf "$app/resources/dsh"
    mkdir -p "$app/resources/dsh"
    cp -a "${dsh-core-loongarch64}/lib/." "$app/resources/dsh/"

    # 镜像官方桌面 0.34.0 对同版本内核的补丁（架构无关 JS）：官方离线包的 asar 内核在
    # @deepseek-ai/dsh-client-ui-renderer/lib/client.js 的 exports.apply = apply; 后多一行
    # ` exports.SlotOutlet = SlotOutlet;`。dsh-tauri-ui 的桌面渲染层（设置侧栏等）按设计依赖这个
    # 导出；缺它时插件保持关闭并落到官方回退对话框。npm 0.2.2-rc.5 的压缩文件实际写成
    # `exports.apply=apply;`（无空格），这里按官方 patches/dsh-client-ui-renderer.mjs 的等价锚点
    # （允许锚点中间空白）计数；仅当至少能找到 SlotOutlet 定义、锚点恰好一处且文件里尚未导出
    # SlotOutlet 时插入，否则让构建失败并打印原因，避免内核升级后静默漂移。
    renderer_client="$app/resources/dsh/node_modules/@deepseek-ai/dsh-client-ui-renderer/lib/client.js"
    if [ ! -f "$renderer_client" ]; then
      echo "缺少内核渲染器文件: $renderer_client" >&2
      exit 1
    fi
    if grep -qE 'exports\.SlotOutlet[[:space:]]*=[[:space:]]*SlotOutlet;' "$renderer_client"; then
      echo "内核渲染器已经导出 SlotOutlet，官方补丁锚点与预期不符: $renderer_client" >&2
      exit 1
    fi
    if ! grep -qE 'function SlotOutlet[[:space:]]*\(' "$renderer_client"; then
      echo "内核渲染器里找不到 function SlotOutlet，官方补丁需要重写: $renderer_client" >&2
      exit 1
    fi
    renderer_anchor_count="$(grep -oE 'exports\.apply[[:space:]]*=[[:space:]]*apply;' "$renderer_client" | wc -l | tr -d ' ')"
    if [ "$renderer_anchor_count" -ne 1 ]; then
      echo "内核渲染器锚点 exports.apply = apply; 命中 $renderer_anchor_count 次（期望 1 次）；上游可能已变化: $renderer_client" >&2
      exit 1
    fi
    # 固定输出的 npm 树带只读权限（目录不可写），sed -i 要在同目录建临时文件：先放开该目录与该文件的写权限。
    chmod u+w "$(dirname "$renderer_client")" "$renderer_client"
    sed -i -E 's|exports\.apply[[:space:]]*=[[:space:]]*apply;|& exports.SlotOutlet = SlotOutlet;|' "$renderer_client" || {
      echo "写入 SlotOutlet 导出失败: $renderer_client" >&2
      exit 1
    }
    if [ "$(grep -oF 'exports.SlotOutlet = SlotOutlet;' "$renderer_client" | wc -l | tr -d ' ')" -ne 1 ]; then
      echo "写入后 SlotOutlet 导出计数不是 1，官方补丁没有按预期生效: $renderer_client" >&2
      exit 1
    fi

    # 客户端插件层：官方 x64 桌面包把 @deepseek-ai/dsh-client-ui-* 等客户端包（设置页
    # 各服务与各页面的提供方，版本与内核一致）打进 asar 内核；龙芯目录型内核的依赖树把它们
    # 放在内核 node_modules 顶层的 @deepseek-ai 下，而桌面 profile 从自己的目录向上解析时
    # 到不了那里，模型页的插件拿不到所需服务就不注册，设置页右侧只剩一个空格子（2026-12-15 修）。
    # 不复制、不从 x64 包取 JS：在 resources/node_modules/@deepseek-ai 下为内核依赖树里声明了
    # 客户端入口的包建立相对符号链接，让 Node 解析到随包内核的同一棵依赖树。
    kernel_scope="$app/resources/dsh/node_modules/@deepseek-ai"
    mkdir -p "$app/resources/node_modules/@deepseek-ai"
    for pkg in "$kernel_scope"/*; do
      test -f "$pkg/package.json" || continue
      grep -q '"platform"[[:space:]]*:[[:space:]]*"web"' "$pkg/package.json" || continue
      name="$(basename "$pkg")"
      if [ ! -e "$app/resources/node_modules/@deepseek-ai/$name" ] && [ ! -L "$app/resources/node_modules/@deepseek-ai/$name" ]; then
        ln -s "../../dsh/node_modules/@deepseek-ai/$name" \
          "$app/resources/node_modules/@deepseek-ai/$name"
      fi
    done
    for pkg in dsh-client-ui-settings dsh-client-ui-renderer dsh-client-ui-settings-models; do
      test -e "$app/resources/node_modules/@deepseek-ai/$pkg/package.json" || {
        echo "客户端插件层缺少 $pkg（内核树 $kernel_scope 没有同版本包？）" >&2
        exit 1
      }
    done

    # 龙芯的 @tailwindcss/oxide 原生模块（内置插件 dsh-taiwind 依赖）
    install -Dm555 "${tailwindcss-oxide-loongarch64}/tailwindcss-oxide.linux-loong64-gnu.node" \
      "$app/resources/node_modules/@tailwindcss/oxide/tailwindcss-oxide.linux-loong64-gnu.node"

    cp -a "$official/usr/lib/${productName}/icons" "$app/icons"
    # 官方包里的桌面项文件名带空格（"DSH Tauri.desktop"）；这里统一改成应用名，并把启动命令换成包内绝对路径
    mkdir -p "$out/share/applications"
    for f in "$official"/usr/share/applications/*.desktop; do
      [ -f "$f" ] || { echo "官方离线包里没有桌面项" >&2; exit 1; }
      install -Dm644 "$f" "$out/share/applications/deepseek-harness-desktop.desktop"
    done
    substituteInPlace "$out/share/applications/deepseek-harness-desktop.desktop" \
      --replace-fail "Exec=deepseek-harness-desktop" "Exec=$out/bin/deepseek-harness-desktop"
    cp -a "$official/usr/share/icons/." "$out/share/icons/"

    runHook postInstall
  '';

  postFixup = ''
    # 依赖入口自愈（2026-12-16）：宿主按用户目录 ~/.local/share/dsh-tauri/dependencies.json
    # 里记录的绝对路径拉起内核（dsh）与 pnpm；Nix 下每次重打包路径都变，而已有安装记录的
    # 旧路径只要还在商店里就不会触发宿主的 healing——已有安装会一直用旧内核。上游把这两个
    # 字段设计为可覆盖（manifest 的 dependencies.dsh.overridable 为 true），这里在启动包装层
    # 做 Nix 路径适配：每次启动宿主前把 dsh/pnpm 两个键改写为当前包 resources 下的路径
    #（先按时间戳备份；JSON 无效或键缺失时原样保留并写一行日志；临时文件 + rename 原子替换）。
    cat > "$out/bin/.dsh-fixdeps" <<'FIXDEPS'
    #!__SHELL__
    PKG_ROOT='__PKG_ROOT__'
    JQ='__JQ__'
    DEPS_FILE="''${XDG_DATA_HOME:-$HOME/.local/share}/dsh-tauri/dependencies.json"
    log() { printf '[dsh-fixdeps] %s\n' "$*" >&2; }
    [ -f "$DEPS_FILE" ] || exit 0
    if ! "$JQ" -e 'type == "object"' "$DEPS_FILE" >/dev/null 2>&1; then
      log "skip: invalid JSON in $DEPS_FILE; left unchanged"
      exit 0
    fi
    if ! "$JQ" -e 'has("dsh") and has("pnpm")' "$DEPS_FILE" >/dev/null 2>&1; then
      log "skip: $DEPS_FILE lacks dsh or pnpm; left unchanged"
      exit 0
    fi
    want_dsh="$PKG_ROOT/lib/DSH Tauri/resources/dsh"
    want_pnpm="$PKG_ROOT/lib/DSH Tauri/resources/pnpm"
    have_dsh="$("$JQ" -r '.dsh // ""' "$DEPS_FILE" 2>/dev/null)" || exit 0
    have_pnpm="$("$JQ" -r '.pnpm // ""' "$DEPS_FILE" 2>/dev/null)" || exit 0
    if [ "$have_dsh" = "$want_dsh" ] && [ "$have_pnpm" = "$want_pnpm" ]; then
      exit 0
    fi
    backup="$DEPS_FILE.bak-$(date +%Y%m%d-%H%M%S)"
    if ! cp -p "$DEPS_FILE" "$backup"; then
      log "skip: cannot backup $DEPS_FILE"
      exit 0
    fi
    tmp="$(mktemp "$DEPS_FILE.tmp.XXXXXX")" || { log "skip: cannot create temp file"; exit 0; }
    if "$JQ" --arg dsh "$want_dsh" --arg pnpm "$want_pnpm" '.dsh = $dsh | .pnpm = $pnpm' "$DEPS_FILE" > "$tmp"; then
      chmod --reference="$DEPS_FILE" "$tmp" 2>/dev/null || true
      if ! mv -f "$tmp" "$DEPS_FILE"; then
        rm -f "$tmp"
        log "skip: cannot replace $DEPS_FILE"
        exit 0
      fi
      log "updated dsh/pnpm in $DEPS_FILE (backup: $backup)"
    else
      rm -f "$tmp"
      log "skip: JSON rewrite failed for $DEPS_FILE"
    fi
    exit 0
    FIXDEPS
    sed -i \
      -e "s|__SHELL__|${stdenv.shell}|g" \
      -e "s|__PKG_ROOT__|$out|g" \
      -e "s|__JQ__|${jq}/bin/jq|g" \
      "$out/bin/.dsh-fixdeps"
    chmod +x "$out/bin/.dsh-fixdeps"

    # 显卡栈由系统会话提供（/run/opengl-driver），这里只把 Electron 会按需 dlopen 的几类库
    # 和宿主的托盘图标库放进搜索路径
    #
    # 不默认关 GPU（Human 决定：要保留 GPU 模式）。2026-12-11 实测根因：Electron 43.7.7（龙芯社区版）的 GPU 进程在
    # Wayland 上把 Wayland 的 DMA-BUF native pixmap 导入成 EGLImage 时，撞上 Chromium NativePixmapEGLBinding 里的
    # 求值期检查（native_pixmap_egl_binding.cc:188 的 plane 数上限，以及 PushEGLIntOrDie 里 checked_cast<EGLint> 对
    # DMA-BUF offset / modifier 的检查）→ SIGILL；Chromium 会崩 3 次后退回软件渲染，图片区域变噪点（即「花屏」）。
    # 同一台机器改用 X11（经 XWayland）后端时 GPU 进程 0 崩溃，WebGL2 仍是硬件加速（ANGLE / AMD radeonsi），
    # 所以包装层默认给宿主传入 --ozone-platform=x11，走 XWayland 避开这条 Wayland 导入路径。
    # 想用原生 Wayland 的人用环境变量 TAURI_RUNTIME_ELECTRON_ARGS 覆盖即可（--set-default 不覆盖已有环境变量）。
    wrapProgram "$out/bin/deepseek-harness-desktop" \
      --run "$out/bin/.dsh-fixdeps" \
      --set-default TAURI_RUNTIME_ELECTRON_ARGS "--ozone-platform=x11" \
      --suffix LD_LIBRARY_PATH : ${lib.makeLibraryPath ([
        libGL
        libgbm
        libdrm
        vulkan-loader
        libxkbcommon
        alsa-lib
        pipewire
        libpulseaudio
      ] ++ [ libayatana-appindicator ])}
  '';

  meta = {
    description = "Desktop application for DeepSeek Harness (dsh) — LoongArch64 native build";
    homepage = "https://github.com/dsh-tauri/deepseek-harness-desktop";
    mainProgram = "deepseek-harness-desktop";
    platforms = [ "loongarch64-linux" ];
    sourceProvenance = with lib.sourceTypes; [
      fromSource
      binaryNativeCode
      binaryBytecode
    ];
    license = {
      # 上游是 MIT 加一条附加条款（LICENSE.details）：禁止用于商业性的二次开发；直接使用（含商业使用）不受限。
      # 不是 OSI 认可的开源许可证，所以按「非自由但可再分发」登记，在 flake 里用放开了 unfree 的包集实例化。
      shortName = "dsh-mit-ncsd";
      fullName = "MIT with Additional Terms — No Commercial Secondary Development (LICENSE + LICENSE.details)";
      url = "https://github.com/dsh-tauri/deepseek-harness-desktop/blob/v${version}/LICENSE.details";
      free = false;
      redistributable = true;
    };
  };
}
