# @tailwindcss/oxide 的 LoongArch64 N-API 原生模块（DSH 桌面的 dsh-taiwind 插件依赖它）
#
# 为什么自己编：npm 上的 @tailwindcss/oxide 4.3.3 只有 x64 / arm64 / freebsd / android / darwin / win32
# 的预编译平台包，没有 loong64；而它的加载器（index.js）本身就认 loong64，会去找同目录下的
# tailwindcss-oxide.linux-loong64-gnu.node，所以只需把同版本源码里的 N-API 绑定（crates/node，包名
# tailwind-oxide）编出来、按这个名字放进去。
#
# 产物就一个文件：$out/tailwindcss-oxide.linux-loong64-gnu.node（cdylib，N-API v4，Node 与 Electron 的
# Node 模式都能加载；2026-12-10 在龙芯台式机上实测）。
{
  lib,
  rustPlatform,
  fetchzip,
}:

let
  version = "4.3.3";
in
rustPlatform.buildRustPackage {
  pname = "tailwindcss-oxide-loongarch64";
  inherit version;

  # 用 fetchzip：哈希是「解压并剥掉顶层目录后」的 NAR 哈希（= `nix path-info --json` 对解压目录给出的 narHash）
  src = fetchzip {
    url = "https://github.com/tailwindlabs/tailwindcss/archive/refs/tags/v${version}.tar.gz";
    hash = "sha256-U0nWNRN4ToZubXDuEKqXb3S+M4XZ8kwYADjVq/kJyz0=";
  };
  # fetchzip 默认把压缩包的顶层目录（tailwindcss-4.3.3/）剥掉，内容直接在源码根

  # 整个仓库的锁文件原样带上；只有路径依赖，没有 git 依赖，nix 可以离线取全 crates
  cargoLock.lockFile = ./Cargo.lock;
  cargoBuildFlags = [ "-p" "tailwind-oxide" ];

  doCheck = false;

  # 这个 crate 只有 cdylib、没有可执行文件，默认的 cargoInstallPhase（cargo install）不适用
  installPhase = ''
    runHook preInstall
    # buildRustPackage 用 --target <三元组> 构建，产物在 target/<三元组>/release/ 下；用 find 免得写死路径
    lib="$(find target -type f -name libtailwind_oxide.so | head -1)"
    [ -n "$lib" ] || { echo "找不到 libtailwind_oxide.so"; find target -maxdepth 3 -type d | head; exit 1; }
    install -Dm555 "$lib" "$out/tailwindcss-oxide.linux-loong64-gnu.node"
    runHook postInstall
  '';

  meta = {
    description = "LoongArch64 N-API build of @tailwindcss/oxide (tailwindcss ${version})";
    homepage = "https://github.com/tailwindlabs/tailwindcss/tree/${version}/crates/node";
    platforms = [ "loongarch64-linux" ];
    license = lib.licenses.mit;
  };
}
