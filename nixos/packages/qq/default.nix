# QQ Linux 版（官方 LoongArch64 包重打包，经 liblol 旧世界兼容层启动）—— #30 调研 → #34 落地，装在 heavy 变体
#
# 来源：nixpkgs pkgs/by-name/qq/qq/package.nix（MIT），逐行沿用它的签名下载 / dpkg 解包 / autoPatchelf / 包装逻辑，
# 只把来源换成腾讯官方 https://im.qq.com/linuxqq 「LoongArch版下载」的 .deb（im.qq.com/rainbow/linuxQQDownload）。
# 上游 nixpkgs 的 sources.nix 没有 loongarch64-linux，所以原包在龙芯上直接 throw "Unsupported system"。
{
  alsa-lib,
  libuuid,
  cups,
  dpkg,
  cacert,
  curl,
  jq,
  glib,
  libssh2,
  gtk3,
  lib,
  libayatana-appindicator,
  libdrm,
  libgcrypt,
  libkrb5,
  libnotify,
  libgbm,
  libpulseaudio,
  libGL,
  nss,
  libxdamage,
  systemdLibs,
  runCommandLocal,
  stdenv,
  stdenvNoCC,
  undmg,
  at-spi2-core,
  autoPatchelfHook,
  writeShellScript,
  makeShellWrapper,
  wrapGAppsHook3,
  # 旧世界 ABI 兼容运行时（#34）
  liblol,
  commandLineArgs ? "",
  disableAutoUpdate ? true,
}:

let
  # 龙芯特有：官方包的主程序与多个 .so 把动态加载器写进 DT_NEEDED（NEEDED ld.so.1，readelf 实取），
  # 而 nixpkgs 的 glibc 把加载器命名为 ld-linux-loongarch-lp64d.so.1，autoPatchelf 找不到就失败。
  # 加载器本身就是共享对象，这里给它补一个 ld.so.1 的名字（与 packages/wechat 同一处理）。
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
  fetchqq =
    {
      url,
      hash,
    }:
    runCommandLocal (baseNameOf url)
      {
        outputHash = hash;
        outputHashMode = "flat";
        nativeBuildInputs = [
          curl
          jq
          cacert
        ];
      }
      ''
        # https://github.com/flathub/com.qq.QQ/issues/274#issuecomment-5512982615
        signedUrl=$(
          curl -fsS --retry 3 -X POST "https://im.qq.com/http2rpc/gotrpc/noauth/trpc.qqntv2.urlsign.UrlSign/GetSign" \
            -H "Content-Type: application/json" \
            -H 'x-oidb: {"uint32_command":"0x9b8e","uint32_service_type":1}' \
            -d "{\"url\":\"${url}\"}" | jq -er '.data.url'
        )
        curl -fL --retry 3 -o "$out" "$signedUrl"
      '';
  # ---- loongarch64 来源（#30 原型）：腾讯官方 LoongArch 版 .deb，与 nixpkgs 现有 x86_64 / arm64 条目同系列 3.2.35 ----
  # URL 来自 im.qq.com 的下载配置 https://im.qq.com/rainbow/linuxQQDownload 的 loongarchDownloadUrl 系列（同一发布目录 816b3c79）；
  # 下载走上面的签名 RPC（腾讯要求签名 URL，直连 403）。2026-11-29 目标机下载后 sha256sum → SRI（181810658 字节）。
  sources = {
    loongarch64-linux = {
      version = "3.2.35-2026-11-03";
      url = "https://qqdl.gtimg.cn/qqfile/QQNTV2/9.9.37/release/816b3c79/QQ_3.2.35_261103_loongarch64_01.deb";
      hash = "sha256-5B3Pz2cpYQ5duaUJCWT7AfRIf4XyeFgwHwydPu50fVg=";
    };
  };
  source =
    sources.${stdenv.hostPlatform.system}
      or (throw "Unsupported system: ${stdenv.hostPlatform.system}");
  pname = "qq";
  version = source.version;
  src = fetchqq {
    inherit (source) url hash;
  };
  passthru = {
    inherit sources;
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
    echo "liblol: $(patchelf --print-interpreter "$out/opt/QQ/qq")"
'';

  meta = {
    homepage = "https://im.qq.com/index/";
    description = "Messaging app";
    platforms = [ "loongarch64-linux" ];
    license = lib.licenses.unfree;
    sourceProvenance = with lib.sourceTypes; [ binaryNativeCode ];
    maintainers = with lib.maintainers; [
      bot-wxt1221
      fee1-dead
      prince213
      ryan4yin
    ];
  };
in
if stdenv.hostPlatform.isDarwin then
  stdenv.mkDerivation {
    inherit
      pname
      version
      src
      passthru
      meta
      ;

    nativeBuildInputs = [ undmg ];
    sourceRoot = ".";

    installPhase = ''
      runHook preInstall

      mkdir -p $out/Applications
      cp -a QQ.app $out/Applications

      runHook postInstall
    '';
  }
else
  stdenv.mkDerivation {
    inherit
      pname
      version
      src
      passthru
      meta
      postInstallCheck # 旧世界 ABI 接入（见 let 里的定义，只用于 Linux 分支）
      doInstallCheck
      ;

    nativeBuildInputs = [
      autoPatchelfHook
      makeShellWrapper
      wrapGAppsHook3
      dpkg
    ];

    buildInputs = [
    ldsoCompat # NEEDED ld.so.1（见上）
      alsa-lib
      at-spi2-core
      cups
      glib
      gtk3
      libdrm
      libpulseaudio
      libgcrypt
      libkrb5
      libgbm
      nss
      libxdamage
    ];

    dontWrapGApps = true;

    runtimeDependencies = map lib.getLib [
    ldsoCompat
      systemdLibs
      libkrb5
    ];

    installPhase =
      let
        versionConfigScript = writeShellScript "qq-version-config.sh" ''
          set -e

          if [[ -z "$INTERNAL_VERSION" ]]; then
            echo "INTERNAL_VERSION is not set, skipping version config management"
            exit 0
          fi

          CONFIG_PATH="$HOME/.config/QQ/versions/config.json"
          CONFIG_DIR="$(dirname "$CONFIG_PATH")"

          if [[ ! -f "$CONFIG_PATH" ]]; then
            if [[ ! -d "$CONFIG_DIR" ]]; then
              echo "Creating QQ version config directory at $CONFIG_DIR"
              mkdir -p "$CONFIG_DIR"
            fi
          else
            baseVersion=$(sed -n 's/.*"baseVersion"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$CONFIG_PATH")
            currentVersion=$(sed -n 's/.*"curVersion"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$CONFIG_PATH")

            # Here we assert that the buildId is the same as baseVersion's buildId and skip checking it separately
            if [[ "$baseVersion" == "$INTERNAL_VERSION" && "$currentVersion" == "$INTERNAL_VERSION" ]]; then
              echo "Version config file already up to date"

              if [[ -w "$CONFIG_PATH" ]]; then
                echo "Making existing version config file read-only"
                chmod u-w "$CONFIG_PATH"
              fi

              exit 0
            fi

            if [[ ! -w "$CONFIG_PATH" ]]; then
              echo "Making existing version config file writable temporarily"
              chmod u+w "$CONFIG_PATH"
            fi
          fi

          cat > "$CONFIG_PATH" << EOF
          {
            "_comment": "This file is managed by the qq-version-config.sh to disable auto updates, do not edit it manually. Set the `disableAutoUpdate` option to false to disable this behavior.",
            "baseVersion": "$INTERNAL_VERSION",
            "curVersion": "$INTERNAL_VERSION",
            "buildId": "''${INTERNAL_VERSION##*-}"
          }
          EOF

          chmod u-w "$CONFIG_PATH"
        '';
      in
      ''
        runHook preInstall

        mkdir -p $out/bin
        cp -r opt $out/opt
        cp -r usr/share $out/share
        substituteInPlace $out/share/applications/qq.desktop \
          --replace-fail "Exec=/opt/QQ/qq" "Exec=qq" \
          --replace-fail "Icon=/usr/share/icons/hicolor/512x512/apps/qq.png" "Icon=qq"
        makeShellWrapper $out/opt/QQ/qq $out/bin/qq \
          --prefix XDG_DATA_DIRS : "$GSETTINGS_SCHEMAS_PATH" \
          --prefix LD_PRELOAD : "${lib.makeLibraryPath [ libssh2 ]}/libssh2.so.1" \
          --prefix LD_LIBRARY_PATH : "${
            lib.makeLibraryPath [
              libGL
              libuuid
            ]
          }" \
          --add-flags "\''${NIXOS_OZONE_WL:+\''${WAYLAND_DISPLAY:+--ozone-platform=wayland --enable-features=WaylandWindowDecorations --enable-wayland-ime=true --wayland-text-input-version=3}}" \
          --add-flags ${lib.escapeShellArg commandLineArgs} \
          "''${gappsWrapperArgs[@]}" ${lib.optionalString disableAutoUpdate ''
            \
            --set INTERNAL_VERSION "$(sed -n 's/.*"version"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' $out/opt/QQ/resources/app/package.json)" \
            --run '${versionConfigScript} || true'
          ''}

        # https://aur.archlinux.org/cgit/aur.git/commit/?h=linuxqq&id=f7644776ee62fa20e5eb30d0b1ba832513c77793
        # 龙芯官方包里没有这个文件（x86 包有），容错删除
        rm -rf $out/opt/QQ/resources/app/libssh2.so.1

        # https://github.com/microcai/gentoo-zh/commit/06ad5e702327adfe5604c276635ae8a373f7d29e
        ln -s ${libayatana-appindicator}/lib/libayatana-appindicator3.so \
          $out/opt/QQ/libappindicator3.so

        ln -s ${libnotify}/lib/libnotify.so \
          $out/opt/QQ/libnotify.so

        runHook postInstall
      '';
  }
