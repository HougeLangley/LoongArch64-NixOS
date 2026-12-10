#!/usr/bin/env bash
# xnnpack-symbol-inventory.sh — xnnpack 符号清点工具（#67 P0 链，可复用）
# 用法: xnnpack-symbol-inventory.sh <chromium构建目录> <xnnpack源码目录>
#   例: xnnpack-symbol-inventory.sh /build/src/out/Release /nix/store/xxxx-source
# 产出:
#   /tmp/xnn-undef.txt   已构建归档的全部未定义符号（附来源归档）
#   /tmp/xnn-def.txt     源码树 .o 的已定义符号（附来源 .o）
#   /tmp/xnn-missing.txt 缺失符号清单（未定义-已定义差集）
#   stdout               缺失符号的源码定义文件定位（.cc/.h grep）
set -uo pipefail
BUILD="${1:?用法: $0 <build目录> <xnnpack源码目录>}"
SRC="${2:?用法: $0 <build目录> <xnnpack源码目录>}"
command -v nm >/dev/null || { echo "需要 nm（binutils）"; exit 2; }

echo "== 已构建归档的未定义符号 =="
find "$BUILD" -name 'libxnnpack*.a' 2>/dev/null | sort | while read -r a; do
  nm --undefined-only "$a" 2>/dev/null | awk -v f="$(basename "$a")" '$1=="U"{print $2, f}'
done | sort -u > /tmp/xnn-undef.txt
echo "未定义符号数: $(wc -l < /tmp/xnn-undef.txt)"

echo "== 源码树 .o 已定义符号 =="
find "$SRC" -name '*.o' 2>/dev/null | sort | while read -r o; do
  nm --defined-only "$o" 2>/dev/null | awk -v f="$(basename "$o")" '$2=="T"||$2=="W"||$2=="D"{print $3, f}'
done | sort -u > /tmp/xnn-def.txt
echo "已定义符号数: $(wc -l < /tmp/xnn-def.txt)"

echo "== 缺失符号清单 =="
comm -23 <(awk '{print $1}' /tmp/xnn-undef.txt | sort -u) <(awk '{print $1}' /tmp/xnn-def.txt | sort -u) > /tmp/xnn-missing.txt
echo "缺失符号数: $(wc -l < /tmp/xnn-missing.txt)"
cat /tmp/xnn-missing.txt

echo "== 缺失符号的源码定义文件定位 =="
while read -r sym; do
  echo "-- $sym:"
  grep -rln "$sym" "$SRC" --include='*.cc' --include='*.h' 2>/dev/null | head -2
done < /tmp/xnn-missing.txt
echo "== 完成（清单在 /tmp/xnn-*.txt，可复跑）=="
