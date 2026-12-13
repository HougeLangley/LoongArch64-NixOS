#!/usr/bin/env bash
# test-check-desktop-closure.sh —— check-desktop-closure.sh 的纯本地夹具测试：
# 不连真实分发服务器、不依赖 nix 求值（用 --paths-file 注入固定的 store 路径清单；
# 替身 curl 按夹具目录回答 200/404/超时/网络错误）。
set -uo pipefail

REPO=$(cd "$(dirname "$(readlink -f "$0")")/../.." && pwd)
UNDER_TEST="$REPO/nixos/cache-node/check-desktop-closure.sh"
T=$(mktemp -d /tmp/chkdesk-test.XXXXXX)
trap 'rm -rf "$T"' EXIT
PASS=0; FAIL=0
ok()  { PASS=$((PASS+1)); echo "ok $PASS - $1"; }
bad() { FAIL=$((FAIL+1)); echo "FAIL - $1"; }

mkdir -p "$T/bin" "$T/narinfo"
cat > "$T/bin/curl" <<'EOF'
#!/usr/bin/env bash
# 替身 curl：最后一个参数是 URL；按夹具目录决定 200/404；可模拟全部超时或指定 hash 网络错误。
url="${*: -1}"
echo "CURL $url" >> "$FAKE_CURL_LOG"
[ "${FAKE_CURL_TIMEOUT:-0}" = "1" ] && exit 28
case "$url" in
  */nix-cache-info) echo 200; exit 0 ;;
esac
hash="$(basename "$url" .narinfo)"
# 可注入「前 N 次失败、之后成功」：FAKE_CURL_FAIL_HASH + FAKE_CURL_FAIL_FIRST_N + 计数文件
if [ -n "${FAKE_CURL_FAIL_HASH:-}" ] && [ "$hash" = "$FAKE_CURL_FAIL_HASH" ]; then
  n=$(cat "${FAKE_CURL_FAILCOUNT:-/dev/null}" 2>/dev/null || echo 0); n=${n:-0}
  if [ "$n" -lt "${FAKE_CURL_FAIL_FIRST_N:-1}" ]; then
    [ -n "${FAKE_CURL_FAILCOUNT:-}" ] && echo $((n + 1)) > "$FAKE_CURL_FAILCOUNT"
    echo 000; exit 7
  fi
fi
if [ -n "${FAKE_CURL_ERROR_HASH:-}" ] && [ "$hash" = "$FAKE_CURL_ERROR_HASH" ]; then
  echo 000; exit 7
fi
if [ -f "$FAKE_NARINFO_DIR/$hash.narinfo" ]; then echo 200; else echo 404; fi
exit 0
EOF
chmod +x "$T/bin/curl"
export PATH="$T/bin:$PATH"
export FAKE_CURL_LOG="$T/curl.log" FAKE_NARINFO_DIR="$T/narinfo"
export DESKTOP_CHECK_RETRY_DELAY=0
export DESKTOP_CHECK_TIMEOUT=2
export DESKTOP_CHECK_ATTEMPTS=2

H1=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
H2=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
H3=cccccccccccccccccccccccccccccccc
P1="/nix/store/$H1-openssl-3.0.13"
P2="/nix/store/$H2-glibc-2.40"
P3="/nix/store/$H3-python3-3.12.8"
printf '%s\n' "$P1" "$P2" "$P3" > "$T/paths.txt"
touch "$T/narinfo/$H1.narinfo" "$T/narinfo/$H2.narinfo" "$T/narinfo/$H3.narinfo"

echo "== C1 全部可取到 → 通过，不误报 =="
: > "$FAKE_CURL_LOG"
OUT="$(bash "$UNDER_TEST" --paths-file "$T/paths.txt" 2>&1)"; RC=$?
[ "$RC" = 0 ] && ok "C1 退出码 0" || bad "C1 退出码 $RC"
echo "$OUT" | grep -q "store 路径总数：3" && ok "C1 总数 3" || bad "C1 总数行不对"
echo "$OUT" | grep -q "可取到：3" && ok "C1 可取到 3" || bad "C1 可取到数不对"
echo "$OUT" | grep -q "缺失：0" && ok "C1 缺失 0" || bad "C1 缺失数不对"
echo "$OUT" | grep -q "查询失败（网络或非 404 响应）：0" && ok "C1 查询失败 0" || bad "C1 查询失败数不对"
echo "$OUT" | grep -q "✓ 通过" && ok "C1 报通过" || bad "C1 没报通过"
echo "$OUT" | grep -q "本周因缺产物未更新" && bad "C1 全部命中却列了缺失" || ok "C1 没有误报缺失"

echo "== C2 缺 1 个 → 列出「本周因缺产物未更新」并统计一致 =="
rm -f "$T/narinfo/$H2.narinfo"
OUT="$(bash "$UNDER_TEST" --paths-file "$T/paths.txt" 2>&1)"; RC=$?
[ "$RC" = 1 ] && ok "C2 退出码 1（缺失）" || bad "C2 退出码 $RC"
echo "$OUT" | grep -q "可取到：2" && ok "C2 可取到 2" || bad "C2 可取到数不对"
echo "$OUT" | grep -q "缺失：1" && ok "C2 缺失 1" || bad "C2 缺失数不对"
echo "$OUT" | grep -q "本周因缺产物未更新：glibc-2.40" && ok "C2 列出缺失包名" || bad "C2 缺失包名不对"
echo "$OUT" | grep -q "缺失明细（按包名聚合）" && ok "C2 有缺失明细段" || bad "C2 缺缺失明细段"
[ "$(echo "$OUT" | grep -c '路径：')" = "1" ] && ok "C2 明细路径条数与缺失数一致" || bad "C2 明细路径条数不一致"
echo "$OUT" | grep -q "✓ 通过" && bad "C2 有缺失却报通过" || ok "C2 没有误报通过"

echo "== C3 全部查询超时 → 「无法判断（分发服务器不可达）」，不得报缺失或通过 =="
: > "$FAKE_CURL_LOG"
OUT="$(FAKE_CURL_TIMEOUT=1 bash "$UNDER_TEST" --paths-file "$T/paths.txt" 2>&1)"; RC=$?
[ "$RC" = 2 ] && ok "C3 退出码 2（无法判断）" || bad "C3 退出码 $RC"
echo "$OUT" | grep -q "无法判断（分发服务器不可达）" && ok "C3 明确报无法判断" || bad "C3 没报无法判断"
echo "$OUT" | grep -q "✓ 通过" && bad "C3 网络不通却报通过" || ok "C3 没有误报通过"
echo "$OUT" | grep -q "本周因缺产物未更新" && bad "C3 网络不通却报缺失" || ok "C3 没有误报缺失"
echo "$OUT" | grep -q "查询失败（网络或非 404 响应）：3" && ok "C3 查询失败 3" || bad "C3 查询失败数不对"
[ "$(grep -c '^CURL' "$FAKE_CURL_LOG")" = "6" ] && ok "C3 每个路径最多尝试 2 次（3×2）" || bad "C3 尝试次数不对（$(grep -c '^CURL' "$FAKE_CURL_LOG")）"

echo "== C4 个别路径网络错误、其余命中 → 仍「无法判断」，不报通过 =="
OUT="$(FAKE_CURL_ERROR_HASH=$H3 bash "$UNDER_TEST" --paths-file "$T/paths.txt" 2>&1)"; RC=$?
[ "$RC" = 2 ] && ok "C4 退出码 2" || bad "C4 退出码 $RC"
echo "$OUT" | grep -q "无法判断（分发服务器查询失败）" && ok "C4 报无法判断（不是不可达）" || bad "C4 文案不对"
echo "$OUT" | grep -q "查询失败（网络或非 404 响应）：1" && ok "C4 查询失败 1" || bad "C4 查询失败数不对"
echo "$OUT" | grep -q "✓ 通过" && bad "C4 有查询失败却报通过" || ok "C4 没有误报通过"

echo "== C5 同类包缺两条 → 包名只聚合一次、两条路径都列出 =="
H4=dddddddddddddddddddddddddddddddd
P4="/nix/store/$H4-glibc-2.40"
printf '%s\n' "$P2" "$P4" > "$T/paths2.txt"
OUT="$(bash "$UNDER_TEST" --paths-file "$T/paths2.txt" 2>&1)"; RC=$?
[ "$RC" = 1 ] && ok "C5 退出码 1" || bad "C5 退出码 $RC"
echo "$OUT" | grep -q "缺失：2" && ok "C5 缺失 2" || bad "C5 缺失数不对"
[ "$(echo "$OUT" | grep -o '本周因缺产物未更新：glibc-2.40' | wc -l)" = "1" ] && ok "C5 包名只列一次（按包名聚合）" || bad "C5 包名聚合不对"
[ "$(echo "$OUT" | grep -c '路径：')" = "2" ] && ok "C5 两条路径都列出" || bad "C5 路径条数不对"

echo "== C6 用法/输入错误 → 退出码 3 =="
OUT="$(bash "$UNDER_TEST" --paths-file "$T/no-such-file" 2>&1)"; RC=$?
[ "$RC" = 3 ] && ok "C6 清单不存在 rc=3" || bad "C6 清单不存在 rc=$RC"
: > "$T/empty.txt"
OUT="$(bash "$UNDER_TEST" --paths-file "$T/empty.txt" 2>&1)"; RC=$?
[ "$RC" = 3 ] && ok "C6 空清单 rc=3" || bad "C6 空清单 rc=$RC"
OUT="$(bash "$UNDER_TEST" --concurrency nope --paths-file "$T/paths.txt" 2>&1)"; RC=$?
[ "$RC" = 3 ] && ok "C6 非数字并发数 rc=3" || bad "C6 非数字并发数 rc=$RC"

echo "== C7 求值口径与发布作业一致（属性名唯一出处 nixos/deploy-attr.txt） =="
ATTR_FILE="$REPO/nixos/deploy-attr.txt"
[ -f "$ATTR_FILE" ] && [ "$(tr -d '[:space:]' < "$ATTR_FILE")" = "loongarch64" ] \
  && ok "唯一出处 nixos/deploy-attr.txt 是台式机实际部署属性 loongarch64" || bad "nixos/deploy-attr.txt 缺失或值不对"
grep -qF 'nixos/nixos/deploy-attr.txt' "$UNDER_TEST" 2>/dev/null || grep -qF 'deploy-attr.txt' "$UNDER_TEST" \
  && ok "检查脚本从同一出处读取属性名（不再按名字含 heavy 猜）" || bad "检查脚本没有从 nixos/deploy-attr.txt 读取属性"
grep -qF 'deploy-attr.txt' "$REPO/nixos/cache-node/publish.sh" \
  && ok "发布作业引用同一出处" || bad "发布作业没有引用 nixos/deploy-attr.txt"
grep -qE 'heavy' "$UNDER_TEST" && bad "检查脚本还有按名字含 heavy 猜的残留" || ok "检查脚本不再按名字含 heavy 猜"

echo "== C8 逐个检查整体没跑起来（xargs 失败）→ 无法判断，不得假通过 =="
mkdir -p "$T/failbin"
cat > "$T/failbin/xargs" <<'EOF'
#!/usr/bin/env bash
echo "xargs: fixture failure" >&2
exit 1
EOF
chmod +x "$T/failbin/xargs"
OUT="$(PATH="$T/failbin:$PATH" bash "$UNDER_TEST" --paths-file "$T/paths.txt" 2>&1)"; RC=$?
[ "$RC" = 2 ] && ok "C8 退出码 2（无法判断）" || bad "C8 退出码 $RC"
echo "$OUT" | grep -q "逐个检查没有跑完（已得结果 0 / 应有 3）" && ok "C8 指出结果条数不足" || bad "C8 没指出结果条数不足"
echo "$OUT" | grep -q "✓ 通过" && bad "C8 整体没跑却报通过" || ok "C8 没有假通过"
echo "$OUT" | grep -q "可取到：0" && ok "C8 如实显示已得结果为 0" || bad "C8 计数不对"


echo "== C9 从源码树求值：按台式机身份求值、求值后恢复笔记本身份（2026-12-13 加） =="
mkdir -p "$T/src/nixos/scripts" "$T/toplevel"
printf "loongarch64\n" > "$T/src/nixos/deploy-attr.txt"
touch "$T/narinfo/$H1.narinfo" "$T/narinfo/$H2.narinfo" "$T/narinfo/$H3.narinfo"  # C2 删过 H2，这里补齐
printf '{"userName":"desktopuser","authorizedKeys":["ssh-ed25519 AAAADesktopKey"]}\n' > "$T/desk-id.json"
printf '{"userName":"laptopuser","authorizedKeys":["ssh-ed25519 AAAALaptopKey"]}\n' > "$T/lap-id.json"
printf '#!/usr/bin/env bash\necho "APPLY $2" >> "$FAKE_ID_CALLS"\n[ "${FIXTURE_APPLY_FAIL:-0}" = 1 ] && exit 1\nexit 0\n' > "$T/src/nixos/scripts/apply-local-identity.sh"
chmod +x "$T/src/nixos/scripts/apply-local-identity.sh"
cat > "$T/bin/git" <<'EOF'
#!/usr/bin/env bash
echo "GIT $*" >> "$FAKE_ID_CALLS"
exit 0
EOF
cat > "$T/bin/nix" <<'EOF'
#!/usr/bin/env bash
echo "NIX $*" >> "$FAKE_ID_CALLS"
printf '%s\n' "$FAKE_TOPLEVEL"
EOF
cat > "$T/bin/nix-store" <<'EOF'
#!/usr/bin/env bash
echo "NIXSTORE $*" >> "$FAKE_ID_CALLS"
cat "$FAKE_PATHS_FILE"
EOF
chmod +x "$T/bin/git" "$T/bin/nix" "$T/bin/nix-store"
: > "$T/idcalls.log"
export FAKE_ID_CALLS="$T/idcalls.log" FAKE_TOPLEVEL="$T/toplevel" FAKE_PATHS_FILE="$T/paths.txt"
OUT="$(env DESKTOP_CHECK_IDENTITY="$T/desk-id.json" DESKTOP_CHECK_RESTORE_IDENTITY="$T/lap-id.json" \
      bash "$UNDER_TEST" --src "$T/src" 2>&1)"; RC=$?
[ "$RC" = 0 ] && ok "C9 身份求值路径 rc=0（闭包 3 条全部可取到）" || bad "C9 rc=$RC"
echo "$OUT" | grep -q "求值身份：台式机身份文件 $T/desk-id.json" && ok "C9 输出写明用的是台式机身份" || bad "C9 输出没写求值身份"
python3 - "$T/idcalls.log" "$T/desk-id.json" "$T/lap-id.json" <<'PY' && ok "C9 顺序：恢复主线→套台式机身份→求值→恢复主线→套笔记本身份" || bad "C9 身份顺序不对"
import sys
calls = [l.rstrip("\n") for l in open(sys.argv[1]) if l.strip()]
def idx(pred):
    for i, l in enumerate(calls):
        if pred(l): return i
    return -1
desk = idx(lambda l: l.startswith("APPLY ") and sys.argv[2] in l)
lapt = idx(lambda l: l.startswith("APPLY ") and sys.argv[3] in l)
nix = idx(lambda l: l.startswith("NIX eval"))
gits = [i for i, l in enumerate(calls) if l.startswith("GIT ")]
assert desk != -1 and nix > desk, (desk, nix)
assert lapt > nix, (nix, lapt)
assert any(g < desk for g in gits) and any(g > nix and g < lapt for g in gits), gits
PY

echo "== C10 台式机身份文件缺失 → rc=3（不静默按笔记本身份求值） =="
: > "$T/idcalls.log"
OUT="$(env DESKTOP_CHECK_IDENTITY="$T/no-such-id.json" bash "$UNDER_TEST" --src "$T/src" 2>&1)"; RC=$?
[ "$RC" = 3 ] && ok "C10 rc=3" || bad "C10 rc=$RC"
echo "$OUT" | grep -q "台式机身份文件缺失" && ok "C10 明确报身份文件缺失" || bad "C10 文案不对"
grep -q "^NIX eval" "$T/idcalls.log" && bad "C10 身份缺失却仍求值（会按错误身份算闭包）" || ok "C10 身份缺失时没有求值"

echo "== C11 套用台式机身份失败 → rc=3（不求值、不冒充成功） =="
OUT="$(env DESKTOP_CHECK_IDENTITY="$T/desk-id.json" DESKTOP_CHECK_RESTORE_IDENTITY="$T/lap-id.json" FIXTURE_APPLY_FAIL=1 \
      bash "$UNDER_TEST" --src "$T/src" 2>&1)"; RC=$?
[ "$RC" = 3 ] && ok "C11 rc=3" || bad "C11 rc=$RC"
echo "$OUT" | grep -q "套用台式机身份失败" && ok "C11 明确报套用失败" || bad "C11 文案不对"


echo

echo "== C12 属性唯一出处缺失 → rc=3（不按猜的名字求值） =="
mv "$T/src/nixos/deploy-attr.txt" "$T/deploy-attr.bak"
: > "$T/idcalls.log"
OUT="$(env DESKTOP_CHECK_IDENTITY="$T/desk-id.json" DESKTOP_CHECK_RESTORE_IDENTITY="$T/lap-id.json" \
      bash "$UNDER_TEST" --src "$T/src" 2>&1)"; RC=$?
[ "$RC" = 3 ] && ok "C12 rc=3" || bad "C12 rc=$RC"
echo "$OUT" | grep -q "找不到台式机部署属性唯一出处" && ok "C12 明确报属性出处缺失" || bad "C12 文案不对"
grep -q "^NIX eval" "$T/idcalls.log" && bad "C12 缺属性出处却仍求值" || ok "C12 缺属性出处时没有求值"
mv "$T/deploy-attr.bak" "$T/src/nixos/deploy-attr.txt"

echo "== C13 --tmp-tree 只读模式：临时副本求值、生产树零写入（2026-12-13 加） =="
mkdir -p "$T/msrc/nixos/modules" "$T/msrc/nixos/scripts" "$T/gitbin" "$T/toplevel"
printf 'DIRTY_MARKER_BEFORE\n' > "$T/msrc/nixos/modules/users.nix"
printf 'loongarch64\n' > "$T/msrc/nixos/deploy-attr.txt"
printf '#!/usr/bin/env bash\necho "APPLY_TMP $1 $2" >> "$TMP_CALLS"\nexit 0\n' > "$T/msrc/nixos/scripts/apply-local-identity.sh"
chmod +x "$T/msrc/nixos/scripts/apply-local-identity.sh"
cat > "$T/gitbin/git" <<'GITSH'
#!/usr/bin/env bash
echo "GIT_TMP $*" >> "$TMP_CALLS"
args=("$@"); i=0
while [ "$i" -lt "${#args[@]}" ]; do case "${args[$i]}" in -C) i=$((i+2));; *) break;; esac; done
cmd="${args[$i]:-}"; sub="${args[$((i+1))]:-}"
case "$cmd" in
  rev-parse) echo "deadbeefdeadbeefdeadbeefdeadbeefdeadbeef"; exit 0 ;;
  log) echo "deadbeef mainline"; exit 0 ;;
  diff) echo "nixos/modules/users.nix"; exit 0 ;;
  show) case "$sub" in *users.nix) printf 'MAINLINE_USERS\n'; exit 0 ;; *deploy-attr*) echo loongarch64; exit 0 ;; esac; exit 0 ;;
esac
exit 0
GITSH
cat > "$T/gitbin/nix" <<'NIXSH'
#!/usr/bin/env bash
echo "NIX_TMP pwd=$PWD args=$*" >> "$TMP_CALLS"
printf '%s\n' "$FAKE_TOPLEVEL"
NIXSH
cat > "$T/gitbin/nix-store" <<'NIXSTORESH'
#!/usr/bin/env bash
echo "NIXSTORE_TMP $*" >> "$TMP_CALLS"
cat "$FAKE_PATHS_FILE"
NIXSTORESH
chmod +x "$T/gitbin/"*
: > "$T/TMP_CALLS"
printf '%s\n' "$P1" "$P2" "$P3" > "$T/paths.txt"
OUT="$(env PATH="$T/gitbin:$T/bin:/usr/bin:/bin" TMP_CALLS="$T/TMP_CALLS" FAKE_TOPLEVEL="$T/toplevel" FAKE_PATHS_FILE="$T/paths.txt" \
      DESKTOP_CHECK_IDENTITY="$T/desk-id.json" DESKTOP_CHECK_RESTORE_IDENTITY="$T/lap-id.json" \
      bash "$UNDER_TEST" --src "$T/msrc" --tmp-tree 2>&1)"; RC=$?
[ "$RC" = 0 ] && ok "C13 --tmp-tree 求值成功（rc=0）" || bad "C13 rc=$RC（$(printf '%s' "$OUT" | tail -2 | tr '\n' '|')）"
echo "$OUT" | grep -q "只读模式：求值在临时副本上做" && ok "C13 输出说明只读模式" || bad "C13 缺只读模式说明"
grep -q "DIRTY_MARKER_BEFORE" "$T/msrc/nixos/modules/users.nix" && ok "C13 生产树的 users.nix 未被改写（零写入）" || bad "C13 生产树 users.nix 被改写了"
grep -q "APPLY_TMP /tmp/check-desktop-closure." "$T/TMP_CALLS" && ok "C13 身份套用在临时副本上" || bad "C13 身份没套在临时副本上（日志：$(grep APPLY_TMP "$T/TMP_CALLS" | head -1)）"
grep -q "NIX_TMP pwd=/tmp/check-desktop-closure.*/tree/nixos" "$T/TMP_CALLS" && ok "C13 求值在临时副本目录里跑" || bad "C13 求值目录不是临时副本（$(grep NIX_TMP "$T/TMP_CALLS" | head -1)）"
mkdir -p "$T/nogitbin"
printf '#!/usr/bin/env bash\nexit 1\n' > "$T/nogitbin/git"; chmod +x "$T/nogitbin/git"
OUT="$(env PATH="$T/nogitbin:$T/bin:/usr/bin:/bin" TMP_CALLS="$T/TMP_CALLS" FAKE_TOPLEVEL="$T/toplevel" FAKE_PATHS_FILE="$T/paths.txt" \
      DESKTOP_CHECK_IDENTITY="$T/desk-id.json" bash "$UNDER_TEST" --src "$T/msrc" --tmp-tree 2>&1)"; RC=$?
[ "$RC" = 3 ] && ok "C13b 源码树不是 git 仓库 → rc=3" || bad "C13b rc=$RC"
echo "$OUT" | grep -q "只读模式需要源码树是 git 仓库" && ok "C13b 文案明确说明需要 git 仓库" || bad "C13b 文案不对"

echo "===== 自测结果：$PASS 过 / $FAIL 失败 ====="
[ "$FAIL" = "0" ] && echo "SELFTEST_ALL_OK" || echo "SELFTEST_HAS_FAILURE"
exit "$FAIL"
echo "== C14 瞬时失败（前 2 次失败第 3 次成功）→ 重试后判通过、无告警 =="
FAKE_CURL_FAIL_HASH="transienthash" FAKE_CURL_FAIL_FIRST_N=2 FAKE_CURL_FAILCOUNT="$T/transient-count"
rm -f "$FAKE_CURL_FAILCOUNT"
: > "$FAKE_NARINFO_DIR/transienthash.narinfo"   # 第 3 次查询时 narinfo 在（会 200）
OUT="$(bash "$SCRIPT" --tmp-tree 2>&1)"; RC=$?
echo "$OUT" | grep -q "可取到：3" && ok "C14 瞬时失败重试后可取到 3" || bad "C14 可取到数不对"
echo "$OUT" | grep -q "其中 1 条查询在重试后成功" && ok "C14 日志写明重试恢复 1 条" || bad "C14 缺重试恢复日志"
echo "$OUT" | grep -q "无法判断" && bad "C14 不应报无法判断" || ok "C14 无假无法判断告警"
[ "$RC" = 0 ] && ok "C14 退出码 0" || bad "C14 退出码 $RC"

echo "== C15 重试有上限：持续失败 3 次后仍失败 → 如实无法判断并列出 =="
FAKE_CURL_FAIL_HASH="persistenthash" FAKE_CURL_FAIL_FIRST_N=99 FAKE_CURL_FAILCOUNT="$T/persistent-count"
rm -f "$FAKE_CURL_FAILCOUNT"
OUT="$(bash "$SCRIPT" --tmp-tree 2>&1)"; RC=$?
echo "$OUT" | grep -q "查询失败（网络或非 404 响应）：1" && ok "C15 重试耗尽计入查询失败 1" || bad "C15 查询失败数不对"
echo "$OUT" | grep -q "无法判断" && ok "C15 如实报无法判断" || bad "C15 未报无法判断"
[ "$RC" = 2 ] && ok "C15 退出码 2" || bad "C15 退出码 $RC"
unset FAKE_CURL_FAIL_HASH FAKE_CURL_FAIL_FIRST_N FAKE_CURL_FAILCOUNT
