#!/usr/bin/env bash
# test-check-patches.sh —— check-patches.sh 的替身测试（2026-12-13 加）。
# 夹具：微型源码树 + 三支合成补丁。覆盖：
#   T1 全部可应用 → 退出 0；T2 一支偏移 → 报「偏移」且退出 0；
#   T3 一支失败 → 继续检查其余支、总表如实、退出 1；
#   T4 源码树缺失/为空 → 明确报错退出 2。
# 通过 --series 传合成补丁清单（不依赖 flake.nix / nix eval）。
# T10 的夹具把源码上成只读位（目录 555、文件 444），验证临时副本放权且原树零改动。
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
CP=$HERE/check-patches.sh
T=$(mktemp -d /tmp/nx327-test.XXXXXX)

PASS=0; FAIL=0
ok()  { PASS=$((PASS+1)); echo "ok $PASS - $1"; }
bad() { FAIL=$((FAIL+1)); echo "FAIL $FAIL - $1"; }
cleanup() { chmod -R u+w "$T" 2>/dev/null; rm -rf "$T"; }
trap cleanup EXIT

# 只读夹具与「原树零改动」判定：目录 555、文件 444；状态包含权限位与内容哈希。
chmod_readonly_tree() {
  find "$1" -type d -exec chmod 555 {} + 2>/dev/null
  find "$1" -type f -exec chmod 444 {} + 2>/dev/null
}
is_readonly_tree() {
  [ -z "$(find "$1" -type d ! -perm 555 -print -quit 2>/dev/null)" ] &&
    [ -z "$(find "$1" -type f ! -perm 444 -print -quit 2>/dev/null)" ]
}
tree_state() {
  {
    find "$1" -printf '%M %y %P\n'
    find "$1" -type f -exec sha256sum {} + | LC_ALL=C sort
  } | LC_ALL=C sort | sha256sum | awk '{print $1}'
}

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

# ---------- T9 商店路径不存在 → 回退映射到脚本目录 ----------
echo "== T9 补丁路径回退映射 =="
# T8 的清理已删除夹具，此处重建（tree + patches）
mkdir -p "$T/tree/src" "$T/patches"
echo "line one" > "$T/tree/src/a.txt"
cat > "$T/patches/p1.patch" <<'P1R'
--- a/src/a.txt
+++ b/src/a.txt
@@ -1 +1,2 @@
 line one
+added by p1
P1R
rm -rf "$T/t9" && cp -a "$T/tree" "$T/t9"
# 造一个「商店副本路径不存在」的补丁引用：路径形如 /nix/store/…/nixos/packages/chromium/x.patch
FAKE_STORE="$T/fake-store/nixos/packages/chromium"
mkdir -p "$T/t9-as-here/nixos/packages/chromium" 2>/dev/null
cp "$T/patches/p1.patch" "$T/t9-as-here/nixos/packages/chromium/p1.patch" 2>/dev/null
# 直接用 --series 传一个不存在的路径（形如商店副本），脚本应报错列出缺的文件
out=$("$CP" "$T/t9" --series "/nix/store/nonexistent-source/nixos/packages/chromium/p1.patch" 2>&1); rc=$?
if [ $rc -eq 2 ] && printf '%s' "$out" | grep -q '补丁文件不存在'; then
  ok "T9a 商店路径不存在且克隆目录也没有 → 报错列出缺的文件（退出 2）"
else bad "T9a（rc=$rc）out=$(printf '%s' "$out" | tail -1)"; fi
# 把同名补丁放到脚本目录（克隆的 chromium 目录）→ 回退映射成功
REL="t9-fallback.patch"
cp "$T/patches/p1.patch" "$HERE/$REL"
out=$("$CP" "$T/t9" --series "/nix/store/nonexistent-source/nixos/packages/chromium/$REL" 2>&1); rc=$?
rm -f "$HERE/$REL"
if [ $rc -eq 0 ] && printf '%s' "$out" | grep -q '可应用'; then
  ok "T9b 商店路径不存在 → 回退映射到脚本目录同名文件，检查通过"
else bad "T9b（rc=$rc）out=$(printf '%s' "$out" | tail -1)"; fi

# ---------- T10 拼装模式：src + 子目录依赖 + 只改依赖文件的补丁 ----------
echo "== T10 拼装模式 =="
rm -rf "$T/asm" "$T/dep-src"
mkdir -p "$T/asm/src" "$T/dep-src/third_party/dawn"
echo "base" > "$T/asm/src/main.txt"
echo "dawn original" > "$T/dep-src/third_party/dawn/dawn.txt"
cat > "$T/patches/p10-dawn.patch" <<'P10'
--- a/src/third_party/dawn/dawn.txt
+++ b/src/third_party/dawn/dawn.txt
@@ -1 +1,2 @@
 dawn original
+patched by p10
P10
# 不拼装：直接对 src 检查（缺依赖文件）→ 失败支如实报、退出 1
# 上只读位（模拟商店产物：目录 555、文件 444）——工具须在临时副本里处理
chmod_readonly_tree "$T/asm/src"
asm_src_before=$(tree_state "$T/asm/src")
out=$("$CP" "$T/asm/src" --series "$T/patches/p10-dawn.patch" 2>&1); rc=$?
asm_src_after=$(tree_state "$T/asm/src")
if [ $rc -eq 1 ] && printf '%s' "$out" | grep -q '失败' \
  && is_readonly_tree "$T/asm/src" && [ "$asm_src_before" = "$asm_src_after" ]; then
  ok "T10a 不拼装：依赖文件缺失如实报失败（退出 1，原树未改）"
else bad "T10a（rc=$rc）"; fi
# 拼装：--series 无法表达 chromiumDeps（需 nix eval），用夹具模拟拼装后的树
# 直接验证拼装逻辑的等价场景：把依赖复制到位后检查通过
# 拼装后的完整树（含 dawn 依赖）也保持只读位，验证临时副本 + u+w 处理
chmod -R u+w "$T/asm" 2>/dev/null   # 先恢复可写才能拷入依赖
cp -r "$T/dep-src/third_party" "$T/asm/src/"
chmod_readonly_tree "$T/asm"
asm_before=$(tree_state "$T/asm")
# 树根是 asm（补丁路径 src/third_party/dawn/… 相对它）
out=$("$CP" "$T/asm" --series "$T/patches/p10-dawn.patch" 2>&1); rc=$?
asm_after=$(tree_state "$T/asm")
if [ $rc -eq 0 ] && printf '%s' "$out" | grep -q '可应用' \
  && is_readonly_tree "$T/asm" && [ "$asm_before" = "$asm_after" ]; then
  ok "T10b 依赖到位后（拼装效果）补丁可应用（退出 0，原树未改）"
else bad "T10b（rc=$rc）"; fi
echo "T10 原树校验（权限位+内容）：T10a $asm_src_before -> $asm_src_after；T10b $asm_before -> $asm_after"

echo
echo "通过 $PASS 项，失败 $FAIL 项"
[ "$FAIL" -eq 0 ]
