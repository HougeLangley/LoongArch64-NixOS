#!/usr/bin/env bash
# 台式机「每周日更新」单元的主脚本（systemd 单元周日 00:00 触发调用；模块提供 path 与依赖的商店路径）。
# 规则（Human 定，四点已定案）：台式机不做本地构建/编译；周日 00:00–08:00 窗口内更新；
# 有人在用跳过本周；分发服务器缺产物不更新等下周；窗口外无任何例外；团队成员在台式机也不编译。
# 步骤：a 窗口 → b 有人在用 → c 对齐主线+身份回填+身份检查 → d 缺产物探测（窗口内等待）→
#       e 以 --max-jobs 0 硬闸切换 → f 日志与说明性通知。
set -u

DEPLOY_TREE="${DEPLOY_TREE:-/root/nixos-git/nixos}"
# 属性名唯一出处：仓库 nixos/deploy-attr.txt。部署为商店脚本时由模块用环境变量 FLAKE_ATTR 注入；
# 单独在仓库里运行时按相对路径读同一文件，读不到才回退默认值（保持独立可用）。
FLAKE_ATTR="${FLAKE_ATTR:-$(tr -d '[:space:]' < "$(dirname "$0")/../deploy-attr.txt" 2>/dev/null)}"
FLAKE_ATTR="${FLAKE_ATTR:-loongarch64}"
ALIGN_LIB="${ALIGN_LIB:-align-common.sh}"                # 模块以商店路径覆盖
APPLY_IDENTITY="${APPLY_IDENTITY:-apply-local-identity.sh}"   # 模块以商店路径覆盖
CHECK_IDENTITY="${CHECK_IDENTITY:-check-identity-before-switch.sh}"   # 同上
IDENTITY_JSON="${IDENTITY_JSON:-/root/identity/identity.json}"
WEBHOOK_FILE="${WEBHOOK_FILE:-/etc/nix/loongarch64nix-unstable-webhook}"
LOG_FILE="${LOG_FILE:-/var/log/desktop-weekly-update.log}"
WIN_START_H="${WIN_START_H:-0}"
WIN_END_H="${WIN_END_H:-8}"
IDLE_GRACE_SEC="${IDLE_GRACE_SEC:-900}"      # 空闲宽限：会话空闲不足 15 分钟视为「在用」
PROBE_RETRY_SEC="${PROBE_RETRY_SEC:-900}"    # 缺产物重试间隔：15 分钟
DRY_LIST="${DRY_LIST:-}"                     # 测试注入：固定的 dry-build 输出
STATUS_FILE="${STATUS_FILE:-/var/lib/loongarch64nix-weekly-update/status}"  # 运行状态记录（格式约定见预检脚本，供预检读「上次结果」）
HEALTH_CHECK_SEC="${HEALTH_CHECK_SEC:-120}"  # 切换后健康检查宽限：最多等这么久让系统进入 running

LOG() {  # 双写 stdout（进 journal）与文件（持久）
  local line; line="$(printf '%s [%s] %s' "$(date -u +%FT%TZ)" "${2:-INFO}" "$1")"
  printf '%s\n' "$line"
  printf '%s\n' "$line" >> "$LOG_FILE" 2>/dev/null || true
}
NOTIFY() {  # 说明性通知：webhook 文件存在才发（内容不回显）；跳过类与失败类共用此入口，由文案区分
  LOG "$1" "NOTIFY"
  if [ -f "$WEBHOOK_FILE" ]; then
    curl -sS -m 10 --data-binary "台式机周更：$1" "$(cat "$WEBHOOK_FILE")" >/dev/null 2>&1 || true
  fi
}
in_window() { [ "$(date +%u)" = "7" ] && { local h; h=$((10#$(date +%H))); [ "$h" -ge "$WIN_START_H" ] && [ "$h" -lt "$WIN_END_H" ]; }; }
human_active() {
  loginctl list-sessions --no-legend 2>/dev/null | while read -r sid _ _ _ _; do
    t=$(loginctl show-session "$sid" -p Type --value 2>/dev/null)
    a=$(loginctl show-session "$sid" -p Active --value 2>/dev/null)
    r=$(loginctl show-session "$sid" -p Remote --value 2>/dev/null)
    case "$t" in x11|wayland) ;; *) continue ;; esac
    [ "$a" = "yes" ] || continue
    [ "$r" = "no" ] || continue
    i=$(loginctl show-session "$sid" -p IdleHint --value 2>/dev/null)
    if [ "$i" != "yes" ]; then echo active; continue; fi
    since=$(loginctl show-session "$sid" -p IdleSinceUSec --value 2>/dev/null)
    case "$since" in ''|*[!0-9]*) continue ;; esac
    now=$(date +%s)                          # 统一单位：IdleSinceUSec 是微秒，先换成秒再比
    since=$((since / 1000000))
    age=$((now - since)); [ "$age" -lt 0 ] && age=0
    [ "$age" -lt "$IDLE_GRACE_SEC" ] && echo active
  done | grep -q active
}
missing_paths() {  # 台式机侧缺产物探测：路径级判据（2026-12-13 修订，替代派生级 will be built 清单）
  # 做法：先求目标闭包的 store 路径，再 nix build --dry-run <闭包路径>（给路径不给派生）。
  # 输出含「don't know how to build these paths」→ 其下路径即缺失（会落到本地编译）；
  # 只有「paths will be fetched」（能从分发服务器取）不算缺失。
  # 旧判据（派生级清单）对没从头构建过的机器永远非空：187 个禁止替代的小件不在运行时
  # 闭包里、32 个可替代的系统级派生输出都在分发服务器上——计数与「会不会本地编译」无关。
  # 求值或查询失败 → __EVAL_FAILED__（无法判断），绝不当作齐全。
  if [ -n "$DRY_LIST" ]; then
    [ "$DRY_LIST" = "__COMPLETE__" ] && return 0   # 测试注入：明确「齐全」
    printf '%s\n' "$DRY_LIST"; return 0
  fi
  local closure out rc
  closure=$(NIX_CONFIG="experimental-features = nix-command flakes" nix eval --raw \
    "$DEPLOY_TREE#nixosConfigurations.$FLAKE_ATTR.config.system.build.toplevel" 2>/dev/null) || {
    printf '%s\n' '__EVAL_FAILED__'; return 0
  }
  [ -n "$closure" ] || { printf '%s\n' '__EVAL_FAILED__'; return 0; }
  out=$(NIX_CONFIG="experimental-features = nix-command flakes" nix build --dry-run --no-link "$closure" 2>&1); rc=$?
  if printf '%s\n' "$out" | grep -q "don't know how to build these paths"; then
    printf '%s\n' "$out" | sed -n "/don't know how to build these paths/,\$p" | grep -E '^[[:space:]]+/nix/store/' || true
    return 0
  fi
  [ "$rc" -ne 0 ] && { printf '%s\n' '__EVAL_FAILED__'; return 0; }
  return 0
}

mkdir -p "$(dirname "$LOG_FILE")" 2>/dev/null || true

AUDIT_LOG="${WEEKLY_AUDIT_LOG:-/root/deploy/deploy.log}"  # 与放行脚本同一份审计日志
audit_line() {  # 自动切换也要在放行审计里留痕：谁、何时、切到哪个闭包、主线提交、结果
  mkdir -p "$(dirname "$AUDIT_LOG")" 2>/dev/null || true
  printf '%s\taction=weekly-switch\tresult=%s\tclosure=%s\toperator=%s\tcommit=%s\t%s\n' \
    "$(date '+%Y-%m-%dT%H:%M:%S%z')" "$1" "${2:--}" "${AUDIT_UNIT:-desktop-weekly-update.service}" "${3:--}" "$4" >> "$AUDIT_LOG" 2>/dev/null || true
}

write_status() {  # 状态记录：state/at/commit 必写；missing_count/generation 按 state 附带；detail 可选
  # $1=state $2=commit(可空=unknown) $3=detail(可空) $4=额外行(如 missing_count=N / generation=M)
  mkdir -p "$(dirname "$STATUS_FILE")" 2>/dev/null || true
  { printf 'state=%s\n' "$1"
    printf 'at=%s\n' "$(date '+%Y-%m-%dT%H:%M:%S%z')"
    printf 'commit=%s\n' "${2:-unknown}"
    [ -n "${4:-}" ] && printf '%s\n' "$4"
    [ -n "${3:-}" ] && printf 'detail=%s\n' "$3"
  } > "$STATUS_FILE" 2>/dev/null || true
}

LOG "===== 周更单元启动 ====="
write_status running

# a. 窗口检查（周日 = date +%u 7，与语言环境无关）
if ! in_window; then
  LOG "窗口外（$(date '+%a %H:%M')），不更新"
  write_status skipped_window "" "窗口外不更新"
  exit 0
fi
LOG "窗口内（$(date '+%a %H:%M')），继续"

# b. 有人在用检查（活跃非空闲图形会话；空闲宽限 15 分钟）
if human_active; then
  NOTIFY "本周因 Human 在用（有活跃图形会话或近 15 分钟有键鼠输入），跳过更新，下周日再做"
  write_status skipped_in_use "" "Human 在用，跳过本周"
  exit 0
fi
LOG "无活跃图形会话，继续"

# c. 对齐主线 + 身份回填 + 身份检查
if [ ! -f "$ALIGN_LIB" ]; then
  NOTIFY "本周跳过：对齐库缺失（$ALIGN_LIB），无法对齐主线"
  write_status failed "" "对齐库缺失，无法对齐主线"
  exit 0
fi
# shellcheck disable=SC1090
. "$ALIGN_LIB"
# 对齐对象是 git 仓库根（.git 在 DEPLOY_TREE 的上一级：DEPLOY_TREE 是 flake 子目录）
if ! align_src "$(git -C "$DEPLOY_TREE" rev-parse --show-toplevel 2>/dev/null || dirname "$DEPLOY_TREE")"; then
  NOTIFY "本周跳过：部署树对齐主线失败（网络或远端不可用）"
  write_status failed "" "对齐主线失败"
  exit 0
fi
COMMIT=$(git -C "$DEPLOY_TREE" rev-parse --short HEAD 2>/dev/null || echo unknown)
LOG "部署树已对齐主线：$COMMIT"
if [ -f "$IDENTITY_JSON" ]; then
  if ! bash "$APPLY_IDENTITY" "$DEPLOY_TREE" "$IDENTITY_JSON"; then
    NOTIFY "本周跳过：身份回填失败（对齐 reset 后未恢复身份），不切换"
    write_status failed "$COMMIT" "身份回填失败，不切换"
    exit 0
  fi
  LOG "身份已回填"
fi
if ! bash "$CHECK_IDENTITY" "$DEPLOY_TREE"; then
  NOTIFY "本周跳过：身份检查未通过（公开默认身份不可切换），不切换"
  write_status failed "$COMMIT" "身份检查未通过，不切换"
  exit 0
fi
LOG "身份检查通过"

# d. 缺产物探测：窗口内每 15 分钟重试；齐全即继续，08:00 截止后不再开始切换
try=0
while :; do
  miss=$(missing_paths)
  if [ "$miss" = "__EVAL_FAILED__" ]; then
    NOTIFY "本周跳过：缺产物探测求值失败（无法判断），不更新，等下周"
    write_status skipped_missing "$COMMIT" "dry-build 求值失败，无法判断，不切换" "missing_count=0"
    exit 0
  fi
  if [ -z "$miss" ]; then
    LOG "目标闭包完整（分发服务器可足量提供），开始切换"
    break
  fi
  h=$((10#$(date +%H)))
  if [ "$h" -ge "$WIN_END_H" ]; then
    miss_n=$(printf '%s\n' "$miss" | wc -l)
    NOTIFY "本周因缺产物未更新（到 08:00 仍缺 ${miss%%$'\n'*} 等 $miss_n 个路径），等下周：$(printf '%s' "$miss" | head -2 | tr '\n' '；')"
    write_status skipped_missing "$COMMIT" "到 08:00 仍缺产物，等下周" "missing_count=$miss_n"
    exit 0
  fi
  try=$((try + 1))
  LOG "缺产物（第 $try 次）：$(printf '%s' "$miss" | head -1)；${PROBE_RETRY_SEC}s 后重试（窗口内等待发布作业完成）"
  sleep "$PROBE_RETRY_SEC"
  if ! in_window; then
    miss_n=$(printf '%s\n' "$miss" | wc -l)
    NOTIFY "本周因缺产物未更新（窗口结束仍缺），等下周"
    write_status skipped_missing "$COMMIT" "窗口结束仍缺产物，等下周" "missing_count=$miss_n"
    exit 0
  fi
done

# e. 以禁止本地构建的硬闸切换（--max-jobs 0：任何需本地构建的路径都会让命令失败而不是编译）
# 失败单元基线必须在切换前取样，否则「不高于切换前」这条判据形同虚设
failed_before=$(systemctl list-units --state=failed --no-legend 2>/dev/null | wc -l)
if [ "$((10#$(date +%H)))" -ge "$WIN_END_H" ]; then
  NOTIFY "已过 08:00，本周不再开始切换（等下周窗口）"
  write_status skipped_window "$COMMIT" "已过 08:00，不再开始切换"
  exit 0
fi
if ! sw=$(NIX_CONFIG="experimental-features = nix-command flakes" nixos-rebuild switch --flake "$DEPLOY_TREE#$FLAKE_ATTR" --max-jobs 0 2>&1); then
  audit_line FAIL "unknown" "$COMMIT" "切换失败（--max-jobs 0 硬闸或其它原因）"
  NOTIFY "本周切换失败（--max-jobs 0 硬闸或其它原因）：$(printf '%s' "$sw" | tail -1)"
  write_status failed "$COMMIT" "切换失败：$(printf '%s' "$sw" | tail -1)"
  exit 0
fi
newgen=$(readlink /run/current-system 2>/dev/null || echo '?')
LOG "切换完成，新代次：$newgen"

# f. 切换后健康检查（带宽限，宁可多等不误回滚）；不过 → 自动回滚到上一代（回滚不触发构建）
health_ok() {
  local waited=0 st=""
  while [ "$waited" -lt "$HEALTH_CHECK_SEC" ]; do
    st=$(systemctl is-system-running 2>/dev/null || true)
    [ "$st" = "running" ] && break
    sleep 5; waited=$((waited + 5))
  done
  [ "$st" = "running" ] || return 1
  systemctl is-active --quiet display-manager.service 2>/dev/null || return 1
  local failed_after; failed_after=$(systemctl list-units --state=failed --no-legend 2>/dev/null | wc -l)
  [ "$failed_after" -le "$failed_before" ]
}
if ! health_ok; then
  LOG "切换后健康检查未通过（系统未 running / 显示管理器不在 / 失败单元变多），回滚到上一代"
  nixos-rebuild switch --rollback >/dev/null 2>&1 || true
  audit_line ROLLBACK "$newgen" "$COMMIT" "切换后健康检查未通过，已回滚"
  write_status failed "$COMMIT" "切换后健康检查未通过，已回滚"
  NOTIFY "本周切换后健康检查未通过，已自动回滚到上一代（详见日志）"
  exit 0
fi
audit_line OK "$newgen" "$COMMIT" "周日窗口自动更新完成（只取二进制，--max-jobs 0）"
write_status updated "$COMMIT" "" "generation=${newgen##*/}"
NOTIFY "台式机周更完成：已切换到新代次 $newgen（只取二进制，--max-jobs 0 禁止本地构建）"
exit 0
