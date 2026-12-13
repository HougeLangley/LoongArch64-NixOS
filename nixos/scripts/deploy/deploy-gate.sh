#!/usr/bin/env bash
# 切换系统的放行门槛：加机器锁 + 核对「试启动通过」记录，再放行真正的命令。
#
# 为什么要有它（docs/22-deploy-gate.md）：2026-12-11 01:39 有一个会话从部署树切换了系统，装进去的是还没试启动过的
# 半成品（第 43 代，启动即失败），02:13 才被换掉。当时只有两条约束——线程里口头报「试启动通过」、机器上的
# /root/EXECUTOR-LOCK 文件约定——都不拦人。本脚本把它变成机器门槛：
#   - 切换系统、往部署树同步配方、垃圾回收，三个动作都要先拿到同一把机器锁（flock -n），拿不到立即退出；
#   - 切换系统之前，目标系统闭包必须出现在放行记录里（试启动通过后由负责人登记），否则拒绝执行；
#   - 每一步都写审计日志（谁、什么时候、对哪个闭包、放行还是拒绝、绕过的原因）。
# 真正的切换命令本身不变；本脚本只负责前后加锁和核对。
#
# 用法（详见 docs/22-deploy-gate.md）：
#   deploy-gate.sh release  --closure <系统闭包路径> --operator <名字> [--note 说明] [--evidence 证据] [--dry-run]
#         试启动通过后登记放行。记录里写闭包路径、时间、执行人。
#   deploy-gate.sh switch   [--closure <系统闭包路径>] [--operator <名字>] [--dry-run] [-- <原有切换命令…>]
#         切换系统。原有的切换命令会对部署树重新求值并切到求值结果，所以核对的就是这个求值结果；
#         --closure 只是交叉核对（登记的闭包必须就是求值结果，否则拒绝、什么都不执行）。
#         核对通过才执行原有切换命令；成功后这条放行记录自动作废（状态改为 CONSUMED；
#         命令成功但当前系统不是它时标成 MISMATCH，要人来看）。带自定义命令时必须同时给 --closure。
#   deploy-gate.sh sync     --operator <名字> [--dry-run] [--discard-local] -- <同步命令…>
#         往部署树同步配方。只加锁与留痕，不核对放行（同步之后本来就要重新试启动）。
#         同步之前会核对部署树本地状态：只在本机的提交与已跟踪文件的未提交改动（约定本地文件除外）
#         会列出来并拒绝；确认真要丢弃/一并保留时加 --discard-local（清单与确认人进审计日志）。
#   deploy-gate.sh gc       --operator <名字> [--dry-run] -- <回收命令…>
#         垃圾回收。只加锁与留痕。
#   deploy-gate.sh timers   --closure <系统闭包路径>   # 只读：单独跑定时器补跑检查（不需要 --operator）
#   deploy-gate.sh revoke   --closure <系统闭包路径> --operator <名字> [--note 原因]
#         撤销一条还没用掉的放行记录（登记错了、或之后又改了配方）。
#   deploy-gate.sh status
#         看锁被谁占着、有哪些放行记录、最近的审计记录。
#   deploy-gate.sh bypass   --reason <原因> --operator <名字> [--wait <秒>] -- <命令…>
#         故障恢复用：跳过放行核对执行命令（仍然要拿锁，可等待），必须写原因，审计里标 BYPASS。
#
# --dry-run：只演练不执行。会走完加锁、核对、打印将要执行的命令，然后放锁退出，不运行命令、不作废放行记录。
#
# 退出码：0 成功；2 用法或求值出错、或 --closure 与求值结果不一致；3 锁被别人占着；4 没有对应的放行记录；5 绕过但没写原因；
#         其余 = 被包装命令自己的退出码。
#
# 可用环境变量覆盖默认位置（测试夹具用）：DEPLOY_DIR（默认 /root/deploy）、DEPLOY_FLAKE（部署树路径，默认
# /root/nixos-git/nixos）、DEPLOY_ATTR（配置名，默认 loongarch64）、DEPLOY_CURRENT_SYSTEM（默认 /run/current-system）、
# DEPLOY_OPERATOR、DEPLOY_IDENTITY（身份文件路径，默认 /root/identity/identity.json）。
set -uo pipefail

# gate.env（按机器的持久配置，2026-12-12 加）：KEY=VALUE，每行一个，支持注释与空行；支持的键：
#   DEPLOY_FLAKE（部署树 flake 路径）、DEPLOY_ATTR（配置名）、DEPLOY_DIR（放行状态目录）、
#   DEPLOY_IDENTITY（身份文件路径，sync 后自动恢复身份与 release 前检查用）、
#   DEPLOY_KIND（目标机类型 desktop|laptop，决定是否套用台式机的窗口与「不得本地编译」两道闸）。
# 优先级：环境变量 > gate.env > 内置默认（环境变量已设时配置不覆盖）。
# 构建机（笔记本）的 gate.env 应写 DEPLOY_FLAKE=/root/nixos/nixos；台式机不建此文件（用内置默认
# /root/nixos-git/nixos）。两台机器各自的值见 scripts/deploy/README.md。
GATE_ENV="${DEPLOY_GATE_ENV:-${DEPLOY_DIR:-/root/deploy}/gate.env}"
if [ -f "$GATE_ENV" ]; then
  while IFS='=' read -r cfg_key cfg_val; do
    case "$cfg_key" in
      DEPLOY_FLAKE|DEPLOY_ATTR|DEPLOY_DIR|DEPLOY_IDENTITY|DEPLOY_KIND)
        [ -n "${!cfg_key:-}" ] || eval "$cfg_key=\$cfg_val"
        ;;
    esac
  done < "$GATE_ENV"
fi

DEPLOY_DIR="${DEPLOY_DIR:-/root/deploy}"
DEPLOY_FLAKE="${DEPLOY_FLAKE:-/root/nixos-git/nixos}"   # 部署树（flake）的路径
# 部署树里按设计保留的本地修改清单（不入库的本地文件，见 README）：这些文件的未提交改动不算违规。
# 路径相对 flake 目录（不含子目录前缀）；检查时按 git status 的仓库根相对路径动态剥掉前缀再匹配。
LOCAL_OK_RE='^(configuration\.nix|modules/desktop/gnome\.nix|modules/home\.nix|modules/users\.nix)$'
DEPLOY_ATTR="${DEPLOY_ATTR:-loongarch64}"                 # nixosConfigurations 里的配置名；与仓库 nixos/deploy-attr.txt 是同一出处（发布作业构建前会断言一致）
# 本地身份文件（不入库；apply-local-identity.sh 读它把用户名/公钥/密码哈希套到部署树）。
# 存在时：sync 之后若部署树身份被冲掉会自动重新套用；release 前检查部署树是否已回填。
DEPLOY_IDENTITY="${DEPLOY_IDENTITY:-/root/identity/identity.json}"
# 目标机类型：desktop（龙芯台式机，受周日窗口与「不得本地编译」两道闸约束）或 laptop（构建机，不受约束）。
# 未显式配置时按配置名推断：含 laptop 的是构建机，其余按台式机从严处理。
case "${DEPLOY_KIND:-}" in
  '') case "$DEPLOY_ATTR" in *laptop*) DEPLOY_KIND=laptop ;; *) DEPLOY_KIND=desktop ;; esac ;;
esac
CURRENT_SYSTEM="${DEPLOY_CURRENT_SYSTEM:-/run/current-system}"
LOCK="$DEPLOY_DIR/deploy.lock"
HOLDER="$DEPLOY_DIR/deploy.lock.holder"
RELEASES="$DEPLOY_DIR/smoke-ok.txt"
AUDIT="$DEPLOY_DIR/deploy.log"
FD=9

now() { date '+%Y-%m-%dT%H:%M:%S%z'; }
die() { echo "✗ $*" >&2; exit 2; }
logf() {  # logf <动作> <结果> [闭包] [说明] —— 追加一行审计
  mkdir -p "$DEPLOY_DIR"
  printf '%s\taction=%s\tresult=%s\tclosure=%s\toperator=%s\t%s\n' \
    "$(now)" "$1" "$2" "${3:--}" "${OPERATOR:--}" "${4:-}" >> "$AUDIT"
}

need_operator() {
  OPERATOR="${OPERATOR:-${DEPLOY_OPERATOR:-}}"
  [ -n "${OPERATOR:-}" ] || die "必须用 --operator <名字> 写明是谁在操作（大家共用登录密钥，系统无法自动归因；也可设环境变量 DEPLOY_OPERATOR）"
  case "$OPERATOR" in *[[:space:]]*) die "--operator 里不能有空格";; esac
}

validate_closure_path() {  # 检查 --closure 给的是不是系统闭包路径的样子
  case "$1" in
    "${GATE_STORE_ROOT:-/nix/store}"/*-nixos-system-*) ;;
    *) die "--closure 要填系统闭包路径（形如 /nix/store/<哈希>-nixos-system-…；当前系统可用 $(readlink -f /run/current-system) 取到），收到：$1";;
  esac
  [ -e "$1" ] || echo "注意：$1 目前不在本机商店里（还没构建或已被回收）" >&2
}
eval_closure() {  # 对部署树求值出「原有切换命令实际会切到的那个闭包」（只求值、不构建）
  command -v nix >/dev/null || die "找不到 nix，无法求值目标闭包"
  local out err
  err="$(mktemp "$DEPLOY_DIR/.eval.err.XXXXXX" 2>/dev/null || mktemp)"
  if ! out="$(NIX_CONFIG="${NIX_CONFIG:-} experimental-features = nix-command flakes" nix eval --raw \
        "$DEPLOY_FLAKE#nixosConfigurations.$DEPLOY_ATTR.config.system.build.toplevel" 2>"$err")"; then
    echo "---- 求值时的报错 ----" >&2; grep -vE "^warning: Git tree" "$err" | head -n 8 >&2; rm -f "$err"
    die "求值目标系统闭包失败（部署树 $DEPLOY_FLAKE，配置 $DEPLOY_ATTR）"
  fi
  rm -f "$err"
  case "$out" in
    /nix/store/*-nixos-system-*) ;;
    *) die "求值结果不像系统闭包路径：$out";;
  esac
  echo "$out"
}

desktop_weekly_window() {  # 台式机更新窗口：每周日 00:00–08:00（本地时间）；在窗口内返回 0
  local now dow hh
  now="${DEPLOY_WINDOW_NOW:-$(date +%s)}"
  case "$now" in ''|*[!0-9]*) return 1 ;; esac
  dow="$(date -d "@$now" '+%u' 2>/dev/null)" || return 1
  hh="$(date -d "@$now" '+%H' 2>/dev/null)" || return 1
  [ "$dow" = "7" ] && [ "$hh" -ge 0 ] && [ "$hh" -lt 8 ]
}

check_desktop_substitutable() {  # 台式机切换前：路径级判据（2026-12-13 修订，替代派生级 will be built 清单）
  # 返回 0=全部路径已有本机或可从分发服务器取到；1=有路径缺失（已打印清单）；2=无法判断（保守拒绝）
  # 做法：先求目标闭包的 store 路径，再 nix build --dry-run <闭包路径>（给路径不给派生）：
  # rc=0 且输出不含「don't know how to build these paths」→ 放行；含该句 → 其下路径会落到本地编译，拒绝；
  # rc≠0（求值失败/分发服务器不可达）→ 无法判断，保守拒绝。
  # 旧判据（派生级 will be built 清单）对没从头构建过的机器永远非空：187 个禁止替代的小件不在
  # 运行时闭包里、32 个可替代的系统级派生输出都在分发服务器上——会把本不需要构建的切换误判拒绝。
  local out rc closure missing n
  closure="$(NIX_CONFIG="${NIX_CONFIG:-} experimental-features = nix-command flakes" nix eval --raw \
        "$DEPLOY_FLAKE#nixosConfigurations.$DEPLOY_ATTR.config.system.build.toplevel" 2>/dev/null)"
  if [ -z "$closure" ]; then
    echo "✗ 无法求目标闭包路径（nix eval 失败）：脚本无法确认这次切换会不会落到本地编译，按保守拒绝。" >&2
    return 2
  fi
  out="$(NIX_CONFIG="${NIX_CONFIG:-} experimental-features = nix-command flakes" nix build --dry-run --no-link "$closure" 2>&1)"
  rc=$?
  if [ "$rc" -ne 0 ]; then
    echo "✗ 无法完成可替代性检查（nix build --dry-run 失败）：脚本无法确认这次切换会不会落到本地编译，按保守拒绝。" >&2
    printf '%s\n' "$out" | grep -vE '^warning: Git tree' | tail -n 8 | sed 's/^/  /' >&2
    return 2
  fi
  if printf '%s\n' "$out" | grep -q "don't know how to build these paths"; then
    missing="$(printf '%s\n' "$out" | sed -n "/don't know how to build these paths/,\$p" | grep -cE '^[[:space:]]*/nix/store/')"
    echo "✗ 拒绝切换：有 $missing 条运行时路径本机与分发服务器都没有（会落到本地编译）。清单（前 20 条）：" >&2
    printf '%s\n' "$out" | sed -n "/don't know how to build these paths/,\$p" | grep -E '^[[:space:]]*/nix/store/' | head -20 | sed 's/^/  /' >&2
    echo "  处理：先在笔记本上补齐/重新发布这些产物，再在周日窗口内切换。" >&2
    return 1
  fi
  return 0
}

# ---- 放行记录：每行  时间<TAB>闭包<TAB>执行人<TAB>状态<TAB>备注 ----
# 状态：ACTIVE（可用）/ CONSUMED（已用于一次成功的切换，当前系统就是它）/ MISMATCH（命令成功结束但当前系统不是它，要人来看）/ REVOKED（已撤销）
release_active() {  # 在放行记录里找这个闭包的 ACTIVE 记录，找到打印该行并返回 0
  local line
  [ -f "$RELEASES" ] || return 1
  line="$(awk -F'\t' -v c="$1" '$2==c && $4=="ACTIVE"' "$RELEASES" | tail -n 1)"
  [ -n "$line" ] || return 1
  printf '%s\n' "$line"
}
release_count_active() {  # 放行记录里可用记录的条数
  [ -f "$RELEASES" ] || { echo 0; return; }
  awk -F'\t' '$4=="ACTIVE"' "$RELEASES" | wc -l
}
release_mark() {  # release_mark <闭包> <新状态> <说明>：把这个闭包的全部 ACTIVE 记录改成新状态
  local tmp; tmp="$(mktemp "$RELEASES.tmp.XXXXXX")"
  awk -F'	' -v c="$1" -v st="$2" -v t="$(now)" -v who="$OPERATOR" -v n="$3" \
    'BEGIN{OFS="\t"} $2==c && $4=="ACTIVE" {$4=st; $5=$5 " | " st " 于 " t " 由 " who "：" n} {print}' \
    "$RELEASES" > "$tmp" && cat "$tmp" > "$RELEASES"; rm -f "$tmp"
}

# ---- 机器锁 ----
# 用 flock -n 对锁文件加锁：拿不到立即退出，并告诉来人锁从几点开始被占、怎么查是谁。
# 持有者的信息（开始时间、进程号、执行人、动作、命令）写在 HOLDER 文件里，正常退出时删除。
# 进程被强杀时锁会随进程自动释放；HOLDER 文件可能残留——下一个拿到锁的人会发现并清理它（锁能拿到就说明旧持有者已经不在）。
acquire_lock() {  # acquire_lock <动作> [等待秒数|不等待]
  mkdir -p "$DEPLOY_DIR"
  eval "exec $FD>\"\$LOCK\"" || die "打不开锁文件 $LOCK"
  if [ "${2:-nowait}" = nowait ]; then
    flock -n "$FD" || return 3
  else
    flock -w "$2" "$FD" || return 3
  fi
  if [ -e "$HOLDER" ]; then
    echo "注意：发现上一任持有者留下的信息（进程已不在），已清理：$(tr '\t' ' ' < "$HOLDER")" >&2
    logf "$1" "stale_holder_cleaned" "${CLOSURE:-}" "$(tr '\t' ' ' < "$HOLDER")"
  fi
  LOCK_START="$(now)"
  write_holder "$1"
  return 0
}
write_holder() {  # 持有者信息：开始时间、进程号、执行人、动作、命令、来源（命令定了之后再写一遍，覆盖旧内容）
  printf '开始时间\t%s\n进程号\t%s\n执行人\t%s\n动作\t%s\n命令\t%s\n来源\t%s\n' \
    "$LOCK_START" "$$" "${OPERATOR:-?}" "${1:-?}" "${CMDLINE:-（还没定，见下面的审计）}" "${SSH_CONNECTION:-本地}" > "$HOLDER"
}
print_lock_busy() {
  echo "✗ 已有一个部署动作在执行，本次立即退出（不会两个一起做）。" >&2
  if [ -e "$HOLDER" ]; then
    local start pid who action cmd
    start="$(awk -F'\t' '$1=="开始时间"{print $2}' "$HOLDER")"
    pid="$(awk -F'\t' '$1=="进程号"{print $2}' "$HOLDER")"
    who="$(awk -F'\t' '$1=="执行人"{print $2}' "$HOLDER")"
    action="$(awk -F'\t' '$1=="动作"{print $2}' "$HOLDER")"
    cmd="$(awk -F'\t' '$1=="命令"{print $2}' "$HOLDER")"
    echo "  锁从 $start 开始被占；执行人：$who；动作：$action；进程号：$pid" >&2
    echo "  对方在跑：$cmd" >&2
    echo "  查是不是还活着：ps -o pid,etime,args -p $pid" >&2
    echo "  看全部信息：cat $HOLDER" >&2
  else
    echo "  持有者信息还没写进 $HOLDER（对方刚拿到锁），或占锁的不是本脚本。" >&2
    echo "  查谁占着锁：fuser -v $LOCK ；或稍等几秒再看 cat $HOLDER" >&2
  fi
  echo "  等它结束再试；确认对方已经不在（进程不存在）才可以重试，不要删锁文件。" >&2
}
release_lock() { rm -f "$HOLDER"; eval "exec $FD>&-"; }

# ---- 解析参数 ----
ACTION="${1:-}"; [ -n "$ACTION" ] || { sed -n '2,40p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 2; }
shift
OPERATOR=""; CLOSURE=""; NOTE=""; EVIDENCE=""; REASON=""; DRYRUN=0; WAIT=0; DISCARD_LOCAL=0
CMD=()
while [ $# -gt 0 ]; do
  case "$1" in
    --operator) OPERATOR="${2:?--operator 需要值}"; shift 2;;
    --closure) CLOSURE="${2:?--closure 需要值}"; shift 2;;
    --note) NOTE="${2:?--note 需要值}"; shift 2;;
    --evidence) EVIDENCE="${2:?--evidence 需要值}"; shift 2;;
    --reason) REASON="${2:?--reason 需要值}"; shift 2;;
    --wait) WAIT="${2:?--wait 需要秒数}"; shift 2;;
    --discard-local) DISCARD_LOCAL=1; shift;;
    --accept-timer-catchup) ACCEPT_TIMER_CATCHUP=1; shift;;
    --dry-run) DRYRUN=1; shift;;
    --) shift; CMD=("$@"); break;;
    -h|--help) sed -n '2,40p' "$0" | sed 's/^# \{0,1\}//'; exit 0;;
    *) die "不认识的参数：$1（用 --help 看用法）";;
  esac
done
CMDLINE="${CMD[*]-}"

deploy_tree_local_check() {  # 打印部署树「只在本机的提交」「预期的身份回填」「其它未提交改动」；有真漂移返回 1
  local root; root="$(git -C "$DEPLOY_FLAKE" rev-parse --show-toplevel 2>/dev/null)" || {
    echo "✗ 部署树 $DEPLOY_FLAKE 不是 git 仓库，无法核对本地状态（拒绝同步）" >&2
    echo "  （当前取值来自：$([ -f "$GATE_ENV" ] && echo "配置文件 $GATE_ENV 或环境变量" || echo "内置默认或环境变量")；两台机器的应有值见 scripts/deploy/README.md——台式机 /root/nixos-git/nixos，构建机 /root/nixos/nixos）" >&2
    return 1
  }
  # git status 的路径相对仓库根；约定本地文件在 flake 子目录时，先算出相对前缀剥掉再匹配
  local prefix; prefix="$(realpath --relative-to="$root" "$DEPLOY_FLAKE" 2>/dev/null)"
  [ "$prefix" = "." ] && prefix=""
  local commits expected violations l p
  commits="$(git -C "$root" log HEAD --not --remotes --oneline 2>/dev/null)"
  # 卡面只要求「已跟踪文件的未提交改动」：跳过 ??（未跟踪）行——同步命令本身不会动它们
  # 身份回填产生的改动（LOCAL_OK_RE 里的 4 个文件）属预期：列出并标注，不算漂移；其余仍按原规则拦截。
  expected=""; violations=""
  while IFS= read -r l; do
    [ -n "$l" ] || continue
    p="${l:3}"
    p="${p#"$prefix"/}"
    if printf '%s' "$p" | grep -qE "^(${LOCAL_OK_RE#^})$"; then
      expected="${expected}${l}"$'\n'
    else
      violations="${violations}${l}"$'\n'
    fi
  done < <(git -C "$root" status --porcelain 2>/dev/null | grep -v '^??')
  if [ -n "$expected" ]; then
    echo "以下本地修改属预期的身份回填（不算本地漂移）："
    printf '%s' "$expected" | sed 's/^/    /'
  fi
  [ -n "$commits" ] || [ -n "$violations" ] || return 0
  echo "✗ 部署树存在未同步到主线的本地内容：" >&2
  if [ -n "$commits" ]; then
    echo "  只在本机的提交（git log HEAD --not --remotes）共 $(echo "$commits" | wc -l) 条：" >&2
    echo "$commits" | sed 's/^/    /' >&2
  fi
  if [ -n "$violations" ]; then
    echo "  其它已跟踪文件的未提交改动（预期回填文件已单列）：$(echo "$violations" | wc -l) 项" >&2
    echo "$violations" | sed 's/^/    /' >&2
  fi
  echo "  确认要丢弃或一并保留这些本地内容继续同步时，加 --discard-local 重试（清单与确认人会进审计日志）。" >&2
  return 1
}

deploy_tree_identity_state() {  # 判部署树是否已回填本地身份；输出诊断，返回 0=已回填、1=未回填
  local f="$DEPLOY_FLAKE/modules/users.nix" name keys ok=0
  if [ ! -f "$f" ]; then
    echo "找不到 $f（部署树不像一份 nixos 配置副本，无法确认身份）"
    return 1
  fi
  name="$(sed -nE 's/^[[:space:]]*userName[[:space:]]*=[[:space:]]*"([^"]*)";.*/\1/p' "$f" | head -1)"
  keys="$(sed -nE '/^[[:space:]]*adminKeys[[:space:]]*=[[:space:]]*\[/,/^[[:space:]]*\];/p' "$f" | grep -cE '^[[:space:]]*"(ssh-|ecdsa-|sk-)' || true)"
  if [ -z "$name" ]; then
    echo "users.nix 里没解析到 userName（无法确认身份）"; ok=1
  elif [ "$name" = "user" ]; then
    echo "userName 仍是公开仓库的占位值 user"; ok=1
  fi
  if [ "${keys:-0}" -eq 0 ]; then
    echo "adminKeys 为空（切换后 SSH 无法登录，远程部署会当场失联）"; ok=1
  fi
  if [ "$ok" -eq 0 ]; then
    echo "userName=$name，authorizedKeys=$keys 条"
  fi
  return "$ok"
}

deploy_tree_apply_identity() {  # 用部署树里的 apply-local-identity.sh 重新套用；返回 0=已套用、2=没有身份文件、1=失败
  local script="$DEPLOY_FLAKE/scripts/apply-local-identity.sh"
  [ -f "$DEPLOY_IDENTITY" ] || return 2
  if [ ! -f "$script" ]; then
    echo "✗ 自动恢复本地身份失败：部署树里找不到 $script" >&2
    return 1
  fi
  if ! bash "$script" "$DEPLOY_FLAKE" "$DEPLOY_IDENTITY"; then
    echo "✗ 自动恢复本地身份失败：$script 执行失败（身份文件：$DEPLOY_IDENTITY）" >&2
    return 1
  fi
  return 0
}

run_cmd() {  # 真正执行被包装的命令；返回它的退出码
  if [ ${#CMD[@]} -eq 0 ]; then
    echo "✗ 没有给出要执行的命令（写在 -- 之后）" >&2; return 2
  fi
  echo "▶ 执行：${CMD[*]}"
  "${CMD[@]}"
}

# 定时器补跑检查（2026-12-12 加）：切换会激活/重激活目标闭包的定时器；
# Persistent=true 的定时器若「上次触发早于最近一个应触发时刻」，systemd 激活时会立刻补跑，
# 可能覆盖刚做的切换（实例：2026-12-12 17:50，时点从周日 04:00 改到 18:00 后，update.timer
# 随切换激活时立刻补跑，自动切换覆盖了手工切换）。
# 判定（三条任一即按会补跑告警，保守）：
#   ① 目标闭包里新启用（当前系统没有）的 Persistent 定时器；
#   ② 日历时点有变更（目标闭包的 OnCalendar ≠ 当前系统的 OnCalendar）→ 戳必早于时点变更；
#   ③ 上次触发戳 + 一个周期（从日历粗推：每日 1440/每周 10080 分钟）< 现在；
#   读不到戳或日历形态未知 → 按会补跑处理（保守）。
# 无 --accept-timer-catchup 时检出即拒绝（退出 2）；带参数则继续并把确认记入审计。
# 定时器补跑检查（2026-12-12 重写）：切换会激活/重激活目标闭包的定时器；
# Persistent=true 的定时器若「上次触发早于最近一个应触发时刻」，systemd 激活时会立刻补跑，
# 可能覆盖刚做的切换（实例：2026-12-12 17:50，update.timer 随切换激活时立刻补跑，覆盖了手工切换）。
# 实现（不依赖 nix 求值与任何外部解释器）：
#   定时器清单 = 目标闭包 etc/systemd/system/*.timer 单元文件（Persistent= / OnCalendar= / WantedBy=timers.target）；
#   上次触发   = 目标机 stamp 文件（GATE_STAMP_DIR，默认 /var/lib/systemd/timers）的 mtime；
#   最近应触发 = 纯 date 推算（支持每日 HH:MM 与每周某日 HH:MM；推算不了的形态如实报「无法推算」并按保守处理）。
#   闭包里没有单元文件时回退读当前运行系统 /run/current-system 的定时器并说明口径（不把每台机器都判成无法判断）。
# 三种语义：无风险 → 放行并打印清单；有会补跑的 → 醒目告警，无 --accept-timer-catchup 则拒绝（exit 2）；
#           真无法判断 → 打印原因并拒绝。
nearest_trigger() { # <OnCalendar> <now_epoch> → 输出「最近一个应触发时刻」的 epoch；推算不了输出空、退出非零
  local cal="$1" now_s="$2" hhmm dow d ts wd i
  case "$cal" in
    # 带星期前缀的形态（如「Sun *-*-* 05:00:00」）必须先于 daily 的宽 glob，否则被误吞丢掉星期
    Sun\ *|Mon\ *|Tue\ *|Wed\ *|Thu\ *|Fri\ *|Sat\ *)
      dow=$(printf '%s' "$cal" | grep -oE '^(Sun|Mon|Tue|Wed|Thu|Fri|Sat)' | head -1)
      hhmm=$(printf '%s' "$cal" | grep -oE '[0-9]{1,2}:[0-9]{2}(:[0-9]{2})?' | head -1)
      [ -n "$dow" ] && [ -n "$hhmm" ] || return 1
      # %u 给出数字星期（Mon=1..Sun=7），locale 无关（%a 在中文 locale 下是「一」「日」等）
      case "$dow" in Sun) wnum=7;; Mon) wnum=1;; Tue) wnum=2;; Wed) wnum=3;; Thu) wnum=4;; Fri) wnum=5;; Sat) wnum=6;; esac
      for i in 0 1 2 3 4 5 6 7; do
        d=$(date -d "$i day ago" '+%Y-%m-%d' 2>/dev/null) || return 1
        wd=$(date -d "$d" '+%u')
        [ "$wd" = "$wnum" ] || continue
        ts=$(LC_ALL=C date -d "$d $hhmm" +%s 2>/dev/null) || return 1
        if [ "$ts" -le "$now_s" ]; then echo "$ts"; return 0; fi
      done
      return 1 ;;
    weekly)
      # systemd 的 weekly ≡ 每周日 00:00；先求「本周已过的周日 00:00」（now - %u 天）
      local now_d wnum_d
      now_d=$(date -d "@$now_s" '+%Y-%m-%d' 2>/dev/null) || return 1
      wnum_d=$(date -d "@$now_s" '+%u' 2>/dev/null) || return 1
      d=$(date -d "$now_d - $wnum_d days" '+%Y-%m-%d' 2>/dev/null) || return 1
      ts=$(date -d "$d 00:00" +%s 2>/dev/null) || return 1
      if [ "$ts" -le "$now_s" ]; then echo "$ts"; else
        ts=$(date -d "$d 00:00 -7 days" +%s 2>/dev/null) || return 1; echo "$ts"
      fi
      return 0 ;;
    daily)
      # systemd 的 daily ≡ 每日 00:00
      ts=$(date -d "today 00:00" +%s 2>/dev/null) || return 1
      if [ "$ts" -le "$now_s" ]; then echo "$ts"; else
        ts=$(date -d "yesterday 00:00" +%s 2>/dev/null) || return 1; echo "$ts"
      fi
      return 0 ;;
    *-*-*\ *:*)
      hhmm=$(printf '%s' "$cal" | grep -oE '[0-9]{1,2}:[0-9]{2}(:[0-9]{2})?' | head -1)
      [ -n "$hhmm" ] || return 1
      ts=$(LC_ALL=C date -d "today $hhmm" +%s 2>/dev/null) || return 1
      if [ "$ts" -le "$now_s" ]; then echo "$ts"; return 0; fi
      ts=$(LC_ALL=C date -d "yesterday $hhmm" +%s 2>/dev/null) || return 1
      echo "$ts"; return 0 ;;
    *) return 1 ;;
  esac
}
check_timer_catchup() {
  local tdir sdir stamp_f f name cal pers nearest stamp_s verdict catchup="" listed="" now_s
  tdir="$CLOSURE/etc/systemd/system"
  if [ ! -d "$tdir" ] || ! ls "$tdir"/*.timer >/dev/null 2>&1; then
    tdir="/run/current-system/etc/systemd/system"
    if [ -d "$tdir" ] && ls "$tdir"/*.timer >/dev/null 2>&1; then
      echo "ℹ 目标闭包里没有定时器单元文件，改按当前运行系统（$tdir）的定时器检查（口径：以运行系统为准）"
    else
      echo "⚠ 无法判断定时器补跑风险：目标闭包与当前运行系统都没有定时器单元文件（$CLOSURE/etc/systemd/system）"
      if [ "${ACCEPT_TIMER_CATCHUP:-0}" != "1" ]; then
        echo "✗ 拒绝继续：无法确认是否会立刻补跑。确认接受后加 --accept-timer-catchup 重跑"
        return 1
      fi
      logf timer_catchup accepted - "定时器清单不可得，已确认接受未知风险"
      return 0
    fi
  fi
  sdir="${GATE_STAMP_DIR:-/var/lib/systemd/timers}"
  now_s=$(date +%s)
  for f in "$tdir"/*.timer; do
    name=$(basename "$f" .timer)
    pers=$(grep -E '^[[:space:]]*Persistent=' "$f" 2>/dev/null | tail -1 | cut -d= -f2- | tr -d ' ')
    cal=$(grep -E '^[[:space:]]*OnCalendar=' "$f" 2>/dev/null | head -1 | cut -d= -f2- | tr -d '"')
    if [ "${pers:-false}" != "true" ]; then
      listed="$listed
  - $name：Persistent=${pers:-false}（或未设置），systemd 不会补跑，无风险"
      continue
    fi
    if ! grep -q 'WantedBy=.*timers.target' "$f" 2>/dev/null; then
      listed="$listed
  - $name：Persistent=true 但未挂到 timers.target，切换不会激活它，无风险"
      continue
    fi
    nearest=$(nearest_trigger "${cal:-}" "$now_s")
    stamp_f="$sdir/stamp-$name.timer"
    if [ -f "$stamp_f" ]; then stamp_s=$(stat -c %Y "$stamp_f" 2>/dev/null || true); else stamp_s=""; fi
    if [ -z "$cal" ]; then
      verdict="Persistent=true 但 OnCalendar 未设置，无法推算应触发时刻，按会补跑处理（保守）"
    elif [ -z "$nearest" ]; then
      verdict="OnCalendar 形态（$cal）无法推算，按会补跑处理（保守）"
    elif [ -z "$stamp_s" ]; then
      verdict="目标机没有该定时器的触发戳（新启用或从未触发），激活时会立刻补跑"
    elif [ "$((stamp_s + 300))" -lt "$nearest" ]; then
      verdict="上次触发 $(date -d "@$stamp_s" '+%F %T' 2>/dev/null) 早于最近应触发时刻 $(date -d "@$nearest" '+%F %T' 2>/dev/null)，激活时会补跑"
    else
      listed="$listed
  - $name：Persistent=true，上次触发 $(date -d "@$stamp_s" '+%F %T' 2>/dev/null) 不早于最近应触发时刻，无补跑风险"
      continue
    fi
    listed="$listed
  - $name：Persistent=true，OnCalendar=$cal —— 会补跑"
    catchup="$catchup
  - $name：$verdict"
  done
  echo "定时器补跑检查清单：$listed"
  [ -z "$catchup" ] && { echo "✓ 无会立刻补跑的定时器"; return 0; }
  echo "⚠ 检出会立刻补跑的 Persistent 定时器（激活时可能覆盖刚做的切换）：$catchup" >&2
  if [ "${ACCEPT_TIMER_CATCHUP:-0}" != "1" ]; then
    echo "✗ 拒绝继续：先处理上述定时器（stop 对应 timer/处理触发戳），或确认接受后加 --accept-timer-catchup 重跑"
    return 1
  fi
  logf timer_catchup accepted - "已确认接受会补跑的定时器"
  echo "⚠ 已确认接受定时器补跑（记入审计）"
  return 0
}

cmd_release() {
  need_operator
  [ -n "$CLOSURE" ] || die "release 需要 --closure <系统闭包路径>"
  validate_closure_path "$CLOSURE"
  # 身份检查（2026-12-12 加）：切换前部署树必须已经回填本机身份，否则切上去的是一套没有本机账号/公钥的配置
  # （当天实例：sync 的强制检出把身份回填冲掉，release 没拦住，三次切换都用了不带身份的版本）。
  local idmsg
  if ! idmsg="$(deploy_tree_identity_state 2>&1)"; then
    echo "✗ 拒绝放行：部署树未回填本地身份，切换后本机将没有你的登录账户与公钥。" >&2
    printf '%s\n' "$idmsg" | sed 's/^/  /' >&2
    echo "  部署树：$DEPLOY_FLAKE" >&2
    if [ -f "$DEPLOY_IDENTITY" ]; then
      echo "  身份文件存在：$DEPLOY_IDENTITY" >&2
      echo "  恢复办法：先跑 $0 sync …（同步后会自动重新套用）；或手动 bash $DEPLOY_FLAKE/scripts/apply-local-identity.sh $DEPLOY_FLAKE $DEPLOY_IDENTITY" >&2
    else
      echo "  身份文件不存在：$DEPLOY_IDENTITY（可用 DEPLOY_IDENTITY 环境变量或 gate.env 指定路径）" >&2
    fi
    logf release refused_identity - "tree=$DEPLOY_FLAKE"
    exit 2
  fi
  echo "✓ 本地身份检查通过：$idmsg"
  mkdir -p "$DEPLOY_DIR"
  # 试启动证据核验（2026-12-11 的实例：证据路径写错、应用没有从新闭包启动，备注却写了「通过」，脚本照常放行）。
  # 给了 --evidence 就必须真实存在且非空；核验结论由脚本生成并写进放行记录，不依赖手写备注。
  local hash ev_note ev_line
  if [ -n "$EVIDENCE" ]; then
    [ -f "$EVIDENCE" ] || die "拒绝登记：试启动证据文件不存在——$EVIDENCE"
    [ -s "$EVIDENCE" ] || die "拒绝登记：试启动证据文件为空（0 字节），说明不了试启动发生过——$EVIDENCE"
    hash="${CLOSURE#/nix/store/}"; hash="${hash%%-*}"
    ev_note="证据已核：存在且非空（$(wc -c < "$EVIDENCE") 字节）"
    if grep -q "$hash" "$EVIDENCE"; then
      ev_note="$ev_note；证据中含目标闭包路径（试启动来自待切换闭包）"
    else
      ev_note="$ev_note；证据中未发现目标闭包路径（如试启动走的是间接方式，请人工确认来源）"
    fi
    ev_line=" | 核验：$ev_note"
  else
    ev_line=" | 核验：未提供试启动证据文件"
  fi
  check_timer_catchup || exit 2
  local line; line="$(printf '%s\t%s\t%s\tACTIVE\t%s%s%s' "$(now)" "$CLOSURE" "$OPERATOR" "${NOTE:-}" "${EVIDENCE:+ | 证据：$EVIDENCE}" "$ev_line")"
  if [ "$DRYRUN" = 1 ]; then echo "（演练）将写入放行记录：$line"; return 0; fi
  echo "$line" >> "$RELEASES"
  echo "✓ 已登记放行：$CLOSURE（执行人 $OPERATOR，$(now)）"
  logf release ok "$CLOSURE" "note=${NOTE:-}"
}

cmd_revoke() {
  need_operator
  [ -n "$CLOSURE" ] || die "revoke 需要 --closure <系统闭包路径>"
  [ -f "$RELEASES" ] || die "还没有放行记录文件 $RELEASES"
  local tmp; tmp="$(mktemp "$RELEASES.tmp.XXXXXX")"
  awk -F'\t' -v c="$CLOSURE" -v t="$(now)" -v who="$OPERATOR" -v n="${NOTE:-}" \
    'BEGIN{OFS="\t"} $2==c && $4=="ACTIVE" {$4="REVOKED"; $5=$5 " | 撤销于 " t " 由 " who "：" n} {print}' \
    "$RELEASES" > "$tmp" && cat "$tmp" > "$RELEASES"; rm -f "$tmp"
  echo "✓ 已撤销 $CLOSURE 的放行记录"
  logf revoke ok "$CLOSURE" "note=${NOTE:-}"
}

cmd_switch() {
  need_operator
  case "${DEPLOY_KIND:-}" in
    desktop|laptop) ;;
    *) die "DEPLOY_KIND 只能是 desktop 或 laptop，收到：$DEPLOY_KIND（可用环境变量或 gate.env 配置）" ;;
  esac
  # 台式机的两道闸（2026-12-12 Human 规定：龙芯台式机不做本地编译/构建，只在每周日 00:00–08:00 更新）：
  # ① 窗口外一律拒绝（不提供绕过开关）；② 台式机切换必须走默认命令，否则无法检查会不会落到本地编译。
  if [ "$DEPLOY_KIND" = "desktop" ]; then
    if ! desktop_weekly_window; then
      echo "✗ 拒绝切换：台式机只允许在每周日 00:00–08:00 更新（Human 规定：龙芯台式机不做本地编译，只在周日窗口内更新；窗口外无例外）。" >&2
      echo "  现在：$(date '+%F %T %A')；允许窗口：周日 00:00–08:00（本地时间）。" >&2
      logf switch refused_window - "kind=desktop"
      exit 2
    fi
    if [ ${#CMD[@]} -gt 0 ]; then
      echo "✗ 拒绝切换：台式机切换必须用默认命令，脚本才能检查「这次切换会不会落到本地编译」；自定义命令无法确认目标闭包。" >&2
      logf switch refused_desktop_custom "${CLOSURE:-}"
      exit 2
    fi
  fi
  local target="" ev=""
  if [ -n "${CLOSURE:-}" ]; then validate_closure_path "$CLOSURE"; target="$CLOSURE"; fi
  if [ ${#CMD[@]} -gt 0 ] && [ -z "$target" ]; then
    die "带了自定义命令（${CMD[*]}）时必须用 --closure 指明核对哪个系统闭包——脚本无法知道这条命令会切到哪里"
  fi
  # 先拿锁再求值：同步部署树与切换共用这把锁，求值时部署树不会被别人改到一半
  acquire_lock switch nowait || { print_lock_busy; logf switch refused_lock "${target:-}"; exit 3; }
  trap 'release_lock' EXIT
  if [ ${#CMD[@]} -eq 0 ]; then
    # 默认命令会对部署树重新求值并切到求值结果，所以核对的必须是求值结果；
    # --closure 只是交叉核对：登记的闭包必须就是部署树现在求值出来的那个，否则拒绝、什么都不执行
    ev="$(eval_closure)" || { echo "（没有执行任何命令）" >&2; logf switch eval_failed "${target:-}"; exit 2; }
    if [ -n "$target" ] && [ "$ev" != "$target" ]; then
      echo "✗ 拒绝切换：--closure 与部署树求值结果不一致，没有执行任何命令。" >&2
      echo "  --closure（放行记录里核对的对象）：$target" >&2
      echo "  部署树 $DEPLOY_FLAKE 求值出来的（原有切换命令实际会切到的）：$ev" >&2
      echo "  默认的切换命令切的是后者。请先想清楚要切哪一个：" >&2
      echo "    · 要切求值结果：先对它试启动，再 $0 release --closure $ev …，然后不带 --closure 执行 switch" >&2
      echo "    · 部署树还没同步成你要的配方：先 $0 sync …，再重新执行" >&2
      logf switch refused_crosscheck "$target" "evaluated=$ev"
      exit 2
    fi
  check_timer_catchup || exit 2
    target="$ev"
  else
    echo "! 注意：你给了自定义命令，脚本无法知道这条命令会切到哪里。" >&2
    echo "  核对与事后比对用的闭包是：$target" >&2
    echo "  请确认「${CMD[*]}」确实切到这个闭包；不确定就不要用自定义命令。" >&2
    logf switch custom_cmd_notice "$target" "cmd=${CMD[*]}"
  fi
  if ! release_active "$target" >/dev/null; then
    echo "✗ 拒绝切换：放行记录里没有这个系统闭包。" >&2
    echo "  目标闭包：$target" >&2
    echo "  放行记录：$RELEASES（$(release_count_active) 条可用）" >&2
    echo "  正确做法：先对这个闭包做试启动（或包级冒烟），通过后执行：" >&2
    echo "    $0 release --closure $target --operator <名字> --note <试启动的证据>" >&2
    echo "  故障恢复确需跳过核对：$0 bypass --reason <原因> --operator <名字> -- <命令>" >&2
    logf switch refused_no_release "$target"
    exit 4
  fi
  echo "✓ 放行记录核对通过：$(release_active "$target")"
  if [ "$DEPLOY_KIND" = "desktop" ]; then
    local subs_rc
    check_desktop_substitutable; subs_rc=$?
    if [ "$subs_rc" -ne 0 ]; then
      logf switch refused_local_build "$target" "rc=$subs_rc"
      # 1=路径级缺失（有明确清单）；2=无法判断（保守拒绝）——退出码区分两种拒绝
      [ "$subs_rc" = "1" ] && exit 1
      exit 2
    fi
    echo "✓ 可替代性检查通过：目标闭包不需要本地构建（分发服务器产物齐全，或本机已经具备）"
  fi
  if [ ${#CMD[@]} -eq 0 ]; then
    CMD=(nixos-rebuild switch --flake "$DEPLOY_FLAKE#$DEPLOY_ATTR")
    # 台式机再加一道硬设置：切换命令本身禁止本地构建（max-jobs 0）。可替代性检查与真正切换之间即使
    # 有变化（比如检查后缓存产物被清理），命令也会失败而不是在台式机上编译。构建机不加。
    [ "$DEPLOY_KIND" = "desktop" ] && CMD+=(--max-jobs 0)
  fi
  CMDLINE="${CMD[*]}"
  if [ "$DRYRUN" = 1 ]; then
    echo "（演练）核对已通过，正式执行时将运行：${CMD[*]}"
    echo "（演练）不执行命令、不作废放行记录，现在释放锁。"
    logf switch dryrun_ok "$target"
    exit 0
  fi
  write_holder switch
  run_cmd; local rc=$?
  if [ "$rc" -eq 0 ]; then
    local cur; cur="$(readlink -f "$CURRENT_SYSTEM" 2>/dev/null)"
    [ -n "$cur" ] || cur="$(readlink "$CURRENT_SYSTEM" 2>/dev/null)"   # 目标已被回收时 readlink -f 会失败，退而取链接指向的路径
    if [ "$cur" = "$target" ]; then
      release_mark "$target" CONSUMED "切换成功，当前系统就是它"
      echo "✓ 切换完成，当前系统 = 放行的闭包；这条放行记录已作废。"
      logf switch ok "$target" "cmd=$CMDLINE"
    else
      release_mark "$target" MISMATCH "命令成功结束，但当前系统是 $cur，不是放行的闭包"
      echo "!! 切换命令成功结束，但当前系统不是放行的闭包——现在跑的是没试启动过的系统：" >&2
      echo "    放行：$target" >&2; echo "    当前：$cur" >&2
      echo "    这条放行记录已标成 MISMATCH（$0 status 里会醒目显示）。" >&2
      echo "    请立刻核对新系统；有问题按故障恢复处理（切回上一个代次），没问题也要重新试启动、重新登记。" >&2
      logf switch closure_mismatch "$target" "current=$cur cmd=$CMDLINE"
    fi
  else
    echo "✗ 切换命令失败（退出码 $rc）；系统状态请自行核对，放行记录保留未作废。" >&2
    logf switch cmd_failed "$target" "rc=$rc cmd=$CMDLINE"
  fi
  exit "$rc"
}

cmd_simple() {  # sync / gc：只加锁与留痕
  need_operator
  acquire_lock "$1" nowait || { print_lock_busy; logf "$1" refused_lock; exit 3; }
  trap 'release_lock' EXIT
  if [ "$DRYRUN" = 1 ]; then
    echo "（演练）已拿到锁；正式执行时将运行：${CMD[*]-（未给出命令）}"
    echo "（演练）不执行命令，现在释放锁。"
    logf "$1" dryrun_ok - "cmd=${CMD[*]-}"
    exit 0
  fi
  CMDLINE="${CMD[*]-}"; write_holder "$1"
  # 2026-12-12 加：同步命令里的 git 操作显式指向配置解析出的部署树，
  # 不再依赖调用者的当前目录（今晚实测：构建机上不 cd 到部署树，sync 里的 git push
  # 会打到别的仓库/失败）。参数经数组原样传给 bash -c 的位置参数，不做字符串拼接，
  # 带空格/引号的参数不会被重新解释；命令在子 shell 里执行，调用者目录不变。
  if [ "$1" = sync ] && [ ${#CMD[@]} -gt 0 ]; then
    CMD=(bash -c 'cd -- "$1" && shift && exec "$@"' _ "$DEPLOY_FLAKE" "${CMD[@]}")
  fi
  # 部署树本地状态检查（2026-12-11 的教训：部署树上有五个只在本机的提交，对齐主线时被整体冲掉，
  # 系统里回来了 Human 明确不要的旧入口）：只对 sync 生效（gc 不动部署树，switch 不改部署树内容）。
  if [ "$1" = sync ]; then
    local drift_report=""
    if ! drift_report="$(deploy_tree_local_check 2>&1)"; then
      printf '%s\n' "$drift_report" >&2
      if [ "$DISCARD_LOCAL" = 1 ]; then
        echo "▶ --discard-local：已确认处理上述本地内容继续同步（确认人：$OPERATOR；清单已进审计日志）" >&2
        logf sync discard_confirmed - "operator=$OPERATOR list=${drift_report//$'\n'/ ；}"
      else
        logf sync refused_local_drift - "list=${drift_report//$'\n'/ ；}"
        exit 2
      fi
    else
      [ -n "$drift_report" ] && printf '%s\n' "$drift_report"
    fi
  fi
  run_cmd; local rc=$?
  # sync 后本地身份保护（2026-12-12 加）：同步命令常带强制检出（reset --hard），会把部署树上的身份回填冲掉。
  # 同步成功后先确认身份是否还在；不在就调用部署树里的 apply-local-identity.sh 自动恢复（与发布作业同一做法）。
  if [ "$1" = sync ] && [ "$rc" -eq 0 ]; then
    local idstate idrc
    if idstate="$(deploy_tree_identity_state 2>&1)"; then
      echo "✓ 部署树已回填本地身份（同步后仍在）：$idstate"
    else
      deploy_tree_apply_identity; idrc=$?
      case "$idrc" in
        0)
          echo "✓ 已重新套用本地身份（$DEPLOY_IDENTITY）"
          logf sync identity_applied - "identity=$DEPLOY_IDENTITY"
          ;;
        2)
          echo "ℹ 未发现身份文件 $DEPLOY_IDENTITY，未套用本地身份（部署树仍未回填，release 会被拒绝）"
          logf sync identity_missing - "identity=$DEPLOY_IDENTITY"
          ;;
        *)
          echo "  （同步命令本身已执行成功，但本地身份没有恢复——先修好再继续同步其他动作；release 会再次拦截）" >&2
          logf sync identity_apply_failed - "identity=$DEPLOY_IDENTITY"
          exit 2
          ;;
      esac
    fi
  fi
  logf "$1" "$( [ "$rc" -eq 0 ] && echo ok || echo cmd_failed )" - "rc=$rc cmd=$CMDLINE"
  [ "$1" = sync ] && [ "$rc" -eq 0 ] && echo "提醒：同步了配方之后，切换前要重新试启动并登记放行（$0 release …）。"
  exit "$rc"
}

cmd_bypass() {
  need_operator
  [ -n "$REASON" ] || { echo "✗ bypass 必须用 --reason 写明为什么跳过放行核对（会记进审计日志）" >&2; logf bypass refused_no_reason; exit 5; }
  acquire_lock bypass "$WAIT" || { print_lock_busy; logf bypass refused_lock; exit 3; }
  trap 'release_lock' EXIT
  echo "! 绕过放行核对执行命令。原因：$REASON" >&2
  echo "  这一条会以 BYPASS 记进审计日志 $AUDIT，事后请在线程里说明。" >&2
  if [ "$DRYRUN" = 1 ]; then
    echo "（演练）正式执行时将运行：${CMD[*]-（未给出命令）}"; logf bypass dryrun - "reason=$REASON"; exit 0
  fi
  CMDLINE="${CMD[*]-}"; write_holder "bypass（原因：$REASON）"
  run_cmd; local rc=$?
  logf bypass "$( [ "$rc" -eq 0 ] && echo ok || echo cmd_failed )" - "reason=$REASON rc=$rc cmd=$CMDLINE"
  exit "$rc"
}

cmd_timers() {  # 只读：单独运行定时器补跑检查（不写任何记录，不需要 --operator）
  [ "${ACCEPT_TIMER_CATCHUP:-0}" = "1" ] && die "timers 是只读入口，不接受 --accept-timer-catchup（它是 release/switch 的确认参数，会写审计记录）；本子命令只报告结果"
  [ -n "$CLOSURE" ] || die "timers 需要 --closure <系统闭包路径>（形如 /nix/store/<哈希>-nixos-system-…；当前系统可用 \$(readlink -f /run/current-system) 取到）"
  validate_closure_path "$CLOSURE"
  # （路径格式由 validate_closure_path 统一校验，支持 GATE_STORE_ROOT 替身根）
  echo "== 只读定时器补跑检查：$CLOSURE =="
  check_timer_catchup
}

cmd_status() {
  echo "== 锁：$LOCK"
  if [ -e "$LOCK" ] && command -v fuser >/dev/null 2>&1; then
    # 只看有没有人打开着锁文件，不去抢锁（抢锁会让真正的部署动作误以为锁被占）
    if [ -n "$(fuser "$LOCK" 2>/dev/null)" ]; then
      echo "  正被占用："; sed 's/^/    /' "$HOLDER" 2>/dev/null || echo "    （持有者信息尚未写入）"
    else
      echo "  没有被占"
      [ -e "$HOLDER" ] && echo "  （有残留的持有者信息文件 $HOLDER，可删除）"
    fi
  elif [ -e "$LOCK" ]; then
    # 没有 fuser：用共享锁探测（只在极短的瞬间持有，不影响别人）
    if eval "exec $FD<>\"\$LOCK\"" && flock -s -n "$FD"; then
      echo "  没有被占"; eval "exec $FD>&-"
      [ -e "$HOLDER" ] && echo "  （有残留的持有者信息文件 $HOLDER，可删除）"
    else
      echo "  正被占用："; sed 's/^/    /' "$HOLDER" 2>/dev/null || echo "    （持有者信息尚未写入）"
    fi
  else
    echo "  没有被占（还没有人用过）"
  fi
  echo "== 放行记录：$RELEASES"
  if [ -f "$RELEASES" ]; then
    awk -F'\t' '{pre=($4=="MISMATCH")?"  !! ":"  "; printf "%s%s  %s  %s  %s  %s\n",pre,$4,$1,$3,substr($2,12,20),$5}' "$RELEASES"
    grep -q "MISMATCH" "$RELEASES" && echo "  !! 上面标 !! 的记录：切换命令成功结束但当前系统不是放行的闭包，说明现在跑的是没试启动过的系统，需要人来看。"
  else echo "  （还没有）"; fi
  echo "== 最近审计：$AUDIT"
  [ -f "$AUDIT" ] && tail -n 10 "$AUDIT" | sed 's/^/  /' || echo "  （还没有）"
}

case "$ACTION" in
  release) cmd_release;;
  revoke) cmd_revoke;;
  switch) cmd_switch;;
  sync|gc) cmd_simple "$ACTION";;
  bypass) cmd_bypass;;
  status) cmd_status;;
  timers) cmd_timers;;
  -h|--help) sed -n '2,40p' "$0" | sed 's/^# \{0,1\}//';;
  *) die "不认识的子命令：$ACTION（用 --help 看用法）";;
esac
