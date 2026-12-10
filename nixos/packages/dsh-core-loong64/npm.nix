# @deepseek-ai/dsh 的纯 JS 内核本体：按锁文件（package-lock.json）用 npm ci 装进固定输出的派生项
#
# 为什么带锁文件：@deepseek-ai/dsh 在 npm 上没有随包发布锁文件，依赖全是版本范围。2026-12-10 实测：同一天下午和晚上
# 两次 `npm install` 装出来的树不一样（有依赖发了新版本），固定输出的哈希对不上，配方就「今天能编、明天编不过」。
# 现在用仓库里的 package-lock.json（从已发布的那棵树反推出来，钉住每个包的版本与校验值）+ `npm ci`，装出来的树不随时间变。
#
# 国内走 npmmirror 镜像；代理变量经 impureEnvVars 透传进构建环境（不设也能直连）。
# 不依赖 nixpkgs 的 fetchNpmDeps：它的可选原生依赖在龙芯上一个都装不上（os/cpu 不匹配会被 npm 跳过）。
# 原生部分分两处补：
#   - node-pty（龙芯同样没有预编译件）：./default.nix 里用 node-gyp 从源码编译；
#   - require-builtin、node-addon-system 两个平台包：./prebuilt/。
# 这里必须 --ignore-scripts（只取纯 JS）：固定输出里不允许出现任何商店路径引用，而 node-gyp
# 编出来的 .node 的 RPATH 必然指向 glibc / gcc 的商店路径（第一次构建实测被拒）。
#
# 布局：$out/lib/node_modules 是 npm 全局安装前缀的 lib 目录（node_modules/@deepseek-ai/dsh/…），与原来
# `npm install -g --prefix $out` 的布局相同。但两棵树并不逐字节一致（2026-12-11 实测）：npm ci 按锁文件装出 684 个包，
# 原来的全局安装装出 694 个（多出的 10 个是全局安装留下的多余包），所以这个固定输出的哈希是新的，下游的内核包和
# 桌面包也随之是新的一份（需要重新发布、重新装进系统）。npm ci 的本地安装还会多出 node_modules/.bin 和隐藏锁文件
# node_modules/.package-lock.json，全局安装没有这两样，这里删掉以保持布局一致。
{
  lib,
  stdenv,
  nodejs,
  cacert,
}:

let
  version = "0.2.3-alpha.2";
in
stdenv.mkDerivation {
  pname = "dsh-core-npm";
  inherit version;

  nativeBuildInputs = [
    nodejs
    # 构建环境里没有 NIX_SSL_CERT_FILE，node 自己找不到系统证书（第一次构建实测
    # UNABLE_TO_GET_ISSUER_CERT_LOCALLY），显式给它一份 CA 包
    cacert
  ];

  outputHashMode = "recursive";
  outputHash = "sha256-VFmI2hSX4NS6Ph17Uj6flygoEkGybWg21dUjs7ueJPY=";
  impureEnvVars = [
    "http_proxy"
    "https_proxy"
    "no_proxy"
    "HTTP_PROXY"
    "HTTPS_PROXY"
    "NO_PROXY"
  ];

  buildCommand = ''
    export HOME="$TMPDIR"
    export npm_config_cache="$TMPDIR/npm-cache"
    export npm_config_update_notifier=false npm_config_fund=false npm_config_audit=false
    export npm_config_registry="https://registry.npmmirror.com"
    export NODE_EXTRA_CA_CERTS="${cacert}/etc/ssl/certs/ca-bundle.crt"
    export SSL_CERT_FILE="${cacert}/etc/ssl/certs/ca-bundle.crt"

    # npm ci 要求 package.json 与锁文件在同一目录，并装到该目录的 node_modules
    env="$TMPDIR/env"
    mkdir -p "$env"
    cp "${./package.json}" "$env/package.json"
    cp "${./package-lock.json}" "$env/package-lock.json"
    ( cd "$env" && npm ci --ignore-scripts --no-audit --no-fund )

    # 改成全局安装前缀的布局，并去掉本地安装才有的两样东西（见文件头）
    mkdir -p "$out/lib"
    mv "$env/node_modules" "$out/lib/node_modules"
    rm -rf "$out/lib/node_modules/.bin" "$out/lib/node_modules/.package-lock.json"

    # 兜底自检：固定输出里（含二进制）不得残留任何商店路径
    if grep -rl -F "/nix/store/" "$out" >/dev/null 2>&1; then
      echo "固定输出里仍有商店路径引用：" >&2
      grep -rl -F "/nix/store/" "$out" | head -20 >&2
      exit 1
    fi
    test -f "$out/lib/node_modules/@deepseek-ai/dsh/lib/bin.js" || { echo "内核入口缺失"; exit 1; }
  '';

  meta = {
    description = "Pure-JS dsh core from npm, pinned by package-lock.json (LoongArch64-usable part)";
    platforms = [ "loongarch64-linux" ];
    license = lib.licenses.unfreeRedistributable;
    sourceProvenance = with lib.sourceTypes; [ binaryBytecode ];
  };
}
