#!/usr/bin/env bash
# check-patches.sh —— Chromium 补丁系列自助检查（2026-12-13 加）。
# 用法：check-patches.sh <Chromium 源码树路径> [--series <逗号分隔补丁文件>]
# 默认补丁清单从同目录 flake.nix 解析（abbsPatches + 尾部四支，按 apply 顺序）；
# 单一出处保证：清单只从 flake.nix 读，不手抄。对每支补丁在临时副本上按顺序
# 真实应用后 dry-run 下一支（保证顺序语义），输出：序号、文件名、结果（可应用/
# 偏移 N 行/失败+hunk 摘要）、耗时；任一失败退出 1；全程只读（源码树用临时副本）。
# 源码树可为商店只读树（目录 555、文件 444）：非拼装模式先拷到临时副本并放开 u+w，原树不动。
set -Eeuo pipefail
die() { echo "错误：$*" >&2; exit "${2:-1}"; }

HERE=$(cd "$(dirname "$0")" && pwd)
SERIES=
SRC=
ASSEMBLE=0

usage() {
  echo "用法：check-patches.sh <源码树路径> [--series 补丁1,补丁2,…] [--assemble]"
  exit "${1:-0}"
}

while [ $# -gt 0 ]; do
  case "$1" in
    --series) SERIES=$2; shift 2 ;;
    --assemble) ASSEMBLE=1; shift ;;
    -h|--help) usage 0 ;;
    -*) die "未知参数：$1" 2 ;;
    *) SRC=$1; shift ;;
  esac
done

if [ "$ASSEMBLE" != 1 ]; then
  [ -n "$SRC" ] || usage 1
  [ -d "$SRC" ] || { echo "错误：源码树不存在：$SRC" >&2; exit 2; }
  # 源码树非空检查（至少一个文件）
  if ! find "$SRC" -type f -print -quit 2>/dev/null | grep -q .; then
    echo "错误：源码树为空：$SRC" >&2
    exit 2
  fi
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

# 补丁路径回退映射（2026-12-15 修，真实运行暴露）：nix eval 返回的本仓库补丁路径指向
# flake 源码在商店里的副本（/nix/store/…-source/nixos/packages/chromium/…），而求值并不
# 把源码复制进商店——该路径不存在。回退映射到本脚本所在目录（克隆目录）下的同名相对路径；
# 仍不存在的最后统一报错列出缺的文件。
MISSING=()
for i in "${!PATCHES[@]}"; do
  p=${PATCHES[$i]}
  if [ ! -e "$p" ]; then
    case "$p" in
      */nixos/packages/chromium/*)
        # 去掉 <商店副本>/nixos/packages/chromium/ 前缀后，剩余相对路径对应克隆的
        # chromium 目录本身（$HERE 即克隆里的 …/nixos/packages/chromium）
        rel=${p#*/nixos/packages/chromium/}
        if [ -e "$HERE/$rel" ]; then
          PATCHES[$i]="$HERE/$rel"
        else
          MISSING+=("$p")
        fi ;;
      *) MISSING+=("$p") ;;
    esac
  fi
done
if [ "${#MISSING[@]}" -gt 0 ]; then
  echo "错误：以下补丁文件不存在（商店副本与克隆目录均未找到）：" >&2
  printf '  %s\n' "${MISSING[@]}" >&2
  exit 2
fi

WORK=$(mktemp -d /tmp/check-patches.XXXXXX)
trap 'rm -rf "$WORK"' EXIT

if [ "$ASSEMBLE" = 1 ]; then
  # 拼装模式（2026-12-15 加，真实运行暴露）：这个 fork 的 Chromium 主源码与 gclient 依赖
  # 拆成多个商店输出（chromiumDeps：src + src/third_party/dawn 等各自一个 -source），
  # 构建在 unpackPhase 拼装（每个依赖 mkdir -p <路径>; cp -r <依赖输出>/. <路径>；
  # unpack=true 的用 unpackFile 解包），最后 sourceRoot=src。此处按构建同规则在临时目录
  # 拼装后再逐支检查。取舍：src 用 cp -r 完整复制而非 cp -al 硬链接——硬链接共享 inode，
  # chmod u+w 与 patch 原地写会污染只读的商店路径；完整复制多占约 3.5 GB 磁盘但安全。
  # 只保留「名称<TAB>0/1<TAB>/路径」格式的行——nix 的 warning（如 dirty tree）会混进输出
  mapfile -t DEPLINES < <(cd "$HERE" && nix eval --raw .#chromiumLoong.chromiumDeps --apply 'd: builtins.concatStringsSep "\n" (builtins.attrValues (builtins.mapAttrs (n: v: "${n}\t${if (v.unpack or false) then "1" else "0"}\t${v.outPath}") d))' 2>&1 | grep -E '^[^	]+	[01]	/' || true)
  [ "${#DEPLINES[@]}" -gt 0 ] || { echo "错误：chromiumDeps 求值失败（未取得任何依赖行；请在含 flake 的克隆目录运行）" >&2; exit 2; }
  mkdir -p "$WORK/tree"
  T_ASSEMBLE_START=$(date +%s)
  for line in "${DEPLINES[@]}"; do
    IFS=$'\t' read -r depname depunpack deppath <<< "$line"
    [ "$depname" = "src" ] || continue
    echo "拼装 src（cp -r 完整复制，约 3.5 GB，需要几分钟…）"
    mkdir -p "$WORK/tree/src"
    cp -r "$deppath"/. "$WORK/tree/src/"
  done
  for line in "${DEPLINES[@]}"; do
    IFS=$'\t' read -r depname depunpack deppath <<< "$line"
    [ "$depname" = "src" ] && continue
    echo "拼装 $depname"
    mkdir -p "$WORK/tree/$depname"
    if [ "$depunpack" = "1" ]; then
      tar -xf "$deppath" -C "$WORK/tree/$depname"
    else
      cp -r "$deppath"/. "$WORK/tree/$depname/"
    fi
  done
  chmod -R u+w "$WORK/tree"
  echo "拼装完成（耗时 $(( $(date +%s) - T_ASSEMBLE_START )) 秒）"
  # 与构建同规则：补丁在 sourceRoot=src 内应用（cwd=src），不是树根
  PATCH_DIR="$WORK/tree/src"
else
  cp -a "$SRC/." "$WORK/tree/"
  # 商店路径是只读权限位（555/444），cp -a 原样保留——patch 写 .rej / 建临时文件需要目录可写
  # （2026-12-16 教训：只读权限位下写临时文件会 Permission denied；非拼装模式先给临时副本
  # 放开 u+w，原源码树保持不动；测试夹具必须保留只读权限位才能覆盖这一点）
  chmod -R u+w "$WORK/tree"
  PATCH_DIR="$WORK/tree"
fi

echo "== 补丁检查：$(basename "$SRC")  共 ${#PATCHES[@]} 支 =="
FAIL=0
i=0
for p in "${PATCHES[@]}"; do
  i=$((i+1))
  pf=$(basename "$p")
  t0=$(date +%s%N)
  # 顺序语义：先 dry-run 检查，再真实应用（应用到临时副本，供下一支 dry-run）
  err=$(patch -d "$PATCH_DIR" -p1 --dry-run --batch < "$p" 2>&1) && res=0 || res=$?
  t1=$(date +%s%N)
  ms=$(( (t1 - t0) / 1000000 ))
  if [ $res -eq 0 ]; then
    # 检查偏移：patch --dry-run 输出里 Hunk 行带 offset 字样
    off=$(patch -d "$PATCH_DIR" -p1 --dry-run --batch < "$p" 2>&1 | grep -oE 'offset [-0-9]+ lines?' | grep -oE '[-0-9]+' | head -1 || true)
    if [ -n "$off" ]; then
      printf '%3d  %-52s  偏移 %s 行  (%dms)\n' "$i" "$pf" "$off" "$ms"
    else
      printf '%3d  %-52s  可应用  (%dms)\n' "$i" "$pf" "$ms"
    fi
    patch -d "$PATCH_DIR" -p1 --batch < "$p" > /dev/null 2>&1
  else
    FAIL=1
    rej=$(echo "$err" | grep -E '^Hunk|^FAILED|rej|hunk' | head -3 | tr '\n' '|')
    printf '%3d  %-52s  失败(rc=%d)  (%dms)  %s\n' "$i" "$pf" "$res" "$ms" "$rej"
    echo "$err" | grep -E '^Hunk|FAILED|hunk|reject' | head -3 | sed 's/^/     └ /'
  fi
done
echo "== 结果：$( [ $FAIL -eq 0 ] && echo 全部可应用 || echo 有失败支 ) =="
exit $FAIL
