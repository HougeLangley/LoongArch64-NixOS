# v2rayA —— 官方上游最新 release 的 Nix 打包（覆盖 nixpkgs 的 2.2.7.5）
#
# 来源：github.com/v2rayA/v2rayA 官方仓库 tag v2.5.16（2026-11-18 发布；2026-11-28 用 GitHub API
# 实取为当时最新 release）。表达式结构沿用 nixpkgs pkgs/by-name/v2/v2raya/package.nix（AGPL-3.0），
# 按 2.5.x 的源码布局改动：
#   1. 仓库拆成 core/（v2raya-core：基于 xray-core 合并编译，MPL-2.0，module github.com/v2rayA/v2raya-core，
#      go 1.27）、service/（v2rayA 守护进程，module github.com/v2rayA/v2rayA，go 1.26）、gui/（yarn 前端）；
#   2. 2.5.x **只支持自带的 v2raya_core**，不再调用外部 v2ray/xray 二进制（service/kernel/v2ray/where/where.go：
#      "Since v2rayA now only supports v2raya_core"），所以这个包同时产出 bin/v2rayA 与 bin/v2raya_core，
#      对应上游 README「core of the same version next to v2rayA or in PATH；packages ship both」；
#   3. 构建参数照上游 build.sh / .github/workflows/_build_binaries.yml：两个 go build 都 -trimpath，
#      ldflags 分别 -X github.com/v2rayA/v2rayA/conf.Version=<版本> 与 -X main.Version=<版本>，-s -w。
#
# 与 NixOS 模块的兼容：nixos/modules/services/networking/v2raya.nix 会调用 package.override { v2ray = cliPackage; }，
# 这里保留 v2ray 参数但**不再使用**（2.5.x 不需要外部核心），只为让模块的 override 不报错。
{
  lib,
  stdenv,
  buildGoModule,
  fetchFromGitHub,
  fetchYarnDeps,
  yarnConfigHook,
  yarnBuildHook,
  nodejs,
  makeWrapper,
  runCommand,
  v2ray-geoip,
  v2ray-domain-list-community,
  # 仅作 NixOS 模块兼容占位：2.5.x 自带核心，不使用
  v2ray ? null,
}:

let
  version = "2.5.16";

  src = fetchFromGitHub {
    owner = "v2rayA";
    repo = "v2rayA";
    tag = "v${version}";
    # 上游 gui/yarn.lock 里 7 条 URL 指向 npmmirror；nixpkgs 惯例改回 yarnpkg（只改下载源不改代码）
    postFetch = ''
      sed -i -e 's#https://registry.npmmirror.com#https://registry.yarnpkg.com#g' $out/gui/yarn.lock
    '';
    # 2026-11-28 目标机实算：下载 tag 压缩包 → 去顶层目录 → 执行上面的 sed → nix hash path
    hash = "sha256-+nqGhb3cOH/gwdRl41FQ6nsYTiS4uia960MKDox3QaQ=";
  };

  # 前端：yarn 构建的静态文件，构建后复制进 service/server/router/web（与上游 build.sh 一致）
  web = stdenv.mkDerivation {
    pname = "v2raya-web";
    inherit version src;
    sourceRoot = "${src.name}/gui";

    offlineCache = fetchYarnDeps {
      yarnLock = "${src}/gui/yarn.lock";
      hash = "sha256-7HAmziWqrJ3uASgN/CCMdBHxBAOk6O30z3KJ3QCNMM8=";
    };

    env.OUTPUT_DIR = placeholder "out";

    nativeBuildInputs = [
      yarnConfigHook
      yarnBuildHook
      nodejs
    ];
  };

  # 自带核心：v2raya_core（上游 CI：cd core && go build -trimpath ./main，ldflags -X main.Version）
  v2raya-core = buildGoModule {
    pname = "v2raya-core";
    inherit version src;
    sourceRoot = "${src.name}/core";

    vendorHash = "sha256-0jMl0unNB5Atau+yKO7n4bR/Y1qzOKSG16S0Cu4lDz8=";

    ldflags = [
      "-s"
      "-w"
      "-X main.Version=${version}"
    ];

    subPackages = [ "./main" ];

    postInstall = ''
      mv $out/bin/main $out/bin/v2raya_core
    '';
  };

  # geoip.dat（v2ray-geoip）和 geosite.dat（v2ray-domain-list-community）在 nixpkgs 里分属两个包，
  # 合成一个目录交给 v2rayA：2.5.x 的 service 读 V2RAY_LOCATION_ASSET（service/kernel/v2ray/asset/asset.go
  # GetV2rayLocationAssetOverride），再作为 XRAY_LOCATION_ASSET 传给 v2raya_core；不设的话 v2rayA 会在
  # 运行时目录里自己下载/链接 dat 文件（首次运行需要联网）。这里提供离线可用的数据，不让它下载。
  assetsDir = runCommand "v2raya-assets" { } ''
    mkdir -p $out
    ln -s ${v2ray-geoip}/share/v2ray/geoip.dat $out/geoip.dat
    ln -s ${v2ray-domain-list-community}/share/v2ray/geosite.dat $out/geosite.dat
  '';
in
buildGoModule {
  pname = "v2raya";
  inherit version src;
  sourceRoot = "${src.name}/service";

  vendorHash = "sha256-PE36aAmvazZVsFCmkYfEQe05/pWiE4CiEgtVnVBqqEs=";

  ldflags = [
    "-s"
    "-w"
    "-X github.com/v2rayA/v2rayA/conf.Version=${version}"
  ];

  subPackages = [ "." ];

  nativeBuildInputs = [ makeWrapper ];

  preBuild = ''
    cp -a ${web} server/router/web
  '';

  postInstall = ''
    # 核心与主程序同目录：v2rayA 启动时在自身旁边或 PATH 里找 v2raya_core
    ln -s ${v2raya-core}/bin/v2raya_core $out/bin/v2raya_core

    install -Dm 444 ../install/universal/v2raya.desktop -t $out/share/applications
    install -Dm 444 ../install/universal/v2raya.png -t $out/share/icons/hicolor/512x512/apps
    substituteInPlace $out/share/applications/v2raya.desktop \
      --replace-fail 'Icon=/usr/share/icons/hicolor/512x512/apps/v2raya.png' 'Icon=v2raya'

    # 资产目录：service 读到 V2RAY_LOCATION_ASSET 后会把它作为 XRAY_LOCATION_ASSET 传给 v2raya_core
    # （core 是符号链接，wrapProgram 对它无效，也不需要——环境由 service 传给子进程）
    wrapProgram $out/bin/v2rayA \
      --set V2RAY_LOCATION_ASSET ${assetsDir}
  '';

  passthru = {
    inherit web;
    core = v2raya-core;
  };

  meta = {
    description = "Linux web GUI client of Project V which supports V2Ray, Xray, SS, SSR, Trojan and Pingtunnel (with its own xray-based v2raya_core)";
    homepage = "https://github.com/v2rayA/v2rayA";
    mainProgram = "v2rayA";
    license = lib.licenses.agpl3Only;
    platforms = lib.platforms.linux;
  };
}
