#!/usr/bin/env bash
# 在龙芯（loongarch64）上从源码构建 DSH（DeepSeek Harness）的原生绑定，并装成上游同形态的平台包。
#
# 背景（docs/07 §14、docs/11 §3.5）：DSH 的 node-addon-require-builtin 只发布了 x64/arm64 的预编译平台包，龙芯没有，
# `dsh` 启动即 "No usable native binding found"。源码在 https://github.com/deepseek-ai/dsh-node-addon-require-builtin（MIT），
# 构建脚本本身认得 loong64，缺的只是：① 按架构解码 Node 内部 getter 机器码的 LoongArch64 实现（本目录 0001-*.patch，即上游 PR 的内容）；
# ② 一个 linux-loong64-gnu 平台包。本脚本把两步做成可复现的一条命令。
# 补丁就是向上游提交的那一份（0001-native-add-LoongArch64-loong64-runtime-probing.patch，git apply 即可），
# 含 LoongArch64 运行时探测与解码器自测用例；见 docs/09 §10。
#
# 用法（在目标机上，以普通用户运行；需要：node ≥ 24.22.3、gcc、make、python3、git，能访问 github 与 npm registry）：
#   bash install.sh                 # 装到 ~/.local（npm install -g --prefix ~/.local 的 DSH）
#   PREFIX=/别的/npm前缀 bash install.sh
#   REV=<完整 commit sha> bash install.sh    # 默认钉在 a58d359…（2026-11-30 master）
# 环境变量 NIX_SUBSTITUTERS 可给出 nix 二进制缓存（NixOS 上用 nix 拉工具链时用）。
#
# 产物：$PREFIX/lib/node_modules/@deepseek-ai/dsh/node_modules/node-addon-require-builtin-linux-loong64-gnu/
#   ├── index.js / package.json(os=linux, cpu=loong64, libc=glibc) / prebuilds.json
#   └── prebuilt/linux-loong64-gnu-napi-v9.node
# DSH 的 node-addon-native-custom-loader 按"可选平台包名"require 到它，不需要改 DSH 本体。
# 已知边界：`npm update -g @deepseek-ai/dsh` 会重建 node_modules，把平台包冲掉——升级 DSH 后重跑本脚本。
# 同目录 install-system-addon.sh 补的是另一个平台包 @deepseek-ai/node-addon-system-linux-loong64（会话写租约的 flock 插件 +
# 沙箱 Landlock 启动器，#66），缺它 DSH 里新建会话会报 Cannot find module；升级 DSH 后两个脚本都要重跑。
set -euo pipefail

REV="${REV:-a58d3599a2e551d7d706d1ff796c9fd4bbaff63c}"  # a58d359，2026-11-30 master（GitHub 浅取要用完整 sha）
PREFIX="${PREFIX:-$HOME/.local}"
WORK="${WORK:-${XDG_CACHE_HOME:-$HOME/.cache}/dsh-node-addon-loongarch64}"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_URL="https://github.com/deepseek-ai/dsh-node-addon-require-builtin.git"

need() { command -v "$1" >/dev/null 2>&1 || { echo "缺少命令: $1" >&2; exit 1; }; }
need node; need cc; need make; need git
NODE_MAJOR="$(node -p 'process.versions.node.split(".")[0]')"
[ "$NODE_MAJOR" -ge 24 ] || { echo "需要 node >= 24（当前 $(node --version)）" >&2; exit 1; }
# node-gyp 要 node 的开发头文件：优先 nixpkgs 的 nodejs（include/node），其次官方安装
NODE_DIR="${npm_config_nodedir:-$(dirname "$(dirname "$(readlink -f "$(command -v node)")")")}"
[ -f "$NODE_DIR/include/node/node_api.h" ] || { echo "在 $NODE_DIR 找不到 node 头文件（include/node），请设 npm_config_nodedir" >&2; exit 1; }
export npm_config_nodedir="$NODE_DIR"
# 仓库 packageManager 钉 pnpm@9.15.9；nixpkgs 的 pnpm 12 在龙芯要从源码编，改用 npm 的 npx 拉官方 pnpm
PNPM_VERSION="9.15.9"
PNPM="$(command -v pnpm || true)"
[ -n "$PNPM" ] && [ "$("$PNPM" --version 2>/dev/null)" = "$PNPM_VERSION" ] || PNPM="npx -y pnpm@$PNPM_VERSION"

mkdir -p "$WORK"
cd "$WORK"
if [ ! -d repo ]; then
  git clone -q --depth 1 "$REPO_URL" repo
fi
cd repo
git fetch -q --depth 1 origin "$REV"
git checkout -q "$REV"
echo "==> 源码: $(pwd) @ $(git rev-parse --short HEAD)"
git reset -q --hard HEAD   # 保证补丁打在干净树上（重复运行也幂等）
git apply --check "$HERE"/0001-native-add-LoongArch64-loong64-runtime-probing.patch
git apply "$HERE"/0001-native-add-LoongArch64-loong64-runtime-probing.patch
# shellcheck disable=SC2086
$PNPM install --frozen-lockfile
for product in require-builtin internal-loader; do
  # shellcheck disable=SC2086
  NARB_PRODUCT=$product NARB_BACKEND=napi $PNPM build:native
done
BIN="packages/require-builtin/entry/build/napi/napi-v9-linux-loong64-gnu/require_builtin.node"
[ -f "$BIN" ] || { echo "构建产物缺失: $BIN" >&2; exit 1; }
echo "==> 产物: $BIN ($(stat -c %s "$BIN") B)"

# 按上游 linux-x64-gnu 平台包的形态组装 linux-loong64-gnu
SRC="packages/require-builtin/linux-x64-gnu"
DST="packages/require-builtin/linux-loong64-gnu"
rm -rf "$DST" && cp -r "$SRC" "$DST" && mkdir -p "$DST/prebuilt"
cp "$BIN" "$DST/prebuilt/linux-loong64-gnu-napi-v9.node"
sed -i -e 's/node-addon-require-builtin-linux-x64-gnu/node-addon-require-builtin-linux-loong64-gnu/g' \
       -e 's#packages/require-builtin/linux-x64-gnu#packages/require-builtin/linux-loong64-gnu#g' \
       -e 's/linux-x64-gnu/linux-loong64-gnu/g' -e 's/"x64"/"loong64"/g' \
       "$DST/package.json" "$DST/prebuilds.json" "$DST/README.md"
# 版本号对齐已安装的入口包（上游平台包与入口包同版本发布）
ENTRY_VERSION="$(node -p "require('$PREFIX/lib/node_modules/@deepseek-ai/dsh/node_modules/node-addon-require-builtin/package.json').version")"
sed -i -E "s/\"version\": \"[^\"]+\"/\"version\": \"$ENTRY_VERSION\"/" "$DST/package.json"
cd "$DST" && npm pack --pack-destination "$WORK" >/dev/null && cd "$WORK/repo"
echo "==> 平台包: $(ls "$WORK"/node-addon-require-builtin-linux-loong64-gnu-*.tgz | tail -1)"

TARGET="$PREFIX/lib/node_modules/@deepseek-ai/dsh/node_modules/node-addon-require-builtin-linux-loong64-gnu"
[ -d "$(dirname "$TARGET")" ] || { echo "未找到已安装的 DSH（$PREFIX/lib/node_modules/@deepseek-ai/dsh），请先 npm install -g @deepseek-ai/dsh --prefix $PREFIX" >&2; exit 1; }
rm -rf "$TARGET" && cp -r "$DST" "$TARGET"
echo "==> 已安装到 $TARGET"
node -e "const m=require('$PREFIX/lib/node_modules/@deepseek-ai/dsh/node_modules/node-addon-require-builtin'); console.log('入口包加载 OK，导出:', Object.keys(m).join(','))"
echo "完成。用 'dsh web --no-open' 验证：不再出现 'No usable native binding'。"
