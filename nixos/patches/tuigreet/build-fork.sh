#!/usr/bin/env bash
# 在 LoongArch64 上构建并验证 tuigreet-loongarch64 fork（或上游任一批次）。
#
# 用法：
#   ./build-fork.sh                 # 默认构建上游 master（零补丁，utmpx 版）
#   ./build-fork.sh 0.11.2          # 构建 tag 0.11.2：自动 vendor utmp-raw 0.4.0 并打龙芯补丁
#   ./build-fork.sh master /tmp/w   # 指定工作目录
#
# 背景（docs/09 §11）：上游 tag ≤0.11.2 依赖 utmp-raw 0.4.0，其 lib.rs 的 cfg 分派缺 loongarch64，
# 会直接 compile_error!；上游 master 已用 utmpx 替换 utmp-rs（提交 8863b04c8），零补丁可构建。
# 本脚本把两种情形的构建验证收敛为一条命令，成功时输出 REGRESSION_OK。
set -euo pipefail

REF="${1:-master}"
WORK="${2:-${XDG_CACHE_HOME:-$HOME/.cache}/tuigreet-fork-build}"
HERE="$(cd "$(dirname "$0")" && pwd)"
PATCH="${PATCH:-$HERE/../utmp-raw-loongarch64.patch}"
UPSTREAM="${UPSTREAM:-https://github.com/tuigreet/tuigreet}"

[ "$(uname -m)" = loongarch64 ] || echo "WARN: 当前 $(uname -m)，本脚本的正式验证目标是 loongarch64" >&2
command -v cargo >/dev/null || { echo "缺少 cargo" >&2; exit 1; }

echo "== fork 构建：ref=$REF work=$WORK"
rm -rf "$WORK"
git clone --quiet --depth 1 --branch "$REF" "$UPSTREAM" "$WORK"
cd "$WORK"
echo "commit: $(git rev-parse --short HEAD) $(git log -1 --format=%cs)"

# 上游 ≤0.11.2 仍依赖 utmp-rs 0.4.0：vendor 该 crate、打龙芯补丁、用 path patch 接进来
if grep -q 'utmp-rs = "0.4.0"' Cargo.toml; then
  echo "== 检测到 utmp-rs 0.4.0，vendor 并打补丁（$PATCH）"
  mkdir -p vendor
  curl -sSL https://static.crates.io/crates/utmp-raw/utmp-raw-0.4.0.crate -o "$WORK/utmp-raw-0.4.0.crate"
  tar -xzf "$WORK/utmp-raw-0.4.0.crate" -C vendor
  rm -rf vendor/utmp-raw
  mv vendor/utmp-raw-0.4.0 vendor/utmp-raw
  patch -p1 -d vendor/utmp-raw < "$PATCH"
  grep -q 'target_arch = "loongarch64"' vendor/utmp-raw/lib.rs || { echo "补丁未生效" >&2; exit 1; }
  printf '\n[patch.crates-io]\nutmp-raw = { path = "vendor/utmp-raw" }\n' >> Cargo.toml
else
  echo "== 上游已不依赖 utmp-rs（utmpx 版），零补丁构建"
fi

echo "== cargo build --release（$REF）"
time cargo build --release
BIN="$WORK/target/release/tuigreet"
"$BIN" --version | head -1
# tuigreet 在非 TTY 下退出时 crossterm 工作线程会打一行 panic（上游行为，greetd 真实 TTY 不受影响）
echo "REGRESSION_OK ref=$REF commit=$(git rev-parse --short HEAD) arch=$(uname -m)"
