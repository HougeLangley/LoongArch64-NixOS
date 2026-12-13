#!/usr/bin/env bash
# test-check-published.sh —— check-published.sh 的替身测试（不连真缓存、不需要 nix）。
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
SCRIPT="$HERE/check-published.sh"
T="$(mktemp -d /tmp/tcp.XXXXXX)"; trap 'rm -rf "$T"' EXIT
PASS=0; FAIL=0
ok() { PASS=$((PASS+1)); echo "  ok $PASS - $1"; }
bad() { FAIL=$((FAIL+1)); echo "  FAIL $FAIL - $1"; }

mkdir -p "$T/product"; echo fake > "$T/product/README"
cat > "$T/nix-store" <<NS
#!/usr/bin/env bash
printf '%s\n' /nix/store/aaa-chromium-loong-wrapped-158.0.8127.107 /nix/store/bbb-dep-a /nix/store/ccc-dep-b
NS
chmod +x "$T/nix-store"
cat > "$T/curl" <<CU
#!/usr/bin/env bash
if [ -f "$T/unreachable" ]; then printf 000; exit 0; fi
case "\$*" in
  *bbb*) if [ -f "$T/missing" ]; then printf 404; else printf 200; fi ;;
  *) printf 200 ;;
esac
CU
chmod +x "$T/curl"
export NIX_STORE_CMD="$T/nix-store" CURL_CMD="$T/curl"

out=$(bash "$SCRIPT" "$T/product" "https://cache.example" 2>&1); rc=$?
if [ "$rc" = 0 ] && grep -q "OK：3 个路径都在缓存" <<<"$out"; then ok "全部在 → OK（3 个路径）"; else bad "全部在"; echo "$out"; fi

touch "$T/missing"
out=$(bash "$SCRIPT" "$T/product" "https://cache.example" 2>&1); rc=$?
rm -f "$T/missing"
if [ "$rc" = 1 ] && grep -q "bbb-dep-a" <<<"$out" && grep -q "1 个路径在缓存里查不到" <<<"$out"; then ok "缺一个 → FAIL 并列出 bbb"; else bad "缺一个"; echo "$out"; fi
if grep -q "bbb-dep-a" <<<"$out" && ! grep -q "aaa-chromium" <<<"$out"; then ok "只列缺失、不列正常"; else bad "缺失列表不准"; echo "$out"; fi

touch "$T/unreachable"
out=$(bash "$SCRIPT" "$T/product" "https://cache.example" 2>&1); rc=$?
rm -f "$T/unreachable"
if [ "$rc" = 2 ] && grep -q "缓存不可达" <<<"$out"; then ok "URL 不可达 → 无法判断（2）"; else bad "URL 不可达"; echo "$out"; fi

out=$(bash "$SCRIPT" 2>&1); rc=$?
if [ "$rc" = 2 ] && grep -q "用法" <<<"$out"; then ok "缺参数 → 用法/2"; else bad "缺参数"; echo "$out"; fi

echo "SUMMARY pass=$PASS fail=$FAIL"
[ "$FAIL" -eq 0 ]
