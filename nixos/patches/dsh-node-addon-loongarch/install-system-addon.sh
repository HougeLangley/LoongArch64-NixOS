#!/usr/bin/env bash
# 在龙芯（loongarch64）上为已安装的 DSH（DeepSeek Harness）补上缺失的平台包
# @deepseek-ai/node-addon-system-linux-loong64（会话持久化给 session.lock 上写租约用的 flock 原生插件）。
#
# 背景（docs/08 §20）：@deepseek-ai/node-addon-system 0.1.2 只发布了 x64/arm64 四个平台包（npm optionalDependencies），
# 龙芯上一个都装不上；它的 lib/flock.js 用 require.resolve('@deepseek-ai/node-addon-system-linux-loong64/package.json')
# 硬解析，缺包就 MODULE_NOT_FOUND，表现是 DSH 里新建会话 / 会话持久化直接失败：
#   Cannot find module '@deepseek-ai/node-addon-system-linux-loong64/package.json'
# 源码随 npm 包一起发布（node-addon-system/src/flock.c，BSD-3-Clause，纯 Node-API v8，不需要任何架构移植补丁），
# 上游构建脚本（deepseek-harness 仓库 native/system/scripts/build.ts）对 glibc flock 插件的编译参数就是下面这一条 cc 命令。
# 本脚本把"取源码 → 编译 → 按上游平台包形态组装 → 装进 DSH 的 node_modules → 真锁验证"做成可复现的一条命令。
#
# 用法（在目标机上，以安装 DSH 的那个用户运行；需要：node（带 include/node 头文件，nixpkgs 的 nodejs 自带）、cc）：
#   bash install-system-addon.sh                        # 装到 ~/.local（npm install -g --prefix ~/.local 的 DSH）
#   PREFIX=/别的/npm前缀 bash install-system-addon.sh
#   BUILD_LANDLOCK=1 bash install-system-addon.sh       # 额外构建 Landlock 静态启动器 bin/landlock-run（见下）
#   WORK=/tmp/工作目录 bash install-system-addon.sh     # 默认 ~/.cache/dsh-node-addon-system-loongarch64
#
# 产物：$PREFIX/lib/node_modules/@deepseek-ai/dsh/node_modules/@deepseek-ai/node-addon-system-linux-loong64/
#   ├── package.json（name/os=linux/cpu=loong64/version 对齐入口包） / prebuilds.json / README.md / LICENSE
#   └── bin/glibc/system.node（flock 插件；BUILD_LANDLOCK=1 时还有 bin/landlock-run）
# DSH 的 lib/flock.js 按"平台包名"require 到它，不需要改 DSH 本体；正在运行的 dsh web 下一次加锁就会用上，不用重启。
#
# 关于 BUILD_LANDLOCK：上游的 bin/landlock-run 是 musl 静态链接的沙箱启动器（dsh-sandbox-local 的 Landlock 一档要用）。
# nixpkgs 没有 loongarch64 的 musl 交叉编译器现成件，本脚本改用 glibc 静态链接（main.c 只用系统调用，不碰 NSS/dlopen，
# 上游自己的 test/launcher.test.js 在龙芯上全过）；这只用于本机，不要把它当上游同形态的再分发件。
# 系统里没有 libc.a 时（NixOS 默认如此）自动从 nixpkgs 取 glibc.static（二进制缓存命中，几秒）。默认不构建，只补 flock。
#
# 已知边界：`npm update -g @deepseek-ai/dsh` 会重建 node_modules，把平台包冲掉——升级 DSH 后重跑本脚本
# （与同目录 install.sh 补的 node-addon-require-builtin-linux-loong64-gnu 一样）。
set -euo pipefail
# node 解析 require() 时会从当前目录向上找 package.json（trySelf）；若脚本是从一个本用户读不到的目录启动的
# （例如 root 的家目录里用 runuser 切到普通用户），先回到自己的家目录，避免 "Cannot read package config"。
cd "${HOME:-/}"

PREFIX="${PREFIX:-$HOME/.local}"
WORK="${WORK:-${XDG_CACHE_HOME:-$HOME/.cache}/dsh-node-addon-system-loongarch64}"
BUILD_LANDLOCK="${BUILD_LANDLOCK:-0}"
DSH_DIR="$PREFIX/lib/node_modules/@deepseek-ai/dsh"
ENTRY="$DSH_DIR/node_modules/@deepseek-ai/node-addon-system"
PKG_NAME="node-addon-system-linux-loong64"

need() { command -v "$1" >/dev/null 2>&1 || { echo "缺少命令: $1" >&2; exit 1; }; }
need node; need cc; need npm
[ -f "$ENTRY/package.json" ] || { echo "未找到已安装的 DSH（$ENTRY），请先 npm install -g @deepseek-ai/dsh --prefix $PREFIX" >&2; exit 1; }

# 1) 目标机必须是 Linux/loong64/glibc，并且确认 DSH 确实缺这个平台包（已装过就幂等重装）
read -r PLATFORM ARCH LIBC < <(node -p '
  const r = process.report.getReport().header;
  console.log(process.platform, process.arch, r.glibcVersionRuntime ? "glibc" : "musl")')
[ "$PLATFORM" = linux ] && [ "$ARCH" = loong64 ] && [ "$LIBC" = glibc ] || {
  echo "本脚本只为 linux/loong64/glibc 构建（当前 $PLATFORM/$ARCH/$LIBC）" >&2; exit 1; }
ENTRY_VERSION="$(node -p "require('$ENTRY/package.json').version")"
echo "==> 已安装的入口包 @deepseek-ai/node-addon-system $ENTRY_VERSION（$(node -p "require('$DSH_DIR/package.json').version") 的 DSH）"

# 2) node 头文件（node-gyp 同款位置：node 可执行文件上两级 include/node）
NODE_DIR="${npm_config_nodedir:-$(dirname "$(dirname "$(readlink -f "$(command -v node)")")")}"
[ -f "$NODE_DIR/include/node/node_api.h" ] || { echo "在 $NODE_DIR 找不到 node 头文件（include/node），请设 npm_config_nodedir" >&2; exit 1; }

# 3) 源码：就用已安装入口包随附的 src/*.c（与上游仓库 native/system/packages/entry/src 同一文件）
FLOCK_C="${FLOCK_C:-$ENTRY/src/flock.c}"
[ -f "$FLOCK_C" ] || { echo "找不到 flock.c（$FLOCK_C），可用 FLOCK_C=<路径> 指定" >&2; exit 1; }
echo "==> 源码: $FLOCK_C ($(sha256sum "$FLOCK_C" | cut -c1-16))"

# 4) 编译——与上游 native/system/scripts/build.ts 对 node-api/glibc 的参数逐字一致
PKG="$WORK/$PKG_NAME"
rm -rf "$PKG" && mkdir -p "$PKG/bin/glibc"
echo "==> 编译 flock 插件 (glibc)"
# shellcheck disable=SC2086
cc -std=c11 -O2 -Wall -Wextra -Werror -fPIC -fvisibility=hidden -DNAPI_VERSION=8 \
   -I "$NODE_DIR/include/node" -shared -o "$PKG/bin/glibc/system.node" "$FLOCK_C"
chmod 0644 "$PKG/bin/glibc/system.node"

BINARIES='{"tool":"flock","kind":"node-api","napi":8,"libc":"glibc","path":"bin/glibc/system.node"}'
if [ "$BUILD_LANDLOCK" = 1 ]; then
  MAIN_C="${MAIN_C:-$ENTRY/src/main.c}"
  echo "==> 编译 Landlock 启动器（glibc 静态链接，非上游的 musl）"
  # 上游：musl-gcc -std=c11 -Os -Wall -Wextra -Werror -static -s；这里只换编译器
  if ! cc -std=c11 -Os -Wall -Wextra -Werror -static -s -o "$PKG/bin/landlock-run" "$MAIN_C" 2>/dev/null; then
    # "cannot find -lc"：系统没有静态 libc。NixOS 上从 nixpkgs 取 glibc.static 再链接；其他发行版装 glibc 静态包后重跑
    need nix
    echo "    系统无 libc.a，从 nixpkgs 取 glibc.static（走二进制缓存）"
    GLIBC_STATIC="$(nix build --no-link --print-out-paths --impure --expr \
      '(builtins.getFlake "nixpkgs").legacyPackages.${builtins.currentSystem}.glibc.static')"
    [ -d "$GLIBC_STATIC/lib" ] || { echo "nix 没给出 glibc.static（$GLIBC_STATIC）" >&2; exit 1; }
    echo "    $GLIBC_STATIC"
    cc -std=c11 -Os -Wall -Wextra -Werror -static -s -L "$GLIBC_STATIC/lib" -o "$PKG/bin/landlock-run" "$MAIN_C"
  fi
  chmod 0755 "$PKG/bin/landlock-run"
  if command -v readelf >/dev/null 2>&1 && [ -n "$(readelf -d "$PKG/bin/landlock-run" | grep NEEDED)" ]; then
    echo "landlock-run 不是全静态（有 NEEDED），拒绝装入" >&2; exit 1
  fi
  "$PKG/bin/landlock-run" --probe   # 内核不实施 Landlock 时这里非 0，直接失败
  BINARIES="$BINARIES,{\"tool\":\"landlock-run\",\"kind\":\"static-glibc\",\"path\":\"bin/landlock-run\"}"
fi

# 5) 按上游 linux-arm64 平台包的形态组装 package.json / prebuilds.json / README.md / LICENSE
cat > "$PKG/package.json" <<EOF
{
  "name": "@deepseek-ai/$PKG_NAME",
  "version": "$ENTRY_VERSION",
  "description": "Linux loong64 system binaries built locally from the published sources: glibc Node-API flock addon (+ statically linked Landlock launcher with BUILD_LANDLOCK=1)",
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
EOF
cat > "$PKG/prebuilds.json" <<EOF
{
  "platform": "linux-loong64",
  "binaries": [$BINARIES]
}
EOF
cat > "$PKG/README.md" <<'EOF'
# @deepseek-ai/node-addon-system-linux-loong64

Locally built platform package for LoongArch64 (glibc) Linux, assembled the same
way as the upstream `linux-x64` / `linux-arm64` packages but from the sources that
ship inside `@deepseek-ai/node-addon-system` (`src/flock.c`, `src/main.c`).

- `bin/glibc/system.node` — the Node-API v8 flock addon `lib/flock.js` loads.
- `bin/landlock-run` — only present when built with `BUILD_LANDLOCK=1`; statically
  linked against glibc instead of upstream's musl (see `install-system-addon.sh`).

Rebuild with `nixos/patches/dsh-node-addon-loongarch/install-system-addon.sh` after
`npm update -g @deepseek-ai/dsh` (npm replaces `node_modules` and drops this package).
EOF
cp "$ENTRY/LICENSE" "$PKG/LICENSE"

# 6) 留一份 tgz 备查（与 install.sh 的产物习惯一致），再装入 DSH 的 node_modules
(cd "$PKG" && npm pack --pack-destination "$WORK" >/dev/null)
# npm 给 scoped 包打包时把 "@deepseek-ai/" 换成 "deepseek-ai-" 作文件名前缀
echo "==> 平台包: $(ls "$WORK"/*-$PKG_NAME-*.tgz | tail -1)"

TARGET="$DSH_DIR/node_modules/@deepseek-ai/$PKG_NAME"
rm -rf "$TARGET" && cp -r "$PKG" "$TARGET"
echo "==> 已安装到 $TARGET"

# 7) 验证：从入口包自己的位置解析（与 flock.js 完全相同的 require 上下文）→ 真上锁 → 子进程争用必须 EAGAIN → 释放后子进程能拿到
echo "==> 验证（解析 + 真锁争用）"
node --input-type=module - "$ENTRY" <<'EOF'
import { createRequire } from 'node:module';
import { spawnSync } from 'node:child_process';
import { openSync, closeSync, mkdtempSync, rmSync } from 'node:fs';
import { join } from 'node:path';
import { tmpdir } from 'node:os';
const entry = process.argv[2];
const require = createRequire(join(entry, 'lib', 'flock.js'));
const manifest = require.resolve('@deepseek-ai/node-addon-system-linux-loong64/package.json');
console.log('require.resolve OK ->', manifest);
const { tryLockExclusive } = await import(join(entry, 'lib', 'flock.js'));
const dir = mkdtempSync(join(tmpdir(), 'flock-verify-'));
const path = join(dir, 'lock');
// 子进程源码：expectBusy 以 true/false 字面量写进去，e 留给子进程自己的 catch
const childSrc = (expectBusy) => `
  import { openSync } from 'node:fs';
  import { tryLockExclusive } from ${JSON.stringify(join(entry, 'lib', 'flock.js'))};
  const fd = openSync(process.argv[1], 'w');
  try { await tryLockExclusive(fd); console.log('child: acquired'); process.exit(${expectBusy} ? 2 : 0); }
  catch (e) { console.log('child:', e.code, 'errno', e.errno); process.exit(${expectBusy} && (e.code === 'EAGAIN' || e.code === 'EWOULDBLOCK') ? 0 : 3); }`;
const contender = (expect) => spawnSync(process.execPath, ['--input-type=module', '-e', childSrc(expect === 'busy'), path], { encoding: 'utf8' });
try {
  const fd = openSync(path, 'w');
  await tryLockExclusive(fd);
  console.log('parent: acquired');
  let r = contender('busy');
  process.stdout.write(r.stdout);
  if (r.status !== 0) throw new Error(`争用方本应 EAGAIN，退出码 ${r.status}: ${r.stderr}`);
  closeSync(fd);
  r = contender('free');
  process.stdout.write(r.stdout);
  if (r.status !== 0) throw new Error(`释放后子进程本应拿到锁，退出码 ${r.status}: ${r.stderr}`);
} finally {
  rmSync(dir, { recursive: true, force: true });
}
console.log('flock 插件验证通过');
EOF
if [ "$BUILD_LANDLOCK" = 1 ]; then
  # 用 DSH 自己的 @deepseek-ai/node-addon-system/landlock-run 模块：launcherPath() 解析到刚装的平台包，probe() 必须不是 unusable
  echo "==> 验证（Landlock 启动器：DSH 模块解析 + 功能探测）"
  node --input-type=module - "$ENTRY" <<'EOF'
import { join } from 'node:path';
const entry = process.argv[2];
const { launcherPath, probe } = await import(join(entry, 'lib', 'index.js'));
const launcher = launcherPath();
console.log('launcherPath() ->', launcher);
const enforcement = probe(launcher, { timeoutMs: 5000 });
console.log('probe() ->', enforcement);
if (enforcement === 'unusable') throw new Error('Landlock 启动器探测为 unusable');
console.log('Landlock 启动器验证通过');
EOF
fi
echo "完成。DSH 里新建会话不再报 'Cannot find module @deepseek-ai/node-addon-system-linux-loong64'。"
