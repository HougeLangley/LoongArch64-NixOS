#!/usr/bin/env bash
# 检查 deepseek-harness-desktop 启动包装里的 .dsh-fixdeps 行为：
# 只改 dsh/pnpm、保留其它字段、按时间戳备份、原子替换；JSON 无效或键缺失时不改并写日志；
# 重复启动是幂等的。
# 用法：OUT=<包路径> bash test-fixdeps.sh
set -u
OUT="${OUT:?需要 OUT=<deepseek-harness-desktop 的商店路径>}"
OUT_REAL="$(readlink -f "$OUT" 2>/dev/null || printf '%s' "$OUT")"
HELPER="$OUT_REAL/bin/.dsh-fixdeps"
EXPECT_DSH="$OUT_REAL/lib/DSH Tauri/resources/dsh"
EXPECT_PNPM="$OUT_REAL/lib/DSH Tauri/resources/pnpm"
[ -x "$HELPER" ] || { echo "找不到可执行的 $HELPER" >&2; exit 97; }

TMP="$(mktemp -d "${TMPDIR:-/tmp}/dsh-fixdeps-test.XXXXXX")" || exit 1
trap 'rm -rf -- "$TMP"' EXIT
mkdir -p "$TMP/home"
fail=0
fail_msg() { echo "FAIL: $*" >&2; fail=1; }

run_fixdeps() {
  local data="$1"
  HOME="$TMP/home" XDG_DATA_HOME="$data" "$HELPER" >"$TMP/last.out" 2>"$TMP/last.err"
  return $?
}

backup_count() {
  find "$1/dsh-tauri" -maxdepth 1 -type f -name 'dependencies.json.bak-*' 2>/dev/null | wc -l | tr -d ' '
}

# 1. 正常 JSON：只改 dsh/pnpm，node 与其它字段不变，并生成备份。
d1="$TMP/data1"
mkdir -p "$d1/dsh-tauri"
cat > "$d1/dsh-tauri/dependencies.json" <<'JSON'
{
  "dsh": "/old/dsh",
  "node": null,
  "pnpm": "/old/pnpm",
  "git": "/old/git",
  "extra": {
    "keep": true
  }
}
JSON
cp -p "$d1/dsh-tauri/dependencies.json" "$TMP/orig1.json"
if run_fixdeps "$d1"; then :; else fail_msg "正常 JSON 时辅助脚本退出码非 0"; fi
FILE="$d1/dsh-tauri/dependencies.json" EXP_DSH="$EXPECT_DSH" EXP_PNPM="$EXPECT_PNPM" node --input-type=module <<'NODE'
import fs from 'node:fs';
const j = JSON.parse(fs.readFileSync(process.env.FILE, 'utf8'));
const ok = j.dsh === process.env.EXP_DSH && j.pnpm === process.env.EXP_PNPM
  && j.node === null && j.git === '/old/git' && j.extra && j.extra.keep === true;
if (!ok) {
  console.error(JSON.stringify(j, null, 2));
  process.exit(1);
}
NODE
[ $? -eq 0 ] || fail_msg "正常 JSON 改写结果不符合预期（只应改 dsh/pnpm）"
grep -q 'updated dsh/pnpm' "$TMP/last.err" || fail_msg "改写成功时没有写日志"
b1="$(find "$d1/dsh-tauri" -maxdepth 1 -type f -name 'dependencies.json.bak-*' | head -n 1)"
[ -n "$b1" ] || fail_msg "没有生成时间戳备份"
if [ -n "$b1" ]; then
  cmp -s "$b1" "$TMP/orig1.json" || fail_msg "备份内容不是改写前的原文"
fi

# 2. 同一份数据再运行一次：不再生成备份，内容不变（幂等）。
count_before="$(backup_count "$d1")"
sha_before="$(sha256sum "$d1/dsh-tauri/dependencies.json" | cut -d' ' -f1)"
if run_fixdeps "$d1"; then :; else fail_msg "幂等运行时辅助脚本退出码非 0"; fi
count_after="$(backup_count "$d1")"
sha_after="$(sha256sum "$d1/dsh-tauri/dependencies.json" | cut -d' ' -f1)"
[ "$count_before" = "$count_after" ] || fail_msg "幂等运行又生成了备份"
[ "$sha_before" = "$sha_after" ] || fail_msg "幂等运行改变了文件"

# 3. JSON 解析失败：不动文件、不备份、写日志、退出 0。
d2="$TMP/data2"
mkdir -p "$d2/dsh-tauri"
printf '{not-json\n' > "$d2/dsh-tauri/dependencies.json"
cp -p "$d2/dsh-tauri/dependencies.json" "$TMP/orig2.json"
if run_fixdeps "$d2"; then :; else fail_msg "无效 JSON 时辅助脚本应退出 0"; fi
cmp -s "$d2/dsh-tauri/dependencies.json" "$TMP/orig2.json" || fail_msg "无效 JSON 被改动了"
[ "$(backup_count "$d2")" = "0" ] || fail_msg "无效 JSON 不应生成备份"
grep -q 'invalid JSON' "$TMP/last.err" || fail_msg "无效 JSON 没有写日志"

# 4. 键缺失：不动文件、不备份、写日志。
d3="$TMP/data3"
mkdir -p "$d3/dsh-tauri"
cat > "$d3/dsh-tauri/dependencies.json" <<'JSON'
{"dsh": "/old/dsh", "node": null}
JSON
cp -p "$d3/dsh-tauri/dependencies.json" "$TMP/orig3.json"
if run_fixdeps "$d3"; then :; else fail_msg "键缺失时辅助脚本应退出 0"; fi
cmp -s "$d3/dsh-tauri/dependencies.json" "$TMP/orig3.json" || fail_msg "键缺失时文件被改动了"
[ "$(backup_count "$d3")" = "0" ] || fail_msg "键缺失时不应生成备份"
grep -q 'lacks dsh or pnpm' "$TMP/last.err" || fail_msg "键缺失没有写日志"

# 5. 文件不存在：不创建、退出 0。
d4="$TMP/data4"
mkdir -p "$d4"
if run_fixdeps "$d4"; then :; else fail_msg "文件不存在时辅助脚本应退出 0"; fi
[ ! -e "$d4/dsh-tauri/dependencies.json" ] || fail_msg "文件不存在时不应创建它"

if [ "$fail" -eq 0 ]; then
  echo "test-fixdeps: PASS (expected dsh=$EXPECT_DSH, pnpm=$EXPECT_PNPM)"
fi
exit "$fail"
