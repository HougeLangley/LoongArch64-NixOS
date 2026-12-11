#!/usr/bin/env bash
# 检查「桌面包的 Electron 版本」与「dsh 内核原生插件认可的 Electron 版本」在求值期被强制一致（#98）。
#
# 背景：桌面版能不能起来，取决于包里的 Electron 运行时版本是否在内核原生插件 node-addon-require-builtin 认可的范围里。
# 在龙芯上这由两个补丁共同决定（nixos/patches/dsh-node-addon-loongarch/）：0002 运行时指纹表、0003 龙芯 getter 形状，
# 两处都得认同一个版本，少一处运行时就拒绝加载。配方的做法是求值期断言：桌面包的 electronVersion 不在两处补丁
# 都认的版本里，nix eval / nix build 第一步就报错（见 nixos/packages/deepseek-harness-desktop/default.nix 的
# electronWhitelistCheck）。本脚本用四个用例证明这条断言真的在起作用，全部只求值（nix eval），不构建任何东西。
#
# 用法（在龙芯机器上、有仓库里的 nixos 目录即可）：
#   bash check-electron-whitelist.sh                      # 检查脚本所在仓库的 nixos/ 目录
#   bash check-electron-whitelist.sh /path/to/nixos       # 指定别的 nixos 目录（flake 所在目录）
#   bash check-electron-whitelist.sh --expect-path /nix/store/…-deepseek-harness-desktop-0.34.0
#                                                         # 正向用例额外对照期望的产物路径（比如机器上正装着的那个包）
# 环境变量：NIX（默认 nix）、KEEP_WORK=1（保留临时目录）
#
# 四个用例：
#   ① 正向：真实配方求值通过，打印产物路径与两处补丁都认的版本集合
#   ② 反向：把 electronVersion 改成 44.7.0（官方有这个版本、龙芯补丁不认）→ 求值必须失败，报错里同时出现 44.7.0 与白名单
#   ③ 反向：改成 99.0.0（根本不存在的版本）→ 同上
#   ④ 反向：删掉 0003 补丁里 43.7.7 的 getter 形状样本 → 两处补丁不自洽，求值必须失败并说明缺在哪一处
# 任何一条不符合预期，脚本以非零退出。
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NIX=${NIX:-nix}
EXPECT_PATH=""
FLAKE_DIR=""
while [ $# -gt 0 ]; do
  case "$1" in
    --expect-path) EXPECT_PATH="${2:?--expect-path 需要一个路径}"; shift 2 ;;
    -h|--help) sed -n '2,26p' "$0"; exit 0 ;;
    -*) echo "未知选项 $1" >&2; exit 2 ;;
    *) FLAKE_DIR="$1"; shift ;;
  esac
done
FLAKE_DIR="$(cd "${FLAKE_DIR:-$HERE/../..}" && pwd)"
[ -f "$FLAKE_DIR/flake.nix" ] || { echo "在 $FLAKE_DIR 找不到 flake.nix" >&2; exit 2; }
DESKTOP_PKG="$FLAKE_DIR/packages/deepseek-harness-desktop/default.nix"
GETTER_PATCH="$FLAKE_DIR/patches/dsh-node-addon-loongarch/0003-loong64-accept-electron-clang-getter-shape.patch"
[ -f "$DESKTOP_PKG" ] && [ -f "$GETTER_PATCH" ] || { echo "仓库布局与预期不符（缺 $DESKTOP_PKG 或 0003 补丁）" >&2; exit 2; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/check-electron-whitelist.XXXXXX")"
trap '[ "${KEEP_WORK:-0}" = 1 ] && echo "临时目录保留：$WORK" || rm -rf "$WORK"' EXIT

failures=0
pass() { echo "PASS  $*"; }
fail() { echo "FAIL  $*"; failures=$((failures + 1)); }

# 在一份 nixos/ 拷贝上做求值；stdout+stderr 合并返回
eval_outpath() { # flake_dir
  ( cd / && "$NIX" eval --raw "$1#deepseek-harness-desktop.outPath" 2>&1 || true )
}
copy_tree() { # name
  mkdir -p "$WORK/$1" && cp -r "$FLAKE_DIR" "$WORK/$1/nixos" && chmod -R u+w "$WORK/$1/nixos" && echo "$WORK/$1/nixos"
}
set_electron_version() { # file version
  sed -i -E "s/^([[:space:]]*electronVersion = \")[^\"]+(\";)/\1$2\2/" "$1"
  grep -q "electronVersion = \"$2\";" "$1" || { echo "sed 没改到 electronVersion" >&2; exit 2; }
}

echo "==> 配方目录：$FLAKE_DIR"

# ① 正向
out="$(eval_outpath "$FLAKE_DIR")"
if [[ "$out" == /nix/store/*-deepseek-harness-desktop-* ]]; then
  # 没有断言的旧配方没有这个 passthru，取不到就照实写，不要让脚本在这里中止
  accepted="$("$NIX" eval --json "$FLAKE_DIR#dsh-core-loongarch64.acceptedElectronVersions" 2>/dev/null | tr -d '\n' || true)"
  [ -n "$accepted" ] || accepted="（取不到 dsh-core-loongarch64.acceptedElectronVersions——这份配方还没有白名单断言）"
  pass "① 正向：求值通过，产物路径 $out；两处补丁都认的 Electron 版本 $accepted"
  if [ -n "$EXPECT_PATH" ]; then
    [ "$out" = "$EXPECT_PATH" ] && pass "   与期望路径一致" || fail "   产物路径与期望不一致：$out ≠ $EXPECT_PATH"
  fi
else
  fail "① 正向：真实配方求值失败：$out"
fi

# ②③ 反向：改 electronVersion
for v in 44.7.0 99.0.0; do
  d="$(copy_tree "v$v")"
  set_electron_version "$d/packages/deepseek-harness-desktop/default.nix" "$v"
  out="$(eval_outpath "$d")"
  if [[ "$out" == /nix/store/* ]]; then
    fail "②/③ 反向（electronVersion=$v）：求值居然通过了（$out）——断言没起作用"
  elif grep -q "Electron $v " <<<"$out" && grep -q "43.7.7" <<<"$out" && grep -q "node-addon-require-builtin" <<<"$out"; then
    pass "②/③ 反向（electronVersion=$v）：求值失败，报错指明 Electron $v 与白名单 {43.7.7}"
  else
    fail "②/③ 反向（electronVersion=$v）：求值失败了但报错不符合预期：$(head -c 400 <<<"$out")"
  fi
done

# ④ 反向：删掉 0003 里 43.7.7 的 getter 形状样本 → 两处补丁不自洽
d="$(copy_tree "nosample")"
sed -i -E '/"electron-[0-9.]+-loong64"/d' "$d/patches/dsh-node-addon-loongarch/0003-loong64-accept-electron-clang-getter-shape.patch"
out="$(eval_outpath "$d")"
if [[ "$out" == /nix/store/* ]]; then
  fail "④ 反向（删 getter 样本）：求值居然通过了——补丁自洽检查没起作用"
elif grep -q "不自洽" <<<"$out" && grep -q "0002" <<<"$out" && grep -q "0003" <<<"$out"; then
  pass "④ 反向（删 getter 样本）：求值失败，报错说明指纹表（0002）与 getter 形状（0003）不自洽"
else
  fail "④ 反向（删 getter 样本）：求值失败了但报错不符合预期：$(head -c 400 <<<"$out")"
fi

echo "==> 结果：$((4 - failures))/4 通过（含正向 1 条、反向 3 条）"
[ "$failures" -eq 0 ]
