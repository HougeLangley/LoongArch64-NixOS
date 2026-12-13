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
chk 'CCACHE_DIR = "/srv/chromium-ccache"' 'CCACHE_DIR 指向构建机缓存目录'
chk 'CCACHE_MAXSIZE' '设有缓存上限'
chk 'CCACHE_IGNOREOPTIONS' '忽略 per-派生 -frandom-seed 才能命中'
if grep -q 'replaceStdenv' "$here/flake.nix"; then echo "FAIL - 不应改整个包集的 stdenv"; fail=1; else echo "ok - 未改包集 stdenv"; fi
echo "SUMMARY pass=$((6-fail)) fail=$fail"
exit "$fail"
