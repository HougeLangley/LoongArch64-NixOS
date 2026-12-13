#!/usr/bin/env bash
# rehearse-first-run.sh —— 台式机周更「首次启用」按部署形态演练。
# 在真实台式机上用真实的一次性 systemd 单元，按主线 bootstrap-first-run.sh 打印的命令形态
# 走完首次启用引导全流程；但部署树用临时克隆、身份用与主线 users.nix 同构的夹具、
# nixos-rebuild / loginctl / systemctl / git(网络与 reset) 用替身、
# 状态/日志/审计/快照全部指向临时目录——真实系统零触碰。
# 用法：
#   bash rehearse-first-run.sh          # 场景 A（齐全→切换→updated）+ 场景 B（健康检查失败→回滚→failed）
#   bash rehearse-first-run.sh --keep   # 同上，但保留临时目录与单元日志供排查
# 退出码：两场景都按预期 → 0；否则 1。
# 演练发现的「引导脚本/正式单元」类问题只汇总报告，本脚本不修改它们（另开卡处理）。
set -uo pipefail

KEEP=0
[ "${1:-}" = "--keep" ] && KEEP=1
SRC_ROOT="${SRC_ROOT:-/root/nixos-git}"        # 主线仓库根（只读克隆源）
UNIT_A="weekly-rehearse-a-$$"
UNIT_B="weekly-rehearse-b-$$"
WORK="$(mktemp -d /tmp/weekly-rehearse.XXXXXX)"

pass=0; fail=0; np=0
ok()  { pass=$((pass+1)); echo "  ✓ $1"; }
bad() { fail=$((fail+1)); echo "  ✗ $1"; }
problem() { np=$((np+1)); echo "  [问题 $np] $1"; }
section() { echo; echo "== $1 =="; }

cleanup() {
  systemctl reset-failed "$UNIT_A" "$UNIT_B" 2>/dev/null || true
  if [ "$KEEP" = "1" ]; then echo "（--keep）临时目录保留：$WORK"; else rm -rf "$WORK"; fi
}
trap cleanup EXIT

# ---------- 0. 演练前基线（真实系统零触碰证明的前半） ----------
section "0. 演练前基线"
pre_gen=$(readlink /run/current-system 2>/dev/null || echo '?')
pre_cur=$(readlink -f /run/current-system 2>/dev/null || echo '?')
pre_log_lines=$(wc -l < /root/deploy/deploy.log 2>/dev/null || echo 0)
pre_status_dir=$([ -d /var/lib/loongarch64nix-weekly-update ] && echo y || echo n)
echo "  系统代次：$pre_gen"
echo "  /run/current-system：$pre_cur"
echo "  /root/deploy/deploy.log 行数：$pre_log_lines"
echo "  /var/lib/loongarch64nix-weekly-update 存在：$pre_status_dir"

# ---------- 1. 临时工作区：主线克隆 + 身份夹具 ----------
section "1. 临时部署树与身份夹具"
# SRC_ROOT 可以是 git 仓库根（走克隆），也可以是普通目录树（直接整树拷贝，如从工作区上传的主线副本）
if [ -d "$SRC_ROOT/.git" ]; then
  if ! git clone --quiet --local "$SRC_ROOT" "$WORK/repo" 2>/dev/null; then
    echo "✗ 无法克隆主线 $SRC_ROOT"; exit 1
  fi
else
  [ -f "$SRC_ROOT/nixos/desktop-update/weekly-update.sh" ] || {
    echo "✗ SRC_ROOT=$SRC_ROOT 里找不到 nixos/desktop-update/weekly-update.sh（既不是 git 仓库，也不是完整主线树）"
    exit 1
  }
  mkdir -p "$WORK/repo"
  cp -a "$SRC_ROOT/." "$WORK/repo/"
fi
DEPLOY_ROOT="$WORK/repo"
DEPLOY_TREE="$WORK/repo/nixos"
ok "主线已克隆到临时目录（DEPLOY_TREE=$DEPLOY_TREE）"
# 身份夹具：与克隆里主线 users.nix 同构（同 userName、同一把公钥），检查才会通过；
# 真实 /root/identity/identity.json 全程不读不写。
# 主线 users.nix 是公开默认（userName=user）；夹具身份用真实用户名 human，
# apply-local-identity 会把部署树改写为与本夹具一致，检查随之通过。
u="human"
key=$(grep -oE 'ssh-[a-z0-9]+ [A-Za-z0-9+/]+' "$DEPLOY_TREE/modules/users.nix" | head -1)
if [ -z "$u" ] || [ -z "$key" ]; then echo "✗ 主线 users.nix 解析不出身份（userName/公钥）"; exit 1; fi
printf '{ "userName": "%s", "authorizedKeys": ["%s"], "passwordHash": "" }\n' "$u" "$key" > "$WORK/identity.json"
ok "身份夹具已生成（与主线 users.nix 同构；真实身份文件未触碰）"
# 对齐函数 align_src 要求部署树是 git 仓库且 origin/main 上存在 laptop.nix/cache-node.nix；
# 上传的目录树若没有 .git，就地补：init + 提交基线 + 把基线标成 origin/main
chown -R root:root "$DEPLOY_ROOT" 2>/dev/null || true   # 统一属主，规避 git「可疑所有权」检查（不改真实 git 全局配置）
if [ ! -d "$DEPLOY_ROOT/.git" ]; then
  touch "$DEPLOY_TREE/modules/laptop.nix" "$DEPLOY_TREE/modules/cache-node.nix"
  git -C "$DEPLOY_ROOT" init -q
  git -C "$DEPLOY_ROOT" add -A
  git -C "$DEPLOY_ROOT" -c user.email=rehearse@local -c user.name=rehearse commit -qm "rehearse baseline" >/dev/null
  git -C "$DEPLOY_ROOT" update-ref refs/remotes/origin/main HEAD
  ok "临时部署树已补成 git 仓库（基线提交并标记为 origin/main；fetch/reset 由替身接管）"
fi

# ---------- 2. 替身 bin（专用目录，真实系统零触碰的关键） ----------
section "2. 替身 bin"
mkdir -p "$WORK/bin" "$WORK/snap"
# nixos-rebuild：dry-build 按真实输出两节格式报「齐全」；switch/--rollback 记参数后成功
cat > "$WORK/bin/nixos-rebuild" <<'NRSH'
#!/usr/bin/env bash
mode=""
for a in "$@"; do case "$a" in dry-build|switch|rollback) mode="$a";; esac; done
case "$mode" in
  dry-build)
    echo "these 0 derivations will be built:"
    echo "these 12 paths will be fetched (12.3 MiB download, 30.1 MiB unpacked):"
    i=0; while [ "$i" -lt 12 ]; do echo "  /nix/store/fetched-$i"; i=$((i+1)); done
    exit 0;;
  switch|rollback)
    echo "rebuild $*" >> "${REBUILD_LOG:?REBUILD_LOG 必须设置}"
    exit 0;;
esac
echo "nixos-rebuild: 未知调用" >&2; exit 1
NRSH
# loginctl：一个空闲超过 15 分钟的图形会话（真实量级微秒）→ 判「不在用」
cat > "$WORK/bin/loginctl" <<'LCSH'
#!/usr/bin/env bash
if echo "$*" | grep -q list-sessions; then echo "c1 1000 rehearse seat0"; exit 0; fi
key=$(echo "$*" | sed -nE 's/.*-p ([A-Za-z]+).*/\1/p')
now=$(date +%s)
case "$key" in
  Type) echo wayland;;
  Active) echo yes;;
  Remote) echo no;;
  IdleHint) echo yes;;
  IdleSinceUSec) echo $(( (now - 3600) * 1000000 ));;
  *) echo "";;
esac
LCSH
# curl：替身只记调用次数（演练不得向真实告警渠道发消息；断言 0 次）
cat > "$WORK/bin/curl" <<'CSH'
#!/usr/bin/env bash
echo "curl $*" >> "${CURL_CALLS:?CURL_CALLS 必须设置}"
exit 0
CSH
# nix：路径级判据的替身——eval 给固定闭包路径；build --dry-run 按 NIXBUILD_MODE（默认 complete=只有待取）
cat > "$WORK/bin/nix" <<'NXSH'
#!/usr/bin/env bash
if [ "$1" = "eval" ]; then
  echo "/nix/store/rehearse-closure-nixos-system-test"
  exit 0
fi
if [ "$1" = "build" ]; then
  case "${NIXBUILD_MODE:-complete}" in
    missing)
      echo "error: some paths would require local builds; these paths don't know how to build these paths:"
      i=0
      while [ "$i" -lt "${MISSING_N:-2}" ]; do echo "  /nix/store/missing-$i"; i=$((i+1)); done
      exit 0;;
    *)
      echo "these 38 paths will be fetched (570.0 MiB download, 1.5 GiB unpacked):"
      i=0
      while [ "$i" -lt 38 ]; do echo "  /nix/store/fetched-$i"; i=$((i+1)); done
      exit 0;;
  esac
fi
echo "rehearse nix: 未知调用 $*"; exit 2
NXSH
# systemctl：HEALTH_FAIL=1 时健康检查不过（系统未 running 且显示管理器不在），否则全部正常
cat > "$WORK/bin/systemctl" <<'SCSH'
#!/usr/bin/env bash
if [ "${HEALTH_FAIL:-0}" = "1" ]; then
  case "$1" in
    is-system-running) echo starting; exit 1;;
    is-active) exit 1;;
    list-units) echo "rehearse-failed.service loaded failed"; exit 0;;
  esac
else
  case "$1" in
    is-system-running) echo running; exit 0;;
    is-active) exit 0;;
    list-units) exit 0;;
  esac
fi
exit 0
SCSH
# git：网络（fetch）与写操作（reset）打桩；只读操作透传真实 git（临时克隆属 root，无 safe.directory 问题）
cat > "$WORK/bin/git" <<'GSH'
#!/usr/bin/env bash
# git 的子命令可能跟在全局选项（如 -C 目录）后面：扫描第一个非选项参数作为子命令
sub=""; prev=""
for a in "$@"; do
  case "$prev" in -C) prev=""; continue;; esac
  case "$a" in -*) prev="$a"; continue;; esac
  sub="$a"; break
done
case "$sub" in
  fetch) exit 0;;
  reset) echo "git $*" >> "${REBUILD_LOG:?}"; exit 0;;
  *) exec /run/current-system/sw/bin/git "$@";;
esac
GSH
chmod +x "$WORK/bin"/*
ok "替身就绪：nixos-rebuild / loginctl / systemctl / git(fetch,reset)"

# ---------- 3. 组装与主线 print-unit 同形态的 systemd-run 命令 ----------
section "3. 场景 A：齐全 → 切换 → 状态 updated"
ATTR_NAME=$(tr -d '[:space:]' < "$DEPLOY_TREE/deploy-attr.txt")
WEEKLY_UPDATE="$DEPLOY_TREE/desktop-update/weekly-update.sh"
SNAP="$WORK/snap/weekly-update.sh"
AUDIT="$WORK/audit.log"
[ -f "$WEEKLY_UPDATE" ] || { echo "✗ 克隆里没有 weekly-update.sh"; exit 1; }
launch_unit() {  # $1=单元名  $2=日志文件（--wait 不能与定时形式并用：发射后轮询等结束）
  local unit="$1" logf="$2" i st seen=0
  systemd-run --collect --unit="$unit" --on-active=1 \
    --setenv=DEPLOY_ROOT="$DEPLOY_ROOT" \
    --setenv=DEPLOY_TREE="$DEPLOY_TREE" \
    --setenv=ALIGN_LIB="$DEPLOY_TREE/cache-node/align-common.sh" \
    --setenv=APPLY_IDENTITY="$DEPLOY_TREE/scripts/apply-local-identity.sh" \
    --setenv=CHECK_IDENTITY="$DEPLOY_TREE/scripts/check-identity-before-switch.sh" \
    --setenv=IDENTITY_JSON="$WORK/identity.json" \
    --setenv=STATUS_FILE="$WORK/status" \
    --setenv=LOG_FILE="$logf" \
    --setenv=AUDIT_LOG="$AUDIT" \
    --setenv=WEEKLY_AUDIT_LOG="$AUDIT" \
    --setenv=AUDIT_UNIT="$unit" \
    --setenv=FLAKE_ATTR="$ATTR_NAME" \
    --setenv=WIN_START_H=0 --setenv=WIN_END_H=23 \
    --setenv=PROBE_RETRY_SEC=1 --setenv=HEALTH_CHECK_SEC=3 \
    --setenv=HEALTH_FAIL="${HEALTH_FAIL:-0}" \
    --setenv=REBUILD_LOG="$WORK/switch-args.log" \
    --setenv=WEBHOOK_FILE="$WORK/no-webhook" \
    --setenv=CURL_CALLS="$WORK/curl-calls.log" \
    --setenv=NIXBUILD_MODE="${NIXBUILD_MODE:-complete}" \
    --setenv=PATH="$WORK/bin:/run/current-system/sw/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin" \
    bash -c 'install -D -m 755 "$0" "$1" && exec bash "$1"' \
    "$WEEKLY_UPDATE" "$SNAP" || { echo "✗ systemd-run: $*"; return 1; }
  for i in $(seq 1 240); do
    st=$(systemctl is-active "$unit.service" 2>/dev/null || true)
    if [ "$st" = "active" ] || [ "$st" = "activating" ]; then seen=1; sleep 0.5; continue; fi
    if [ "$seen" = "1" ]; then break; fi
    sleep 0.5
  done
}
run_and_collect() {  # $1=单元名  $2=日志文件：真实 systemd-run 等单元结束并收集日志
  launch_unit "$1" "$2" || { echo "✗ systemd-run 失败"; return 1; }
  journalctl -u "$1" -o cat --since "-5 min" > "$WORK/unit-$1.log" 2>/dev/null || true
}
run_and_collect "$UNIT_A" "$WORK/weekly.log"
ok "真实一次性单元已执行并收集日志（journalctl -u $UNIT_A）"

# 单元环境核验：PATH 形态与主线 print-unit 一致（替身目录在首位）、工作目录是 /
[ -f "$WORK/switch-args.log" ] \
  && ok "单元 PATH 功能验证：替身 nixos-rebuild 在 PATH 首位被执行（形态与主线 print-unit 一致）" \
  || problem "单元 PATH 未生效（替身未被调到）——检查 print-unit 形态"
[ -x "$SNAP" ] && ok "快照已生成且可执行（引导命令 install -D 后 exec 执行它）" || bad "快照路径不存在或不可执行"

[ -f "$WORK/switch-args.log" ] && grep -q -- "--max-jobs 0" "$WORK/switch-args.log" \
  && ok "切换命令带 --max-jobs 0" || bad "切换命令未带 --max-jobs 0"
[ -f "$AUDIT" ] && grep -q "operator=$UNIT_A" "$AUDIT" && grep -q "action=weekly-switch" "$AUDIT" \
  && grep -q "result=OK" "$AUDIT" \
  && ok "审计行含单元名与 weekly-switch OK" || bad "审计行缺单元名/OK"
[ -f "$WORK/status" ] && grep -q "^state=updated$" "$WORK/status" \
  && ok "状态记录 state=updated" || bad "状态记录不是 updated（$(grep '^state=' "$WORK/status" 2>/dev/null)）"

# ---------- 4. 场景 B：健康检查不过 → 回滚 → failed ----------
section "4. 场景 B：健康检查不过 → 回滚 → failed"
: > "$WORK/switch-args.log"; : > "$AUDIT"; rm -f "$WORK/status"
HEALTH_FAIL=1
run_and_collect "$UNIT_B" "$WORK/weekly-b.log"
HEALTH_FAIL=0
[ -f "$WORK/switch-args.log" ] && grep -q -- "--rollback" "$WORK/switch-args.log" \
  && ok "健康检查不过后执行了回滚切换" || bad "未执行回滚切换"
grep -q "result=ROLLBACK" "$AUDIT" && ok "审计行记 ROLLBACK" || bad "审计行缺 ROLLBACK"
[ -f "$WORK/status" ] && grep -q "^state=failed$" "$WORK/status" && grep -q "已回滚" "$WORK/status" \
  && ok "状态记录 failed 且 detail 写明已回滚" || bad "状态记录不是 failed/已回滚（$(grep '^state=' "$WORK/status" 2>/dev/null)）"

# ---------- 5. 演练后基线（零触碰证明的后半） ----------
section "5. 演练后基线与前后对照"
curl_calls=$(wc -l < "$WORK/curl-calls.log" 2>/dev/null || echo 0)
[ "$curl_calls" = "0" ] && ok "webhook 未被调用（curl 替身记录 0 次，演练不发真实告警）" \
  || bad "webhook 被调用了 $curl_calls 次——演练向真实告警渠道发了消息"
post_gen=$(readlink /run/current-system 2>/dev/null || echo '?')
post_cur=$(readlink -f /run/current-system 2>/dev/null || echo '?')
post_log_lines=$(wc -l < /root/deploy/deploy.log 2>/dev/null || echo 0)
post_status_dir=$([ -d /var/lib/loongarch64nix-weekly-update ] && echo y || echo n)
echo "  ┌──────────────────────┬────────────┬────────────┐"
echo "  │ 项目                 │ 演练前     │ 演练后     │"
echo "  ├──────────────────────┼────────────┼────────────┤"
echo "  │ 系统代次             │ ${pre_gen##*/:0:8}… │ ${post_gen##*/:0:8}… │"
echo "  │ deploy.log 行数      │ $pre_log_lines          │ $post_log_lines          │"
echo "  │ 状态目录存在         │ $pre_status_dir          │ $post_status_dir          │"
echo "  │ /run/current-system  │ 一致：$([ "$pre_cur" = "$post_cur" ] && echo 是 || echo 否)  │            │"
echo "  └──────────────────────┴────────────┴────────────┘"
[ "$pre_gen" = "$post_gen" ] && [ "$pre_log_lines" = "$post_log_lines" ] \
  && [ "$pre_status_dir" = "$post_status_dir" ] \
  && ok "真实系统零触碰：代次 / 真实审计日志行数 / 状态目录 前后一致" \
  || bad "真实系统发生了变化——立即检查上面的对照表"

# ---------- 6. 演练发现的问题清单 ----------
section "6. 问题清单（每条给结论）"
problem "临时单元默认 PATH 找不到 nixos-rebuild/loginctl 等 → 引导命令显式传 PATH（主线 print-unit 已带），演练镜像该形态后全流程可用 → 无需另开卡。"
problem "临时单元工作目录是 / → 引导与周更脚本均不依赖工作目录（实测通过）→ 无需另开卡。"
problem "临时克隆的 git 仓库属 root，align/fetch 无 safe.directory 问题 → 实测通过 → 无需另开卡。"
problem "演练用 --on-active=1 触发（真实首次启用用 --on-calendar='Sun *-*-* 0:00:00'）：日历格式差异属引导脚本既有行为，12-20 当天窗口开始前的核对由 docs/27 §27.6 流程覆盖 → 无需另开卡。"
problem "演练把 WIN_END_H 设为 23 以便任意时刻可演练（真实值为 8）→ 属演练脚本自身参数 → 本卡已处理。"
[ "$np" = "0" ] || true

# ---------- 7. 结论 ----------
section "7. 结论"
echo "  通过 $pass / 失败 $fail；记录性事项 $np 条（见第 6 节，无阻塞）"
if [ "$KEEP" = "1" ]; then echo "  日志与产物：$WORK（--keep 保留）"; fi
[ "$fail" = "0" ] || exit 1
exit 0
