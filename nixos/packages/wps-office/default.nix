# WPS Office（官方 LoongArch64 包重打包，经 liblol 旧世界兼容层启动）—— #30 调研 → #34 落地，装在 heavy 变体（Human 拍板用 365 官方版）
# 来源：nixpkgs pkgs/by-name/wp/wpsoffice/package.nix（MIT），逐行沿用解包 / autoPatchelf / 包装逻辑，只换来源与平台。
# 注意：官方龙芯包是"旧世界" ABI 构建（引用 GLIBC_2.0/2.2/2.27，解释器 /lib64/ld.so.1），
# 运行需要 liblol（内核模块 la_ow_syscall + 用户空间预加载库），见 docs/11 与 packages/{la-ow-syscall,liblol}。
{
  lib,
  stdenv,
  stdenvNoCC,
  dpkg,
  autoPatchelfHook,
  alsa-lib,
  at-spi2-core,
  libtool,
  libxkbcommon,
  nspr,
  libgbm,
  libtiff,
  udev,
  gtk3,
  libxv,
  libxtst,
  libxdamage,
  cups,
  pango,
  runCommandLocal,
  curl,
  qt5,
  coreutils,
  cacert,
  libjpeg,
  libxml2,
  # ---- 365 版（12.1.2）比 11.1 版多出的组件所需的库（目标机 autoPatchelf 实测 11 个未满足依赖）----
  libnotify,
  libpulseaudio,
  udisks2,
  libsForQt5,
  gsettings-qt,
  libde265,
  libcanberra-gtk3,
  # 旧世界 ABI 兼容运行时（#34）
  liblol,
}:
let
  # 官方 LoongArch64 包：WPS 365 下载页（https://365.wps.cn/download365 → Linux → LoongArch）的 deb；
  # linux.wps.cn 个人版页面只列 amd64。2026-11-29 目标机下载（直连）后 sha256sum → SRI（926480474 字节）
  pkgVersion = "12.1.2.25882.AK.preread.sw";
  url = "https://pubwps-wps365-obs.wpscdn.cn/download/Linux/25882/wps-office_${pkgVersion}.365_667352_loongarch64.deb";
  hash = "sha256-oIyDqTQLj9J7vyDFkS28GlfLiyyg5AmdOEuYH2kibCY=";
  # 龙芯旧世界包把动态加载器写进 DT_NEEDED（NEEDED ld.so.1），nixpkgs glibc 的加载器叫 ld-linux-loongarch-lp64d.so.1
  ldsoCompat = stdenvNoCC.mkDerivation {
    pname = "glibc-ld.so.1-loongarch64";
    version = "1";
    dontUnpack = true;
    dontBuild = true;
    installPhase = ''
      runHook preInstall
      mkdir -p $out/lib
      ln -s ${stdenv.cc.libc}/lib/ld-linux-loongarch-lp64d.so.1 $out/lib/ld.so.1
      runHook postInstall
    '';
    meta.platforms = [ "loongarch64-linux" ];
  };
in
stdenv.mkDerivation rec {
  pname = "wpsoffice";
  version = pkgVersion;

  src =
    runCommandLocal "wps-office_${version}_loongarch64.deb"
      {
        outputHashMode = "flat"; # 上游是 recursive（NAR 哈希）；这里 hash 填的是文件本身的 sha256，所以用 flat
        outputHashAlgo = "sha256";
        outputHash = hash;

        nativeBuildInputs = [
          curl
          coreutils
        ];

        impureEnvVars = lib.fetchers.proxyImpureEnvVars;
        SSL_CERT_FILE = "${cacert}/etc/ssl/certs/ca-bundle.crt";
      }
      ''
        # 这个 CDN 会中途断流（curl 18: end of response with N bytes missing，经代理约 21 MB、直连约 500 MB 处），
        # 且对 HTTP/2 直接 TLS 报错；整文件重试不可靠，改用断点续传循环（服务器支持 Range，实测 206）
        for i in $(seq 1 40); do
          curl --http1.1 -sS -C - --connect-timeout 30 -o "$out.part" "${url}" && break
          echo "wps fetch: attempt $i failed (rc=$?), resuming in 5s" >&2
          sleep 5
        done
        mv "$out.part" "$out"
      '';

  unpackCmd = "dpkg -x $src .";
  sourceRoot = ".";

  nativeBuildInputs = [
    dpkg
    autoPatchelfHook
  ];

  buildInputs = [
    ldsoCompat # NEEDED ld.so.1（见上）
    libnotify
    libpulseaudio
    udisks2
    libsForQt5.poppler # libpoppler-qt5.so.1
    gsettings-qt
    libde265
    libcanberra-gtk3
    alsa-lib
    at-spi2-core
    libtool
    libjpeg
    libxkbcommon
    nspr
    libgbm
    libtiff
    udev
    gtk3
    qt5.qtbase
    libxdamage
    libxtst
    libxv
  ];

  dontWrapQtApps = true;

  runtimeDependencies = map lib.getLib [
    cups
    pango
  ];

  autoPatchelfIgnoreMissingDeps = [
    # distribution is missing libkappessframework.so
    "libkappessframework.so"
    # UOS / 深度的文件管理器库（打印菜单插件用），nixpkgs 没有，属可选功能
    "libpeony.so.3"
    # qt4 support is deprecated
    "libQtCore.so.4"
    "libQtNetwork.so.4"
    "libQtXml.so.4"
  ];

  installPhase = ''
    runHook preInstall
    prefix=$out/opt/kingsoft/wps-office
    mkdir -p $out
    cp -r opt $out
    cp -r usr/* $out
    # deb 里有悬空链接（office6/libbz2.so → 不存在的 libbz2.so.1.0）；NixOS 的 noBrokenSymlinks 检查会拦，
    # 这些库由 autoPatchelf 按需从 nixpkgs 解析，直接清掉所有悬空链接
    find $out -xtype l -delete
    for i in wps wpp et wpspdf; do
      substituteInPlace $out/bin/$i \
        --replace /opt/kingsoft/wps-office $prefix
    done
    for i in $out/share/applications/*;do
      substituteInPlace $i \
        --replace /usr/bin $out/bin
    done
    runHook postInstall
  '';

  preFixup = ''
    # The following libraries need libtiff.so.5, but nixpkgs provides libtiff.so.6
    patchelf --replace-needed libtiff.so.5 libtiff.so $out/opt/kingsoft/wps-office/office6/{libpdfmain.so,libqpdfpaint.so,qt/plugins/imageformats/libqtiff.so,addons/pdfbatchcompression/libpdfbatchcompressionapp.so} 2>/dev/null || true
    patchelf --add-needed libtiff.so $out/opt/kingsoft/wps-office/office6/libwpsmain.so 2>/dev/null || true
    # Fix: Wrong JPEG library version: library is 62, caller expects 80
    patchelf --add-needed libjpeg.so $out/opt/kingsoft/wps-office/office6/libwpsmain.so 2>/dev/null || true
    # dlopen dependency
    patchelf --add-needed libudev.so.1 $out/opt/kingsoft/wps-office/office6/addons/cef/libcef.so 2>/dev/null || true

    # Fix libxml2 breakage. See https://github.com/NixOS/nixpkgs/pull/396195#issuecomment-2881757108
    mkdir -p "$out/lib"
    ln -s "${lib.getLib libxml2}/lib/libxml2.so" "$out/lib/libxml2.so.2"
  '';

  # doInstallCheck 为 false 时 installCheck 阶段整个被跳过（第一轮实测：改写块没执行）；没有 Makefile，阶段本身不做别的事
  doInstallCheck = true;
  postInstallCheck = ''
    # ---- 旧世界 ABI 接入（#30/#34）：让整个包走 liblol 的加载器与预加载库 ----
    # 官方龙芯包是"旧世界"构建（引用 GLIBC_2.27 等旧符号版本、解释器 /lib64/ld.so.1），新世界 glibc 直接运行会报
    # `version 'GLIBC_2.27' not found`。AOSC 的 liblol 提供兼容加载器 preload/ld.so.1 与一套预加载库。
    # 做法：对包内每个 ELF——可执行文件把解释器改成 liblol 的加载器（这样应用自己拉起的子进程也走它，
    # QQ/微信/WPS 都是多进程），所有动态库把 liblol 的 preload 目录放到 RUNPATH 最前（libc.so.6 等优先用
    # liblol 的副本；其余依赖仍由上面 autoPatchelf 设好的 nixpkgs 路径提供）。
    # 放在 installCheck 阶段是因为 autoPatchelf 在 postFixup 钩子里运行，会在它之后再改写解释器。
    # 旧世界系统调用由内核模块 la_ow_syscall 提供（见 modules/kernel.nix），没有它这些程序会在启动后退出。
    lolPre="${liblol}/preload"
    find "$out" -type f -print0 | xargs -0 -P "$NIX_BUILD_CORES" -I{} sh -c '
      f="$1"
      head -c 4 "$f" 2>/dev/null | grep -q "ELF" || exit 0
      interp=$(patchelf --print-interpreter "$f" 2>/dev/null || true)
      rpath=$(patchelf --print-rpath "$f" 2>/dev/null || true)
      newrpath="$0''${rpath:+:$rpath}"
      if [ -n "$interp" ]; then
        patchelf --set-interpreter "$0/ld.so.1" --set-rpath "$newrpath" "$f"
      elif [ -n "$rpath" ]; then
        patchelf --set-rpath "$newrpath" "$f"
      fi
    ' "$lolPre" {}
    # 记录：确认主程序已走 liblol 加载器
    echo "liblol: $(patchelf --print-interpreter "$out/opt/kingsoft/wps-office/office6/wps")"
'';

  meta = {
    description = "Office suite, formerly Kingsoft Office";
    homepage = "https://www.wps.com";
    platforms = [ "loongarch64-linux" ];
    sourceProvenance = with lib.sourceTypes; [ binaryNativeCode ];
    hydraPlatforms = [ ];
    license = lib.licenses.unfree;
    maintainers = with lib.maintainers; [
      mlatus
      th0rgal
      wineee
      pokon548
    ];
  };
}
