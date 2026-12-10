# @deepseek-ai/node-addon-system 的 LoongArch64 平台包：从随包发布的源码构建（#82 后续，2026-12-11）
#
# 背景（docs/20）：dsh 内核新建会话/会话持久化时要给 session.lock 上写租约，靠 @deepseek-ai/node-addon-system 的
# flock 原生插件；它在 npm 上只有 x64/arm64 的平台包。源码随入口包一起发布（node-addon-system/src/flock.c、src/main.c，
# BSD-3-Clause），上游构建命令是固定的两条 cc。本输出按上游平台包的形态组装：
#   $out/@deepseek-ai/node-addon-system-linux-loong64/
#     package.json（os=linux, cpu=loong64, 版本对齐入口包） prebuilds.json README.md LICENSE
#     bin/glibc/system.node   flock 插件，Node-API v8（lib/flock.js 按名字加载）
#     bin/landlock-run        Landlock 沙箱启动器；上游是 musl 静态链接，nixpkgs 没有 loongarch64 的 musl 现成件，
#                             这里改成 glibc 静态链接（main.c 只用系统调用，不碰 NSS/dlopen）。
# 参数与 nixos/patches/dsh-node-addon-loongarch/install-system-addon.sh（手工安装脚本）逐字一致。
# 编译参数的上游出处：deepseek-harness 仓库 native/system/scripts/build.ts。
{
  lib,
  stdenv,
  nodejs,
  glibc,
  callPackage,
}:

let
  # 入口包的版本（平台包的版本号要对齐它；lib/flock.js 用 require.resolve 按包名硬解析，不比较版本）
  version = "0.1.2";
  # 纯 JS 的 dsh 树（固定输出），只为取其中的 node-addon-system 源码与 LICENSE
  core = callPackage ../dsh-core-loong64/npm.nix { };
  entry = "${core}/lib/node_modules/@deepseek-ai/dsh/node_modules/@deepseek-ai/node-addon-system";
in
stdenv.mkDerivation {
  pname = "node-addon-system-linux-loong64";
  inherit version;

  dontUnpack = true;
  dontStrip = true;
  dontPatchELF = true;
  dontAutoPatchelf = true;

  nativeBuildInputs = [ nodejs ];

  buildPhase = ''
    runHook preBuild

    entry="${entry}"
    test "$(grep -m1 '"version"' "$entry/package.json" | sed -E 's/.*"version": "([^"]+)".*/\1/')" = "${version}" \
      || { echo "入口包版本不是 ${version}，请同步更新本配方的 version"; exit 1; }
    for f in src/flock.c src/main.c LICENSE; do test -f "$entry/$f" || { echo "入口包里没有 $f"; exit 1; }; done

    pkg="$NIX_BUILD_TOP/pkg"
    mkdir -p "$pkg/bin/glibc"

    # flock 插件（与上游 build.ts 对 node-api/glibc 的参数逐字一致）
    cc -std=c11 -O2 -Wall -Wextra -Werror -fPIC -fvisibility=hidden -DNAPI_VERSION=8 \
      -I"${nodejs}/include/node" -shared -o "$pkg/bin/glibc/system.node" "$entry/src/flock.c"
    chmod 0644 "$pkg/bin/glibc/system.node"

    # Landlock 启动器（上游：musl-gcc … -static -s；这里换成 glibc 静态库）
    cc -std=c11 -Os -Wall -Wextra -Werror -static -s -L"${glibc.static}/lib" \
      -o "$pkg/bin/landlock-run" "$entry/src/main.c"
    chmod 0755 "$pkg/bin/landlock-run"
    if [ -n "$(readelf -d "$pkg/bin/landlock-run" | grep NEEDED)" ]; then
      echo "landlock-run 不是全静态（有 NEEDED）" >&2; readelf -d "$pkg/bin/landlock-run" >&2; exit 1
    fi

    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall

    pkg="$NIX_BUILD_TOP/pkg"
    out="$out/@deepseek-ai/node-addon-system-linux-loong64"
    mkdir -p "$out"
    cp -a "$pkg/bin" "$out/bin"
    cp "$entry/LICENSE" "$out/LICENSE"

    cat > "$out/package.json" <<JSON
    {
      "name": "@deepseek-ai/node-addon-system-linux-loong64",
      "version": "${version}",
      "description": "Linux loong64 system binaries built from the published sources: glibc Node-API flock addon (+ statically linked Landlock launcher)",
      "repository": {
        "type": "git",
        "url": "git+https://github.com/deepseek-ai/deepseek-harness.git",
        "directory": "native/system/packages/linux-loong64"
      },
      "os": ["linux"],
      "cpu": ["loong64"],
      "files": ["README.md", "bin/", "prebuilds.json"],
      "engines": { "node": ">=20" },
      "license": "BSD-3-Clause",
      "publishConfig": { "access": "public" }
    }
    JSON
    cat > "$out/prebuilds.json" <<JSON
    {
      "platform": "linux-loong64",
      "binaries": [{"tool":"flock","kind":"node-api","napi":8,"libc":"glibc","path":"bin/glibc/system.node"},{"tool":"landlock-run","kind":"static-glibc","path":"bin/landlock-run"}]
    }
    JSON
    cat > "$out/README.md" <<'MD'
    # @deepseek-ai/node-addon-system-linux-loong64

    Platform package for LoongArch64 (glibc) Linux, assembled the same way as the upstream
    `linux-x64` / `linux-arm64` packages but built in a Nix sandbox from the sources that ship
    inside `@deepseek-ai/node-addon-system` (`src/flock.c`, `src/main.c`).

    - `bin/glibc/system.node` — the Node-API v8 flock addon `lib/flock.js` loads.
    - `bin/landlock-run` — statically linked against glibc instead of upstream's musl
      (nixpkgs has no loongarch64 musl toolchain; `main.c` only uses raw syscalls).

    Recipe: `nixos/packages/node-addon-system-loongarch64/default.nix` in the LoongArch64-NixOS repository.
    MD

    runHook postInstall
  '';

  meta = {
    description = "LoongArch64 platform package for @deepseek-ai/node-addon-system (flock Node-API addon + Landlock launcher)";
    homepage = "https://github.com/deepseek-ai/deepseek-harness";
    platforms = [ "loongarch64-linux" ];
    license = lib.licenses.bsd3;
  };
}
