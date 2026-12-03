#!/usr/bin/env bash
# R10（#78）单测：rev-resolve.sh / rev-check.sh 的七种情形（7 情形 / 10 断言）。
# 用法：./test-rev.sh   （纯本地夹具，不访问外网）
set -uo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
TMP=$(mktemp -d)
fails=0
check() {
  local name=$1 expect=$2 got=$3
  if [ "$expect" = "$got" ]; then echo "ok: $name"; else echo "FAIL: $name（期望 $expect，实得 $got）"; fails=$((fails + 1)); fi
}
PIN=0ff1aae797fc469769d26895ac2a393ba5a01e17
SHA=1111111111111111111111111111111111111111
SHA2=2222222222222222222222222222222222222222

# 1. 无文件 → 钉死值
got=$(UNSTABLE_REV_FILE="$TMP/none" UNSTABLE_PINNED=$PIN bash "$HERE/rev-resolve.sh" 2>/dev/null)
check "无文件回退钉死值" "$PIN" "$got"

# 2. 有合法值 → 原样传入
printf '%s\n' "$SHA" > "$TMP/rev"
got=$(UNSTABLE_REV_FILE="$TMP/rev" UNSTABLE_PINNED=$PIN bash "$HERE/rev-resolve.sh" 2>/dev/null)
check "合法文件值传入" "$SHA" "$got"

# 3. 非法值 → 回退 + 告警
printf 'not-a-sha\n' > "$TMP/revbad"
err=$(UNSTABLE_REV_FILE="$TMP/revbad" UNSTABLE_PINNED=$PIN bash "$HERE/rev-resolve.sh" 2>&1 >/dev/null)
got=$(UNSTABLE_REV_FILE="$TMP/revbad" UNSTABLE_PINNED=$PIN bash "$HERE/rev-resolve.sh" 2>/dev/null)
check "非法值回退钉死值" "$PIN" "$got"
case "$err" in WARN*) echo "ok: 非法值告警" ;; *) echo "FAIL: 非法值未告警"; fails=$((fails + 1)) ;; esac

# 4. rev-check API 不可达 → 保持旧值
printf '%s\n' "$SHA" > "$TMP/rev4"
UNSTABLE_REV_FILE="$TMP/rev4" UNSTABLE_BASE="$TMP" UNSTABLE_GITHUB_API="file://$TMP/missing.json" \
  bash "$HERE/rev-check.sh" >/dev/null 2>&1
check "API 失败保持旧值" "$SHA" "$(cat "$TMP/rev4")"

# 5. rev-check 遇到非法 sha → 拒绝覆盖，保持旧值
printf '{"sha":"abc"}\n' > "$TMP/bad.json"
printf '%s\n' "$SHA" > "$TMP/rev5"
UNSTABLE_REV_FILE="$TMP/rev5" UNSTABLE_BASE="$TMP" UNSTABLE_GITHUB_API="file://$TMP/bad.json" \
  bash "$HERE/rev-check.sh" >/dev/null 2>&1
check "API 非法 sha 拒绝" "$SHA" "$(cat "$TMP/rev5")"

# 6. rev-check 正常 bump + 0600 权限
printf '{"sha":"%s"}\n' "$SHA2" > "$TMP/good.json"
UNSTABLE_REV_FILE="$TMP/rev6" UNSTABLE_BASE="$TMP" UNSTABLE_GITHUB_API="file://$TMP/good.json" \
  bash "$HERE/rev-check.sh" >/dev/null 2>&1
check "正常 bump" "$SHA2" "$(cat "$TMP/rev6")"
check "写入权限 0600" "600" "$(stat -c %a "$TMP/rev6")"

# 7. rev-check 相同 sha → 文件不动、rev.json 记 same
printf '%s\n' "$SHA" > "$TMP/rev7"
printf '{"sha":"%s"}\n' "$SHA" > "$TMP/same.json"
UNSTABLE_REV_FILE="$TMP/rev7" UNSTABLE_BASE="$TMP" UNSTABLE_GITHUB_API="file://$TMP/same.json" \
  bash "$HERE/rev-check.sh" >/dev/null 2>&1
check "相同 rev 不覆盖文件" "$SHA" "$(cat "$TMP/rev7")"
if grep -q '"result":"same"' "$TMP/rev.json" 2>/dev/null; then echo "ok: 相同 rev 记录 same"; else echo "FAIL: 相同 rev 未记录 same"; fails=$((fails + 1)); fi

rm -rf "$TMP"
echo "----"
if [ "$fails" = 0 ]; then echo "全部通过"; else echo "失败 $fails 项"; exit 1; fi
