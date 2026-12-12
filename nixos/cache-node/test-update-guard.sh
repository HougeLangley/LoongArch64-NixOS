#!/usr/bin/env bash
# test-update-guard.sh —— update_precheck（每周自动切换前置检查）的多场景自测，含端到端接线用例。
# 场景：克隆引导 / (a) 对齐成功不领先→继续 / (b) 对齐失败→跳过+告警 / (c) 部署树领先→跳过+告警 /
#       (d) 构建在跑→拒绝 / (e) 重包在跑→拒绝 / (f) 端到端：update.sh 自测模式把落后的源码树对齐到
#       origin/main 并重新套用身份 / (g) 反例：无身份文件→不切换、非零退出。
# 每场景独立小仓库夹具；告警链路用捕获型假通知；跨仓祖先判定用克隆共享对象。
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
GUARD="$HERE/align-common.sh"
UNDER_TEST="$HERE/update.sh"
T=/tmp/test-update-guard
rm -rf "$T"; mkdir -p "$T"
PASS=0; FAIL=0
ok()  { PASS=$((PASS+1)); echo "ok $PASS - $1"; }
bad() { FAIL=$((FAIL+1)); echo "FAIL $FAIL - $1"; }
NOTIFIED="$T/notified.txt"

printf '#!/usr/bin/env bash\necho "NOTIFY_ARGS: $*" >> %s\n' "$NOTIFIED" > "$T/fake-notify"
chmod +x "$T/fake-notify"

# systemctl mock：mock-unit 文件里的单元名输出 active，其它 inactive
cat > "$T/systemctl" <<EOF
#!/usr/bin/env bash
if [ "\$1" = "is-active" ]; then
  want=\$(cat $T/mock-unit 2>/dev/null)
  if [ -n "\$want" ] && [ "\$2" = "\$want" ]; then echo active; else echo inactive; fi
fi
EOF
chmod +x "$T/systemctl"

mk_repo_with_laptop() { # $1=工作目录
  rm -rf "$1"; mkdir -p "$1/nixos/modules" "$1/nixos/scripts"
  echo x > "$1/nixos/modules/laptop.nix"; echo x > "$1/nixos/modules/cache-node.nix"
  printf 'userName = "placeholder";
' > "$1/nixos/modules/users.nix"   # 占位身份，供 apply 套用
  printf '#!/usr/bin/env bash\nexit 0\n' > "$1/nixos/scripts/check-identity-before-switch.sh"
  chmod +x "$1/nixos/scripts/check-identity-before-switch.sh"
  git -C "$1" init -q -b main
  git -C "$1" add . && git -C "$1" -c user.email=t@t -c user.name=t commit -qm base
  git -C "$1" remote add origin "$T/bare-origin.git" 2>/dev/null || true
}

# 克隆引导：空目录 + REPO_URL=本地裸仓库 → 克隆后对齐成功且 origin=调用方地址
git init -q --bare "$T/bare-origin.git"
mk_repo_with_laptop "$T/seed"
git -C "$T/seed" push -q "$T/bare-origin.git" HEAD:refs/heads/main
rm -rf "$T/src-fresh"
out_cl=$(REPO_URL="$T/bare-origin.git" bash -c "set -euo pipefail; source $GUARD; align_src $T/src-fresh" 2>&1); rc_cl=$?
cl_origin=$(git -C "$T/src-fresh" remote get-url origin 2>/dev/null || echo "")
if [ "$rc_cl" = "0" ] && [ -d "$T/src-fresh/.git" ] && [ "$cl_origin" = "$T/bare-origin.git" ]; then
  ok "克隆引导：克隆后对齐成功且 origin=调用方地址"
else bad "克隆引导（rc_cl=$rc_cl origin=$cl_origin）"; fi

run_precheck() { # $1=src $2=deploy_tree；部署态语义（严格模式）+假通知+mock
  ( export UNSTABLE_NOTIFY="$T/fake-notify" && export PATH="$T:$PATH" && \
    bash -c "set -euo pipefail; source $GUARD; update_precheck '$1' '$2'" 2>&1 )
}

# (a) 对齐成功且部署树不领先 → rc=0 继续构建
mk_repo_with_laptop "$T/src-a"; git -C "$T/src-a" push -q --force "$T/bare-origin.git" HEAD:refs/heads/main
rm -rf "$T/deploy-a"; git clone -q "$T/src-a" "$T/deploy-a"
git -C "$T/deploy-a" reset -q --hard "$(git -C "$T/src-a" rev-parse HEAD)"   # 强制与源码树同点
out=$(run_precheck "$T/src-a" "$T/deploy-a"); rc=$?
if [ "$rc" = "0" ] && printf '%s' "$out" | grep -q "前置检查通过"; then ok "(a) 对齐成功且部署树不领先：继续构建"; else bad "(a)（rc=$rc）"; fi

# (b) 对齐失败（origin 指向空目录）→ rc=1 且告警（含「对齐」）且写跳过标记
rm -rf "$T/broken-origin"; mkdir -p "$T/broken-origin"
git -C "$T/src-a" remote set-url origin "$T/broken-origin"
rm -f "$NOTIFIED" /tmp/loongarch64nix-update-skip-notice
out=$(run_precheck "$T/src-a" "$T/deploy-a"); rc=$?
hit=$(grep -c "对齐" "$NOTIFIED" 2>/dev/null || true)
mark=$([ -f /tmp/loongarch64nix-update-skip-notice ] && echo yes || echo no)
if [ "$rc" = "1" ] && [ "$hit" -ge 1 ] && [ "$mark" = "yes" ]; then
  ok "(b) 对齐失败：跳过且告警与跳过标记均有"
else bad "(b)（rc=$rc hit=$hit mark=$mark）"; fi
git -C "$T/src-a" remote set-url origin "$T/bare-origin.git"   # 恢复 origin 供后续场景

# (c) 部署树领先 → rc=1 且告警（含「领先」）
git -C "$T/deploy-a" reset -q --hard "$(git -C "$T/src-a" rev-parse HEAD)"
git -C "$T/deploy-a" -c user.email=t@t -c user.name=t commit -q --allow-empty -m manual-newer
rm -f "$NOTIFIED"
out=$(run_precheck "$T/src-a" "$T/deploy-a"); rc=$?
hit=$(grep -c "领先" "$NOTIFIED" 2>/dev/null || true)
if [ "$rc" = "1" ] && [ "$hit" -ge 1 ]; then ok "(c) 部署树领先：跳过且告警被调用"; else bad "(c)（rc=$rc hit=$hit）"; fi
git -C "$T/deploy-a" reset -q --hard "$(git -C "$T/src-a" rev-parse HEAD)"   # 恢复不领先，供 (d)(e) 走到构建检查

# (d) 构建在跑（主单元 mock active）→ rc=1 拒绝
echo loongarch64nix-unstable-build.service > "$T/mock-unit"; rm -f "$NOTIFIED"
out=$(run_precheck "$T/src-a" "$T/deploy-a"); rc=$?
hit=$(grep -c "构建单元仍在运行" "$NOTIFIED" 2>/dev/null || true)
if [ "$rc" = "1" ] && [ "$hit" -ge 1 ]; then ok "(d) 构建在跑：拒绝"; else bad "(d)（rc=$rc hit=$hit）"; fi

# (e) 重包在跑（heavy 单元 mock active）→ rc=1 拒绝且文案含 build-heavy
echo loongarch64nix-unstable-build-heavy.service > "$T/mock-unit"; rm -f "$NOTIFIED"
out=$(run_precheck "$T/src-a" "$T/deploy-a"); rc=$?
hit=$(grep -c "build-heavy" "$NOTIFIED" 2>/dev/null || true)
if [ "$rc" = "1" ] && [ "$hit" -ge 1 ]; then ok "(e) 重包在跑：拒绝且告警含 build-heavy"; else bad "(e)（rc=$rc hit=$hit）"; fi

# (f) 端到端接线（本轮改）：夹具源码树无身份回填（userName 是占位值、无 apply 脚本）
#     + 提供一份夹具身份文件与 apply 桩 → 跑 update.sh 自测模式（DRYRUN=1）
#     → update.sh 真正对齐、真正调用 apply（接线实证：树里 userName 被套用）
#     → 断言源码树 HEAD == origin/main、身份已套用、dry-run 提示、rc=0
git init -q --bare "$T/bare-e2e.git"   # 独立裸仓库（与 (a) 段的 bare-origin 历史无关，push 才不会被拒）
mk_repo_with_laptop "$T/src-e2e"
git -C "$T/src-e2e" remote set-url origin "$T/bare-e2e.git"
# src-e2e 的 scripts 桩随 base 提交进树：apply 桩模拟「套用身份」（写 userName 并记录调用）；身份检查桩放行并记录
# （桩必须在树里：update.sh 内的对齐是 reset --hard，会把树外写入的桩抹掉——这正是本卡缺陷的语义）
mkdir -p "$T/src-e2e/nixos/scripts"
{
  echo '#!/usr/bin/env bash'
  echo 'echo "APPLY $*" >> '"$NOTIFIED"
  echo 'sed -i "s/userName = \"[^\"]*\"/userName = \"fixture-user\"/" "$1/modules/users.nix"'
  echo 'exit 0'
} > "$T/src-e2e/nixos/scripts/apply-local-identity.sh"
{
  echo '#!/usr/bin/env bash'
  echo 'echo "CHECK $*" >> '"$NOTIFIED"
  echo 'exit 0'
} > "$T/src-e2e/nixos/scripts/check-identity-before-switch.sh"
chmod +x "$T/src-e2e/nixos/scripts/"*
git -C "$T/src-e2e" add -A
git -C "$T/src-e2e" -c user.email=t@t -c user.name=t commit -q --allow-empty -m newer-origin
git -C "$T/src-e2e" push -q --force "$T/bare-e2e.git" HEAD:refs/heads/main
git -C "$T/src-e2e" reset -q --hard HEAD~1   # 本地落后一提交（origin/main 更新）
before=$(git -C "$T/src-e2e" rev-parse HEAD)
rm -rf "$T/deploy-e2e"; git clone -q "$T/src-e2e" "$T/deploy-e2e" 2>/dev/null
# deploy-e2e 与 src-e2e 同步落后（clone 自身即落后），不触发领先保护
printf '{ "userName": "fixture-user", "authorizedKeys": ["ssh-ed25519 AAAA fixture@t"] }
' > "$T/identity.json"
rm -f "$T/mock-unit"   # 清 (e) 残留；端到端应走完前置并真实调用接线
out_e2e=$(LOONGARCH64_UPDATE_SRC="$T/src-e2e" LOONGARCH64_UPDATE_DEPLOY="$T/deploy-e2e" \
  LOONGARCH64_UPDATE_DRYRUN=1 LOONGARCH64_UPDATE_IDENTITY="$T/identity.json" \
  UNSTABLE_NOTIFY="$T/fake-notify" PATH="$T:$PATH" \
  bash "$UNDER_TEST" 2>&1); rc_e2e=$?
after=$(git -C "$T/src-e2e" rev-parse HEAD)
origin_head=$(git -C "$T/src-e2e" rev-parse origin/main 2>/dev/null || echo "")
applied=$(grep -c 'userName = "fixture-user"' "$T/src-e2e/nixos/modules/users.nix" 2>/dev/null || true)
wired_apply=$(grep -cE "^APPLY .*identity.json" "$NOTIFIED" 2>/dev/null || true)
wired_check=$(grep -cE "^CHECK " "$NOTIFIED" 2>/dev/null || true)
if [ "$rc_e2e" = "0" ] && [ -n "$origin_head" ] && [ "$after" = "$origin_head" ] \
   && [ "$applied" -ge 1 ] && [ "$wired_apply" -ge 1 ] && [ "$wired_check" -ge 1 ] \
   && printf '%s' "$out_e2e" | grep -q "dry-run"; then
  ok "(f) 端到端：对齐+身份套用接线（HEAD==origin/main、userName 已套用、apply/check 均被调用、dry-run 提示）"
else bad "(f) 端到端（rc=$rc_e2e after=${after:0:8} origin=${origin_head:0:8} applied=$applied apply=$wired_apply check=$wired_check）"; fi

# (g) 反例：不提供身份文件 → rc=1、有提示、未切换（无 rebuild 标记）
out_g=$(LOONGARCH64_UPDATE_SRC="$T/src-e2e" LOONGARCH64_UPDATE_DEPLOY="$T/deploy-e2e" \
  LOONGARCH64_UPDATE_DRYRUN=1 LOONGARCH64_UPDATE_IDENTITY="$T/no-such-identity.json" \
  UNSTABLE_NOTIFY="$T/fake-notify" PATH="$T:$PATH" \
  bash "$UNDER_TEST" 2>&1); rc_g=$?
if [ "$rc_g" = "1" ] && printf '%s' "$out_g" | grep -q "本地身份套用失败" \
   && [ ! -f "$T/nixos-rebuild-called" ]; then
  ok "(g) 反例：无身份文件 → 非零退出、有提示、未切换"
else bad "(g) 反例（rc=$rc_g）"; fi

rm -f "$T/mock-unit" /tmp/loongarch64nix-update-skip-notice
echo
echo "===== update_precheck 自测结果：$PASS 过 / $FAIL 失败 ====="
[ "$FAIL" = "0" ] && echo "SELFTEST_ALL_OK" || echo "SELFTEST_HAS_FAILURE"
exit "$FAIL"
