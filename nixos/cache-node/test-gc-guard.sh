#!/usr/bin/env bash
# test-gc-guard.sh —— gc.sh 的「夜间构建进行中就跳过」守卫替身测试（不碰真实商店与分发服务器）。
# 场景：G1 锁被持有 → 跳过；G2 无锁且夜间单元都不活动 → 走回收体；G3 锁已释放但续段单元处于
#       activating（段末增量发布期间）→ 必须跳过；G4 主运行器 / heavy 段 activating、fuser 缺失 → 跳过；
#       G5 守卫在回收之前；G7 完整单元名与 ActiveState 判断的静态断言；G6 最近 ok 输出注册 GC 根。
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
GC="$HERE/gc.sh"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
PASS=0; FAIL=0
ok()  { PASS=$((PASS+1)); echo "  ok $PASS - $1"; }
bad() { FAIL=$((FAIL+1)); echo "  FAIL $FAIL - $1"; }
mkdir -p "$T/bin" "$T/bin-nofuser" "$T/cache"
# 替身按真实行为造：
#   fuser —— GC_FUSER_HOLD=1 时报「锁被持有」。$T/bin-nofuser 里没有 fuser，用来模拟「fuser 不在 PATH」。
#   systemctl —— 只模拟脚本用到的 `show -p ActiveState --value <单元>`：GC_UNIT_ACTIVATING 里列出的
#     **完整单元名**输出 activating，其余输出 inactive（真实系统上短名字 LoadState=not-found，同样不会
#     被判为活动中——所以写错单元名的写法在这里会露出）；别的子命令一律报错（脚本不该用）。
cat > "$T/bin/fuser" <<'FEOF'
#!/usr/bin/env bash
case "$*" in
  *lock*) [ "${GC_FUSER_HOLD:-0}" = "1" ] && exit 0 || exit 1;;
  *) exit 1;;
esac
FEOF
cat > "$T/bin/systemctl" <<'SEOF'
#!/usr/bin/env bash
if [ "${1:-}" = "show" ] && [ "${2:-}${3:-}" = "-pActiveState" ]; then
  unit="${!#}"
  for u in ${GC_UNIT_ACTIVATING:-}; do
    [ "$unit" = "$u.service" ] && { echo activating; exit 0; }
  done
  echo inactive; exit 0
fi
echo "systemctl 替身：脚本只该用 show -p ActiveState --value <单元>，实际参数：$*" >&2
exit 1
SEOF
cat > "$T/bin/nix-collect-garbage" <<'NEOF'
#!/usr/bin/env bash
echo "GC_RAN" >> "${GC_LOG:?}"
exit 0
NEOF
cat > "$T/bin/nix-store" <<'NSEOF'
#!/usr/bin/env bash
case "$*" in
  *--add-root*) echo "ADDROOT $*" >> "${GC_LOG:?}"; exit 0;;
esac
exit 0
NSEOF
cat > "$T/bin/python3" <<'PEOF'
#!/usr/bin/env bash
exec /usr/bin/python3 "$@"
PEOF
cat > "$T/bin/du" <<'DEOF'
#!/usr/bin/env bash
echo "1G"
DEOF
cat > "$T/bin/rsync" <<'REOF'
#!/usr/bin/env bash
exit 0
REOF
chmod +x "$T/bin/"*
# bin-nofuser：没有 fuser 的 PATH——为了不让宿主机自己的 /usr/bin/fuser、/usr/bin/systemctl 混进来，
# 把脚本需要的外部命令逐个链接进一个「精简的真实工具目录」，只放行白名单里的命令。
mkdir -p "$T/real"
for c in bash sh date mkdir rm cp mv ln touch dirname basename readlink cat grep sed awk tail head cut sort wc tr sleep find env; do
  p="$(command -v "$c" 2>/dev/null)" && [ -n "$p" ] && ln -sf "$p" "$T/real/$c"
done
for x in systemctl nix-collect-garbage nix-store python3 du rsync; do ln -sf "$T/bin/$x" "$T/bin-nofuser/$x"; done

run_gc() {
  env PATH="${GC_PATH:-$T/bin:/usr/bin:/bin}" GC_LOG="$T/gc.log" \
      UNSTABLE_NOTIFY="" CACHE="$T/cache" VPS="stub" \
      GC_FUSER_HOLD="${GC_FUSER_HOLD:-0}" GC_UNIT_ACTIVATING="${GC_UNIT_ACTIVATING:-}" \
      STATE="${STATE:-}" ROOTS="${ROOTS:-}" \
      bash "$GC" 2>&1
}

echo "== G1 锁被持有 → 跳过且不删任何东西 =="
: > "$T/gc.log"; GC_FUSER_HOLD=1 out=$(run_gc); rc=$?
if [ "$rc" = "0" ] && printf '%s' "$out" | grep -q "lock 被持有" && ! grep -q "GC_RAN" "$T/gc.log" 2>/dev/null; then
  ok "G1 锁被持有：跳过回收、退出 0、nix-collect-garbage 未运行"
else bad "G1（rc=$rc out=$(printf '%s' "$out" | tail -1)）"; fi

echo "== G2 无锁 + 所有夜间单元 inactive → 走回收体 =="
: > "$T/gc.log"; GC_FUSER_HOLD=0 GC_UNIT_ACTIVATING="" out=$(run_gc); rc=$?
if [ "$rc" = "0" ] && grep -q "GC_RAN" "$T/gc.log" 2>/dev/null; then
  ok "G2 无锁且单元不活动：nix-collect-garbage 正常运行"
else bad "G2（rc=$rc out=$(printf '%s' "$out" | tail -1)）"; fi

echo "== G3 反例：锁已释放但续段单元 activating（段末增量发布期间）→ 必须跳过 =="
: > "$T/gc.log"; GC_FUSER_HOLD=0 GC_UNIT_ACTIVATING="loongarch64nix-unstable-build-cont2" out=$(run_gc); rc=$?
if [ "$rc" = "0" ] && printf '%s' "$out" | grep -q "loongarch64nix-unstable-build-cont2.service 处于 activating" \
   && ! grep -q "GC_RAN" "$T/gc.log" 2>/dev/null; then
  ok "G3 锁已释放、cont2 处于 activating：跳过"
else bad "G3（rc=$rc out=$(printf '%s' "$out" | tail -1)）"; fi

echo "== G4 主运行器 / heavy 段 activating、fuser 缺失 → 跳过 =="
: > "$T/gc.log"; GC_FUSER_HOLD=0 GC_UNIT_ACTIVATING="loongarch64nix-unstable-build" out=$(run_gc); rc=$?
if [ "$rc" = "0" ] && printf '%s' "$out" | grep -q "夜间构建进行中" && ! grep -q "GC_RAN" "$T/gc.log" 2>/dev/null; then
  ok "G4a 主运行器 activating：跳过"
else bad "G4a（rc=$rc）"; fi
: > "$T/gc.log"; GC_FUSER_HOLD=0 GC_UNIT_ACTIVATING="loongarch64nix-unstable-build-heavy" out=$(run_gc); rc=$?
if [ "$rc" = "0" ] && printf '%s' "$out" | grep -q "夜间构建进行中" && ! grep -q "GC_RAN" "$T/gc.log" 2>/dev/null; then
  ok "G4b heavy 段 activating：跳过"
else bad "G4b（rc=$rc）"; fi
: > "$T/gc.log"; GC_FUSER_HOLD=0 GC_UNIT_ACTIVATING="loongarch64nix-unstable-publish-segment" out=$(run_gc); rc=$?
if [ "$rc" = "0" ] && printf '%s' "$out" | grep -q "夜间构建进行中" && ! grep -q "GC_RAN" "$T/gc.log" 2>/dev/null; then
  ok "G4d 段末发布单元 activating：跳过"
else bad "G4d（rc=$rc）"; fi
: > "$T/gc.log"; GC_FUSER_HOLD=0 GC_UNIT_ACTIVATING="" GC_PATH="$T/bin-nofuser:$T/real" out=$(run_gc); rc=$?
if [ "$rc" = "0" ] && printf '%s' "$out" | grep -q "无法判断夜间构建是否进行中" && ! grep -q "GC_RAN" "$T/gc.log" 2>/dev/null; then
  ok "G4c fuser 不在 PATH：跳过回收（宁可少回收一次）"
else bad "G4c（rc=$rc out=$(printf '%s' "$out" | tail -1)）"; fi
unset GC_PATH   # 上一行的「VAR=… out=$(…)」没有命令名，赋值会留在当前 shell 里——用完即清

echo "== G5 守卫在回收体之前（脚本顺序断言）=="
guard_line=$(grep -n "夜间构建进行中" "$GC" | head -1 | cut -d: -f1)
gc_line=$(grep -n "nix-collect-garbage --delete-older-than" "$GC" | head -1 | cut -d: -f1)
if [ -n "$guard_line" ] && [ -n "$gc_line" ] && [ "$guard_line" -lt "$gc_line" ]; then
  ok "G5 守卫行($guard_line) 在回收行($gc_line) 之前"
else bad "G5（guard=$guard_line gc=$gc_line）"; fi

echo "== G7 静态断言：完整单元名、看 ActiveState（含 activating）、不用 is-active =="
GCC="$(grep -vE '^[[:space:]]*#' "$GC")"
if printf '%s\n' "$GCC" | grep -q "loongarch64nix-unstable-build-cont2" \
   && printf '%s\n' "$GCC" | grep -q "loongarch64nix-unstable-publish-segment" \
   && ! printf '%s\n' "$GCC" | grep -qE '(^|[^-a-z])build-cont[12]' && ! printf '%s\n' "$GCC" | grep -q 'is-active' \
   && printf '%s\n' "$GCC" | grep -q 'ActiveState' && printf '%s\n' "$GCC" | grep -qE 'active\|activating\|reloading'; then
  ok "G7 完整单元名 + ActiveState（含 activating），无短名、无 is-active"
else bad "G7 脚本里仍有短单元名 / is-active / 缺 ActiveState 判断"; fi

echo "== G6 最近 48h 的 ok 输出注册 GC root =="
: > "$T/gc.log"
mkdir -p "$T/store" "$T/roots"
printf 'x' > "$T/store/fresh-pkg"          # 最近的 ok 输出（存在）
NOW=$(date -u +%FT%TZ)
printf '{"pkg":"fresh","status":"ok","ts":"%s","out":["%s/store/fresh-pkg"]}\n' "$NOW" "$T" > "$T/state.jsonl"
STATE="$T/state.jsonl" ROOTS="$T/roots" GC_FUSER_HOLD=0 GC_UNIT_ACTIVATING="" out=$(run_gc); rc=$?
if grep -q "ADDROOT" "$T/gc.log" 2>/dev/null && printf '%s' "$out" | grep -q "注册 GC root"; then
  ok "G6 最近 ok 输出注册 GC root（nix-store --add-root 被调用）"
else bad "G6（rc=$rc gclog=$(grep -c ADDROOT "$T/gc.log" 2>/dev/null) out=$(printf '%s' "$out" | tail -n 3 | cut -c1-200 | tr '\n' '|')）"; fi

echo
echo "===== gc 守卫自测结果：$PASS 过 / $FAIL 失败 ====="
[ "$FAIL" = "0" ] && echo "GC_GUARD_ALL_OK" || echo "GC_GUARD_HAS_FAILURE"
exit "$FAIL"
