#!/usr/bin/env bash
# test-update-guard.sh —— update.sh 前置段（部署树领先保护 + 构建在跑拒绝）的四条自测。
# 场景：(a) 部署树领先 → 跳过且告警被调用；(b) 部署树相等 → dry-run 通过；
#       (c) 构建在跑 → 拒绝；(d) 重包在跑 → 拒绝。
# 夹具：/srv 树与部署树都用临时 git 仓库（LOONGARCH64_UPDATE_SRC/DEPLOY 注入）；
#       构建在跑用 systemctl mock（按 mock-unit 文件里的单元名输出 active）；
#       告警链路用捕获型假通知（参数写进固定文件）。全程 DRYRUN=1，不真切换。
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
UNDER_TEST="$HERE/update.sh"
T=/tmp/test-update-guard
rm -rf "$T"; mkdir -p "$T"
PASS=0; FAIL=0
ok()  { PASS=$((PASS+1)); echo "ok $PASS - $1"; }
bad() { FAIL=$((FAIL+1)); echo "FAIL $FAIL - $1"; }
NOTIFIED="$T/notified.txt"

# 捕获型假通知：参数写进固定文件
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

# 构造 /srv 树与部署树（各含笔记本模块；部署树可加领先提交）
mk_tree() { # $1=工作目录 $2=初始消息
  rm -rf "$1"; mkdir -p "$1/nixos/modules"
  echo x > "$1/nixos/modules/laptop.nix"; echo x > "$1/nixos/modules/cache-node.nix"
  git -C "$1" init -q
  git -C "$1" add . && git -C "$1" -c user.email=t@t -c user.name=t commit -qm "$2"
}
mk_tree "$T/src" base
# 身份回填脚本桩（update.sh 会调它；自测用桩避免真实校验）
mkdir -p "$T/src/nixos/scripts"
printf '#!/usr/bin/env bash\necho "identity-check-stub"\n' > "$T/src/nixos/scripts/check-identity-before-switch.sh"
chmod +x "$T/src/nixos/scripts/check-identity-before-switch.sh"
git -C "$T/src" add . && git -C "$T/src" -c user.email=t@t -c user.name=t commit -qm stub
# 部署树用克隆（与 /root/nixos 同为源码树的后代，对象共享、可跨仓判定祖先）
git clone -q "$T/src" "$T/deploy"

run_update() { # 注入夹具环境跑 update.sh（DRYRUN=1，绝不真切换）
  ( export LOONGARCH64_UPDATE_SRC="$T/src" LOONGARCH64_UPDATE_DEPLOY="$T/deploy" \
           LOONGARCH64_UPDATE_DRYRUN=1 UNSTABLE_NOTIFY="$T/fake-notify" PATH="$T:$PATH" && \
    bash "$UNDER_TEST" 2>&1 )
}

# (a) 部署树领先 → rc=1 跳过且告警被调用
git -C "$T/deploy" -c user.email=t@t -c user.name=t commit -q --allow-empty -m manual-newer
out=$(run_update); rc=$?
hit=$(grep -c "领先" "$NOTIFIED" 2>/dev/null || true)
if [ "$rc" = "1" ] && [ "$hit" -ge 1 ]; then ok "(a) 部署树领先：跳过且告警被调用"; else bad "(a)（rc=$rc hit=$hit）"; fi

# (b) 部署树相等 → dry-run 通过（rc=0，输出含 dry-run 字样）
git -C "$T/deploy" reset -q --hard "$(git -C "$T/src" rev-parse HEAD)"
rm -f "$NOTIFIED"
out=$(run_update); rc=$?
if [ "$rc" = "0" ] && printf '%s' "$out" | grep -q "dry-run"; then ok "(b) 部署树相等：dry-run 通过"; else bad "(b)（rc=$rc）"; fi

# (c) 构建在跑（主单元 mock active）→ rc=1 拒绝
echo loongarch64nix-unstable-build.service > "$T/mock-unit"
out=$(run_update); rc=$?
if [ "$rc" = "1" ] && printf '%s' "$out" | grep -q "构建单元仍在运行"; then ok "(c) 构建在跑：拒绝"; else bad "(c)（rc=$rc）"; fi

# (d) 重包在跑（heavy 单元 mock active）→ rc=1 拒绝且文案含 build-heavy
echo loongarch64nix-unstable-build-heavy.service > "$T/mock-unit"
out=$(run_update); rc=$?
if [ "$rc" = "1" ] && printf '%s' "$out" | grep -q "build-heavy"; then ok "(d) 重包在跑：拒绝且文案含 build-heavy"; else bad "(d)（rc=$rc）"; fi

rm -f "$T/mock-unit"
echo
echo "===== update 自测结果：$PASS 过 / $FAIL 失败 ====="
[ "$FAIL" = "0" ] && echo "SELFTEST_ALL_OK" || echo "SELFTEST_HAS_FAILURE"
exit "$FAIL"
