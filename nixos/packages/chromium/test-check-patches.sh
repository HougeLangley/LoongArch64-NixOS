#!/usr/bin/env bash
# test-check-patches.sh —— check-patches.sh 的替身测试（2026-12-13 加）。
# 夹具：微型源码树 + 三支合成补丁。覆盖：
#   T1 全部可应用 → 退出 0；T2 一支偏移 → 报「偏移」且退出 0；
#   T3 一支失败 → 继续检查其余支、总表如实、退出 1；
#   T4 源码树缺失/为空 → 明确报错退出 2。
# 通过 --series 传合成补丁清单（不依赖 flake.nix / nix eval）。
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
CP=$HERE/check-patches.sh
T=$(mktemp -d /tmp/nx327-test.XXXXXX)

PASS=0; FAIL=0
ok()  { PASS=$((PASS+1)); echo "ok $PASS - $1"; }
bad() { FAIL=$((FAIL+1)); echo "FAIL $FAIL - $1"; }
cleanup() { rm -rf "$T"; }
trap cleanup EXIT

# ---------- 夹具 ----------
mkdir -p "$T/tree/src"
echo "line one"   > "$T/tree/src/a.txt"
echo "line two"   > "$T/tree/src/b.txt"
echo "line three" > "$T/tree/src/c.txt"
echo "original"   > "$T/tree/src/d.txt"

mkdir -p "$T/patches"
# P1 可应用：给 a.txt 追加一行
cat > "$T/patches/p1.patch" <<'P1'
--- a/src/a.txt
+++ b/src/a.txt
@@ -1 +1,2 @@
 line one
+added by p1
P1
# P2 可应用但有偏移：对 b.txt 第 1 行加上下文，实际内容已偏移
cat > "$T/patches/p2-offset.patch" <<'P2'
--- a/src/b.txt
+++ b/src/b.txt
@@ -1,3 +1,4 @@
 line two
 line two
 line two
+added by p2
P2
# 造出带前置行的 b.txt（p2 的上下文从第 2 行开始匹配 → 偏移 1）
cat > "$T/tree/src/b.txt" <<'B'
preamble line
line two
line two
line two
B
# P3 失败：对 c.txt 的不存在内容打补丁
cat > "$T/patches/p3-fail.patch" <<'P3'
--- a/src/c.txt
+++ b/src/c.txt
@@ -1 +1 @@
-THIS LINE DOES NOT EXIST
+replaced
P3

# ---------- T1 全部可应用 → 退出 0 ----------
echo "== T1 全部可应用 =="
rm -rf "$T/t1" && cp -a "$T/tree" "$T/t1"
out=$("$CP" "$T/t1" --series "$T/patches/p1.patch,$T/patches/p2-offset.patch" 2>&1); rc=$?
if [ $rc -eq 0 ] && printf '%s' "$out" | grep -q '可应用'; then
  ok "T1 全部可应用，退出 0"
else bad "T1（rc=$rc）out=$(printf '%s' "$out" | tail -2 | tr '\n' '|')"; fi

# ---------- T2 一支偏移 → 报「偏移」且退出 0 ----------
echo "== T2 一支偏移 =="
rm -rf "$T/t2" && cp -a "$T/tree" "$T/t2"
out=$("$CP" "$T/t2" --series "$T/patches/p1.patch,$T/patches/p2-offset.patch" 2>&1); rc=$?
if [ $rc -eq 0 ] && printf '%s' "$out" | grep -q '偏移'; then
  ok "T2 报「偏移」且退出 0"
else bad "T2（rc=$rc）out=$(printf '%s' "$out" | tail -2 | tr '\n' '|')"; fi

# ---------- T3 一支失败 → 退出 1、其余支仍检查 ----------
echo "== T3 一支失败 =="
rm -rf "$T/t3" && cp -a "$T/tree" "$T/t3"
out=$("$CP" "$T/t3" --series "$T/patches/p1.patch,$T/patches/p3-fail.patch" 2>&1); rc=$?
if [ $rc -eq 1 ] && printf '%s' "$out" | grep -q '失败' && printf '%s' "$out" | grep -q 'p3-fail'; then
  ok "T3 失败支报出、退出 1"
else bad "T3（rc=$rc）"; fi
# p1 在 p3 之前仍然被报告
printf '%s' "$out" | grep -q 'p1' && ok "T3b 失败支之前的支仍被检查" || bad "T3b 失败支之前的支未报告"

# ---------- T4 源码树缺失/为空 → 退出 2 ----------
echo "== T4 源码树缺失/为空 =="
out=$("$CP" "$T/nonexistent" --series "$T/patches/p1.patch" 2>&1); rc=$?
if [ $rc -eq 2 ] && printf '%s' "$out" | grep -q '源码树不存在'; then
  ok "T4a 源码树缺失：退出 2 并报错"
else bad "T4a（rc=$rc）"; fi
mkdir -p "$T/empty-tree"
out=$("$CP" "$T/empty-tree" --series "$T/patches/p1.patch" 2>&1); rc=$?
if [ $rc -eq 2 ] && printf '%s' "$out" | grep -q '源码树为空'; then
  ok "T4b 源码树为空：退出 2 并报错"
else bad "T4b（rc=$rc）"; fi

# ---------- 清理 ----------
rm -rf "$T/patches" "$T/tree" "$T/t1" "$T/t2" "$T/t3"

echo
echo "通过 $PASS 项，失败 $FAIL 项"
[ "$FAIL" -eq 0 ]
