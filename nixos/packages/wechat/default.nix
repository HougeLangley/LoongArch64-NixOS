# 微信 Linux 版（官方 LoongArch64 包重打包，经 liblol 旧世界兼容层启动）—— #30 调研 → #34 落地，装在 heavy 变体
#
# 来源：nixpkgs pkgs/by-name/we/wechat/linux.nix（MIT），逐行沿用它的解包 / autoPatchelf / 包装逻辑，
# 只把来源换成腾讯官方发布页 https://linux.weixin.qq.com 的 LoongArch .deb（与 nixpkgs 现有 x86_64 / arm64
# 条目同为 4.1.13.29）。上游 nixpkgs 的 sources.json 没有 loongarch64-linux，所以原包在龙芯上直接 throw。
{
  lib,
  stdenv,
  stdenvNoCC,
  fetchurl,

  # native
  autoPatchelfHook,
  dpkg,
  makeShellWrapper,
  wrapGAppsHook3,

  # runtime
  alsa-lib,
  at-spi2-core,
  bzip2,
  cairo,
  cups,
  dbus,
  expat,
  fontconfig,
  glib,
  gtk3,
  libredirect,
  libice,
  libsm,
  libx11,
  libxcomposite,
  libxcursor,
  libxdamage,
  libxext,
  libxfixes,
  libxrandr,
  libglvnd,
  libjack2,
  libpulseaudio,
  libsecret,
  libxcb,
  libxcb-keysyms,
  libxkbcommon,
  mesa,
  nspr,
  nss,
  pango,
  pciutils,
  pipewire,
  systemd,
  util-linuxMinimal,
  wayland,
  which,
  xdg-utils,
  xkeyboard-config,
  zlib,

  # 旧世界 ABI 兼容运行时（#34）
  liblol,
}:
let
  # 龙芯特有：官方包里部分 VLC 插件把动态加载器写进 DT_NEEDED（NEEDED ld.so.1，readelf 实取），
  # 而 nixpkgs 的 glibc 把加载器命名为 ld-linux-loongarch-lp64d.so.1，autoPatchelf 找不到 ld.so.1 就失败。
  # 加载器本身就是可被 dlopen/链接的共享对象，这里给它补一个 ld.so.1 的名字。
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
# ---- loongarch64 来源（#30 原型：上游官方龙芯包，版本与 nixpkgs 现有 x86_64/arm64 条目相同）----
sources = {
  loongarch64-linux = {
    version = "4.1.13.29";
    src = {
      url = "https://dldir1v6.qq.com/weixin/Universal/Linux/WeChatLinux_LoongArch.deb";
      # 2026-11-29 目标机下载后 sha256sum → SRI（215360316 字节）
      hash = "sha256-r0SQDdvExmB+YvPZ0mqovVDaVsQ++wdz2FI/Q9unD/o=";
    };
  };
};
source =
  sources.${stdenvNoCC.hostPlatform.system}
    or (throw "wechat: Unsupported system: ${stdenvNoCC.hostPlatform.system}");
in

stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "wechat";
  inherit (source) version;

  # Try upstream first as Wayback Machine is slow in China (where most users are located)
  src = fetchurl { inherit (source.src) url hash; };

  strictDeps = true;
  __structuredAttrs = true;

  nativeBuildInputs = [
    autoPatchelfHook
    dpkg
    makeShellWrapper
    wrapGAppsHook3
  ];

  buildInputs = [
    (lib.getLib stdenv.cc.cc) # for libatomic, libstdc++
    ldsoCompat # NEEDED ld.so.1（见上）

    dbus
    glib
    systemd # for libudev

    at-spi2-core
    cairo
    fontconfig
    gtk3
    libxkbcommon
    xkeyboard-config
    pango

    libice
    libsm
    libx11
    libxcomposite
    libxcursor
    libxdamage
    libxext
    libxfixes
    libxrandr
    libxcb
    libxcb-keysyms

    wayland

    libglvnd
    mesa # for libgbm

    alsa-lib
    libjack2
    libpulseaudio
    pipewire

    cups

    nspr
    nss

    bzip2
    expat
    zlib
  ];

  runtimeDependencies = [
    ldsoCompat
    alsa-lib
    gtk3
    libglvnd
    libpulseaudio
    libsecret
    libxcursor
    pciutils
    pipewire
    systemd
    wayland
  ];

  installPhase = ''
    runHook preInstall

    mkdir -p "$out/bin"
    cp -r opt "$out/"
    cp -r usr/share "$out/"

    substituteInPlace "$out/share/applications/wechat.desktop" \
      --replace-fail "/usr/bin/wechat" "wechat"

    substituteInPlace "$out/share/applications/com.tencent.wechatappex.desktop" \
      --replace-fail "/opt/wechat/RadiumWMPF/runtime/WeChatAppEx" "$out/opt/wechat/RadiumWMPF/runtime/WeChatAppEx"

    sed -i 's|^Icon=.*|Icon=wechat|' "$out/share/applications/wechat.desktop"

    runHook postInstall
  '';

  dontWrapGApps = true;

  preFixup = ''
    mkdir -p "$out/bin"

    makeShellWrapper "$out/opt/wechat/wechat" "$out/bin/wechat" \
      "''${gappsWrapperArgs[@]}" \
      --suffix PATH : "${
        lib.makeBinPath [
          dbus
          glib
          which
          xdg-utils
        ]
      }" \
      --prefix LD_PRELOAD : "${lib.getLib libredirect}/lib/libredirect.so" \
      --prefix NIX_REDIRECTS : "/usr/bin/lsblk=${lib.getExe' util-linuxMinimal "lsblk"}" \
      --set XKB_CONFIG_ROOT "${xkeyboard-config}/share/X11/xkb" \
      --set XLOCALEDIR "${libx11}/share/X11/locale" \
      --set-default QT_AUTO_SCREEN_SCALE_FACTOR 1 \
      --run '
        if [ -z "''${QT_QPA_PLATFORM:-}" ]; then
          if [ -n "''${WAYLAND_DISPLAY:-}" ] || [ "''${XDG_SESSION_TYPE:-}" = wayland ]; then
            export QT_QPA_PLATFORM=wayland
            export QT_IM_MODULE=text-input-unstable-v3
          else
            export QT_QPA_PLATFORM=xcb

            case "''${XMODIFIERS:-}" in
              *@im=fcitx*)
                export QT_IM_MODULE=fcitx
                export GTK_IM_MODULE=fcitx
                ;;
              *@im=ibus*)
                export QT_IM_MODULE=ibus
                export GTK_IM_MODULE=ibus
                export IBUS_USE_PORTAL=1
                ;;
            esac
          fi
        fi
      '
  '';

  postFixup = ''
    # ANGLE loads libGL.so.1 and libEGL.so.1 dynamically from the GPU process.
    patchelf --add-needed "${libglvnd}/lib/libGL.so.1" \
      --add-needed "${libglvnd}/lib/libEGL.so.1" \
      "$out/opt/wechat/RadiumWMPF/runtime/WeChatAppEx"

    # WMPF and VLC both ship libffmpeg.so, but WMPF requires its own ABI.
    patchelf --replace-needed \
      libffmpeg.so \
      "$out/opt/wechat/RadiumWMPF/runtime/libffmpeg.so" \
      "$out/opt/wechat/RadiumWMPF/runtime/WeChatAppEx"
  '';

  passthru = {
    inherit sources source;
  };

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
    echo "liblol: $(patchelf --print-interpreter "$out/opt/wechat/wechat")"
'';

  meta = {
    description = "Messaging and calling app (official LoongArch64 build)";
    homepage = "https://www.wechat.com/en/";
    downloadPage = "https://linux.weixin.qq.com/en";
    license = lib.licenses.unfree;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    mainProgram = "wechat";
    platforms = [ "loongarch64-linux" ];
  };
})
