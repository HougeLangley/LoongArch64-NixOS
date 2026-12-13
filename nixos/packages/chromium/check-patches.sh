#!/usr/bin/env bash
# check-patches.sh —— Chromium 补丁系列自助检查（2026-12-13 加）。
# 用法：check-patches.sh <Chromium 源码树路径> [--series <逗号分隔补丁文件>]
# 默认补丁清单从同目录 flake.nix 解析（abbsPatches + 尾部四支，按 apply 顺序）；
# 单一出处保证：清单只从 flake.nix 读，不手抄。对每支补丁在临时副本上按顺序
# 真实应用后 dry-run 下一支（保证顺序语义），输出：序号、文件名、结果（可应用/
# 偏移 N 行/失败+hunk 摘要）、耗时；任一失败退出 1；全程只读（源码树用临时副本）。
set -Eeuo pipefail
die() { echo "错误：$*" >&2; exit "${2:-1}"; }

HERE=$(cd "$(dirname "$0")" && pwd)
SERIES=
SRC=

usage() {
  echo "用法：check-patches.sh <源码树路径> [--series 补丁1,补丁2,…]"
  exit "${1:-0}"
}

while [ $# -gt 0 ]; do
  case "$1" in
    --series) SERIES=$2; shift 2 ;;
    -h|--help) usage 0 ;;
    -*) die "未知参数：$1" 2 ;;
    *) SRC=$1; shift ;;
  esac
done

[ -n "$SRC" ] || usage 1
[ -d "$SRC" ] || { echo "错误：源码树不存在：$SRC" >&2; exit 2; }
# 源码树非空检查（至少一个文件）
if ! find "$SRC" -type f -print -quit 2>/dev/null | grep -q .; then
  echo "错误：源码树为空：$SRC" >&2
  exit 2
fi

# 解析补丁清单（单一出处：flake.nix）
if [ -n "$SERIES" ]; then
  IFS=',' read -ra PATCHES <<< "$SERIES"
else
  mapfile -t PATCHES < <(
    cd "$HERE" && nix eval --raw .#chromiumLoong.patches --apply 'p: builtins.concatStringsSep "\n" (builtins.map (x: builtins.toString x) p)' 2>/dev/null
  ) || true
  if [ "${#PATCHES[@]}" -eq 0 ] || [ -z "${PATCHES[0]}" ]; then
    echo "错误：需要 nix eval 取补丁清单，请用有 nix 的机器运行" >&2
    exit 2
  fi
fi
[ "${#PATCHES[@]}" -gt 0 ] || { echo "错误：补丁清单为空" >&2; exit 2; }

WORK=$(mktemp -d /tmp/check-patches.XXXXXX)
trap 'rm -rf "$WORK"' EXIT
cp -a "$SRC/." "$WORK/tree/"

echo "== 补丁检查：$(basename "$SRC")  共 ${#PATCHES[@]} 支 =="
FAIL=0
i=0
for p in "${PATCHES[@]}"; do
  i=$((i+1))
  pf=$(basename "$p")
  t0=$(date +%s%N)
  # 顺序语义：先 dry-run 检查，再真实应用（应用到临时副本，供下一支 dry-run）
  err=$(patch -d "$WORK/tree" -p1 --dry-run --batch < "$p" 2>&1) && res=0 || res=$?
  t1=$(date +%s%N)
  ms=$(( (t1 - t0) / 1000000 ))
  if [ $res -eq 0 ]; then
    # 检查偏移：patch --dry-run 输出里 Hunk 行带 offset 字样
    off=$(patch -d "$WORK/tree" -p1 --dry-run --batch < "$p" 2>&1 | grep -oE 'offset [-0-9]+ lines?' | grep -oE '[-0-9]+' | head -1 || true)
    if [ -n "$off" ]; then
      printf '%3d  %-52s  偏移 %s 行  (%dms)\n' "$i" "$pf" "$off" "$ms"
    else
      printf '%3d  %-52s  可应用  (%dms)\n' "$i" "$pf" "$ms"
    fi
    patch -d "$WORK/tree" -p1 --batch < "$p" > /dev/null 2>&1
  else
    FAIL=1
    rej=$(echo "$err" | grep -E '^Hunk|^FAILED|rej|hunk' | head -3 | tr '\n' '|')
    printf '%3d  %-52s  失败(rc=%d)  (%dms)  %s\n' "$i" "$pf" "$res" "$ms" "$rej"
    echo "$err" | grep -E '^Hunk|FAILED|hunk|reject' | head -3 | sed 's/^/     └ /'
  fi
done
echo "== 结果：$( [ $FAIL -eq 0 ] && echo 全部可应用 || echo 有失败支 ) =="
exit $FAIL
