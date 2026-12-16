#!/usr/bin/env bash
# test-ccache.sh —— 静态检查 ccache 接线仍在位（不联网、不求值）。
# 需要真实验证时：在构建机本目录跑 `nix build --option sandbox false .#chromiumLoong`，
# 另见 docs/18 §18.11 的 dry-run 28 对 28 与 miss→hit 记录。
set -u
here="$(cd "$(dirname "$0")" && pwd)"
fail=0
chk() { if grep -q "$1" "$here/flake.nix"; then echo "ok - $2"; else echo "FAIL - $2"; fail=1; fi; }
chk 'ccacheStdenv' 'flake 里用 ccacheStdenv 包编译器'
chk 'pkgs.extend' '用包集级 overlay 改 chromium 的 pkgsBuildBuild'
chk 'ccache-guard-hook' '守卫经 setup hook 派生注入'
chk 'CCACHE_DIR = "/srv/chromium-ccache"' 'CCACHE_DIR 指向构建机缓存目录'
chk 'CCACHE_MAXSIZE' '设有缓存上限'
chk 'CCACHE_IGNOREOPTIONS' '忽略 per-派生 -frandom-seed 才能命中'
chk 'NIX_CC_USE_RESPONSE_FILE = "1"' '派生 env 设置 NIX_CC_USE_RESPONSE_FILE=1（ccache wrapper 走响应文件）'
if grep -q 'replaceStdenv' "$here/flake.nix"; then echo "FAIL - 不应改整个包集的 stdenv"; fail=1; else echo "ok - 未改包集 stdenv"; fi
# 守卫：目录可写 → 不设 CCACHE_DISABLE；不可写/建不出 → CCACHE_DISABLE=1
TMPG=$(mktemp -d); trap 'rm -rf "$TMPG"' EXIT
mkdir -p "$TMPG/writable"
outw=$(CCACHE_DIR="$TMPG/writable" bash -c 'source '"$here"'/ccache-guard.sh; echo "${CCACHE_DISABLE:-0}"')
[ "$outw" = "0" ] && echo "ok - 守卫：可写目录保持启用" || { echo "FAIL - 守卫：可写目录被误禁用"; fail=1; }
outr=$(CCACHE_DIR="/proc/ccache-guard-test" bash -c 'source '"$here"'/ccache-guard.sh; echo "${CCACHE_DISABLE:-0}"')
[ "$outr" = "1" ] && echo "ok - 守卫：不可写目录自动禁用" || { echo "FAIL - 守卫：不可写目录未禁用"; fail=1; }
touch "$TMPG/afile"; outn=$(CCACHE_DIR="$TMPG/afile/child" bash -c 'source '"$here"'/ccache-guard.sh; echo "${CCACHE_DISABLE:-0}"')
[ "$outn" = "1" ] && echo "ok - 守卫：建不出的目录自动禁用" || { echo "FAIL - 守卫：建不出的目录未禁用"; fail=1; }
echo "SUMMARY pass=$((11-fail)) fail=$fail"
exit "$fail"
