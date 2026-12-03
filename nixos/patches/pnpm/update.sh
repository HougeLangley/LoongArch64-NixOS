#!/usr/bin/env bash
# 升级 nixos/patches/pnpm/package.nix 里的 pnpm 版本：先确认新版本确实发布了 loong64 原生包，
# 再取两个 npm tarball 的 SRI 哈希写回配方，最后用 nix 构建一次做验证。
#
# 用法（需要 nix、curl；在龙芯机上运行，或任何能跑 nix 的机器）：
#   bash update.sh              # 升到 registry 的 latest
#   bash update.sh 12.26.0      # 升到指定版本
#   REGISTRY=https://registry.npmmirror.com bash update.sh   # 国内镜像（tarball 相同，哈希一致）
#
# 维护计划（docs/16-pnpm.md §16.8）：pnpm 每个版本都与 @pnpm/exe.* 同步发布；只要上游
# `pnpm@<ver>` 的 optionalDependencies 仍列出 @pnpm/exe.linux-loong64，这个脚本就能一键跟随。
# 建议把 pnpm 加进 #62 的每日巡检（nixos/cache-node/nvchecker.toml，不在本目录，需该文件负责人加一条 github 源）。
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REGISTRY="${REGISTRY:-https://registry.npmjs.org}"
PKG="$HERE/package.nix"

need() { command -v "$1" >/dev/null 2>&1 || { echo "缺少命令: $1" >&2; exit 1; }; }
need curl; need nix; need node

meta() { curl -sfL --max-time 60 "$REGISTRY/$1"; }
version="${1:-$(meta pnpm/latest | node -p 'JSON.parse(require("fs").readFileSync(0,"utf8")).version')}"
echo "==> 目标版本 pnpm@$version"

# 1) 该版本的 pnpm 必须把 loong64 原生包列为可选依赖，且该包确实发布过
if ! meta "pnpm/$version" | node -e 'let s="";process.stdin.on("data",d=>s+=d).on("end",()=>{const m=JSON.parse(s);process.exit(m.optionalDependencies?.["@pnpm/exe.linux-loong64"]?0:1)})'; then
  echo "pnpm@$version 的 optionalDependencies 不含 @pnpm/exe.linux-loong64（上游自 12.23.0 起才有）" >&2; exit 1
fi
exe_version="$(meta "pnpm/$version" | node -p 'JSON.parse(require("fs").readFileSync(0,"utf8")).optionalDependencies["@pnpm/exe.linux-loong64"]')"
meta "@pnpm%2Fexe.linux-loong64/$exe_version" >/dev/null || { echo "registry 上没有 @pnpm/exe.linux-loong64@$exe_version" >&2; exit 1; }
echo "==> @pnpm/exe.linux-loong64@$exe_version 存在"

# 2) 取 SRI 哈希（nix-prefetch-url 走 nix 的下载器与缓存；nix hash convert 需要 Nix >= 2.24）
sri() { nix hash convert --hash-algo sha256 --to sri "$(nix-prefetch-url --type sha256 "$1" 2>/dev/null)"; }
h_wrapper="$(sri "$REGISTRY/pnpm/-/pnpm-$version.tgz")"
h_exe="$(sri "$REGISTRY/@pnpm/exe.linux-loong64/-/exe.linux-loong64-$version.tgz")"
echo "==> pnpm-$version.tgz $h_wrapper"
echo "==> exe.linux-loong64-$version.tgz $h_exe"

# 3) 写回配方（version 行 + 按出现顺序的两个 hash 行：第一个是 pnpm 包装包，第二个是 loong64 原生包）并构建验证
node - "$PKG" "$version" "$h_wrapper" "$h_exe" <<'EOF'
const fs = require('node:fs');
const [file, version, hw, he] = process.argv.slice(2);
let text = fs.readFileSync(file, 'utf8');
const before = text;
text = text.replace(/^(\s*version = ")[^"]+(";)/m, `$1${version}$2`);
let n = 0;
text = text.replace(/^(    hash = ")[^"]+(";)/mg, (_, a, b) => a + (n++ === 0 ? hw : he) + b);
if (n !== 2) { console.error(`预期 2 个 hash 行，实际 ${n} 个`); process.exit(1); }
if (text === before) { console.error('配方没有变化（版本已是最新？）'); }
fs.writeFileSync(file, text);
EOF
grep -nE "version = \"|hash = \"sha256-" "$PKG"
cd "$HERE" && nix build .#pnpm --no-link -L && echo "==> 构建通过：nix run $HERE#pnpm -- --version 应输出 $version"
