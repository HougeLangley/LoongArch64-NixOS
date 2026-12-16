#!/usr/bin/env bash
# 换包后旧依赖映射回归检查（构建机或台式机 Xvfb）。
# 1) 先验证 .dsh-fixdeps 的 JSON 改写行为；
# 2) 用「存在但过期的旧内核路径」做一次真启动：启动包装必须在宿主之前把 dependencies.json
#    改回当前包的 resources 路径，冒烟脚本再直接断言内核进程入口与 `dsh --version`。
#
# 用法：
#   OUT=<新包商店路径> bash smoke-test-stale-deps.sh
#     构建机自包含模式：临时 HOME + 一个可运行的假旧内核路径（bin 指向当前内核，版本标为旧版）。
#   OUT=<新包商店路径> SEED_BACKUP=<换包前备份根> SMOKE_PORT=3199 bash smoke-test-stale-deps.sh
#     台式机/真实旧数据模式：直接用备份里的旧映射 + 旧 profile 链接 + 旧 Electron 缓存，
#     同时用 SMOKE_PORT 避免与用户正在运行的应用共用端口。
set -u
OUT="${OUT:?需要 OUT=<deepseek-harness-desktop 的商店路径>}"
HERE="$(cd "$(dirname "$0")" && pwd)"
S="${SMOKE_DIR:-/root/dsh-stale-deps-smoke}"
rm -rf "$S"
mkdir -p "$S"

echo "== .dsh-fixdeps 单元检查"
OUT="$OUT" bash "$HERE/test-fixdeps.sh" || exit 1

if [ -n "${SEED_BACKUP:-}" ]; then
  echo "== 真实换包前数据首次启动"
  OUT="$OUT" SEED_BACKUP="$SEED_BACKUP" SMOKE_PORT="${SMOKE_PORT:-3199}" \
    SMOKE_DIR="$S/run" SMOKE_SECONDS="${SMOKE_SECONDS:-150}" \
    bash "$HERE/smoke-test-nix-package.sh"
  exit $?
fi

OUT_REAL="$(readlink -f "$OUT" 2>/dev/null || printf '%s' "$OUT")"
stale="$S/stale-dsh"
mkdir -p "$stale/node_modules/@deepseek-ai/dsh/lib" "$S/stale-pnpm"
SRC="$OUT_REAL/lib/DSH Tauri/resources/dsh/node_modules/@deepseek-ai/dsh/package.json" \
DST="$stale/node_modules/@deepseek-ai/dsh/package.json" \
node --input-type=module <<'NODE'
import fs from 'node:fs';
const j = JSON.parse(fs.readFileSync(process.env.SRC, 'utf8'));
j.version = '0.2.3-alpha.2';
fs.writeFileSync(process.env.DST, JSON.stringify(j, null, 2) + '\n');
NODE
ln -s "$OUT_REAL/lib/DSH Tauri/resources/dsh/node_modules/@deepseek-ai/dsh/lib/bin.js" \
  "$stale/node_modules/@deepseek-ai/dsh/lib/bin.js"

echo "== 注入过期依赖映射后的首次启动"
# 假旧内核路径不在 /nix/store 下，不会与用户实例共用内核；冒烟脚本会断言实际入口仍是当前包。
OUT="$OUT" STALE_DSH="$stale" STALE_PNPM="$S/stale-pnpm" \
  STORE_TEMPLATE="${STORE_TEMPLATE:-}" SMOKE_PORT="${SMOKE_PORT:-}" \
  SMOKE_DIR="$S/run" SMOKE_SECONDS="${SMOKE_SECONDS:-150}" \
  bash "$HERE/smoke-test-nix-package.sh"
exit $?
