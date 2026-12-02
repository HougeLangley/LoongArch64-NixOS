# linux 跟随 kernel.org stable 的最新补丁版（#62 自动更新管线的演示包；输出名 linux-kernel-org / linuxPackages-kernel-org）
#
# 为什么需要它：loong-master 的 nixpkgs 里 linuxPackages_latest 来自自动生成的 kernels-org.json，更新有滞后
# （2026-12-02 实测：kernel.org stable 已是 7.3.7，nixpkgs 仍钉 7.3.6）。本包用 argsOverride 把 mainline.nix 的
# 版本/源码换成 kernel.org 当前 stable，其余（补丁集、构建脚本、龙芯相关配置）全部沿用 nixpkgs 的 7.3 分支表达式——
# 这就是"更新 = 改版本号 + 源码哈希"，补丁集适用性由构建本身验证。
#
# 版本与哈希由 nixos/cache-node/check-updates.sh 巡检、人工放行后改这里（内核属于高风险包类，默认不自动构建，
# 见 docs/14）。哈希来源：https://cdn.kernel.org/pub/linux/kernel/v7.x/sha256sums.asc（GPG 签名的清单）。
{
  lib,
  linuxPackages_latest,
  fetchurl,
}:

let
  version = "7.3.7";
in
linuxPackages_latest.kernel.override {
  argsOverride = {
    inherit version;
    modDirVersion = version;
    src = fetchurl {
      url = "mirror://kernel/linux/kernel/v7.x/linux-${version}.tar.xz";
      sha256 = "sha256-xMu5DBL5DVnkkyC5qwtee33gwV3Vbt5bwMgboWsw5Z0=";
    };
  };
}
