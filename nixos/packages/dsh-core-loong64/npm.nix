# @deepseek-ai/dsh 的纯 JS 内核本体：用 npm 从仓库安装到固定输出的派生项里（龙芯可装的纯 JS 部分）
#
# 这是固定输出派生项（outputHash）：npm 仓库里的同版本 tarball 内容不变，结果就可复现。
# 国内走 npmmirror 镜像；代理变量经 impureEnvVars 透传进构建环境（不设也能直连）。
# 不依赖 nixpkgs 的 fetchNpmDeps：@deepseek-ai/dsh 没有随包发布锁文件，而且它的可选原生依赖
# 在龙芯上一个都装不上（os/cpu 不匹配会被 npm 跳过）。原生部分分两处补：
#   - node-pty（龙芯同样没有预编译件）：./default.nix 里用 node-gyp 从源码编译；
#   - require-builtin、node-addon-system 两个平台包：./prebuilt/。
# 这里必须 --ignore-scripts（只取纯 JS）：固定输出里不允许出现任何商店路径引用，而 node-gyp
# 编出来的 .node 的 RPATH 必然指向 glibc / gcc 的商店路径（第一次构建实测被拒）。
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
  outputHash = "sha256-zhzuFeKbCaFgHu5hxdZDT9T98U1yCKurBSK2HsCeUy8=";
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
    mkdir -p "$out"
    npm install -g --prefix "$out" --ignore-scripts "@deepseek-ai/dsh@${version}"
    # 带解释器路径的启动脚本不在 NixOS 上直接可用；桌面壳只用包目录
    rm -rf "$out/bin"
    # 兜底自检：固定输出里（含二进制）不得残留任何商店路径
    if grep -rl -F "/nix/store/" "$out" >/dev/null 2>&1; then
      echo "固定输出里仍有商店路径引用：" >&2
      grep -rl -F "/nix/store/" "$out" | head -20 >&2
      exit 1
    fi
  '';

  meta = {
    description = "Pure-JS dsh core from npm (LoongArch64-usable part)";
    platforms = [ "loongarch64-linux" ];
    license = lib.licenses.unfreeRedistributable;
    sourceProvenance = with lib.sourceTypes; [ binaryBytecode ];
  };
}
