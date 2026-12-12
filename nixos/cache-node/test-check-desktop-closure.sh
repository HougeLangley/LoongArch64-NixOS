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

echo "== C7 求值口径与发布作业一致（属性从 publish.sh 取，不另写第二份） =="
PUB="$REPO/nixos/cache-node/publish.sh"
ATTR_PUB="$(grep -oE 'nixosConfigurations\.[A-Za-z0-9._-]*heavy[A-Za-z0-9._-]*\.config\.system\.build\.toplevel' "$PUB" | head -1)"
[ "$ATTR_PUB" = "nixosConfigurations.loongarch64-heavy.config.system.build.toplevel" ] \
  && ok "发布作业的台式机闭包属性是 loongarch64-heavy 的 toplevel" || bad "发布作业属性变了（$ATTR_PUB）"
grep -qF 'nixosConfigurations\.[A-Za-z0-9._-]*heavy' "$UNDER_TEST" \
  && ok "检查脚本从 publish.sh 提取同一属性" || bad "检查脚本没有从 publish.sh 提取属性"
grep -q 'PUBLISH_SH=' "$UNDER_TEST" && ok "检查脚本读取同目录 publish.sh" || bad "检查脚本没接 publish.sh"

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

echo
echo "===== 自测结果：$PASS 过 / $FAIL 失败 ====="
[ "$FAIL" = "0" ] && echo "SELFTEST_ALL_OK" || echo "SELFTEST_HAS_FAILURE"
exit "$FAIL"
