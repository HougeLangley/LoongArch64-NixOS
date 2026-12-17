#!/usr/bin/env bash
# build-window.sh —— Chromium 重编窗口的开/跑/查/收（2026-12-13 加）。
# 把 docs/18 §18.10.1 手册的步骤做成子命令，减少手敲长命令的错；每次开窗可复用。
# 全部子命令支持 --dry-run：只打印将执行的命令，不改任何状态。
#   open  [--repo <默认 /srv/loongarch64nix-src>] --dest /srv/chromium-build --commit <提交> [--fallback-at "YYYY-MM-DD HH:MM"]
#         前置核对（无段单元在跑、发布未在跑、deploy/nightly 锁空闲、5 支定时器都在位）不满足则拒绝并列原因；
#         stop 5 支定时器并核对；写 /run/systemd/system/chromium-restore-timers.sh 与 .service
#         （幂等 start 5 支 + logger；创建后不 start）并 daemon-reload；建兜底 timer
#         （默认时点 = 实际开窗时间 + 40h + 4h；上限只经 --fallback-at 传入，由调用方或手册给出）；
#         git clone <repo> <dest>（不带 --branch，来源树可能是游离 HEAD）并 git checkout <提交>、git log -1 核对；
#         最后打印开窗时间、预计结束、兜底时点、日志路径。
#   start systemd-run 起构建单元（工作目录 <dest>/nixos/packages/chromium、OnSuccess/OnFailure=
#         chromium-restore-timers.service、StandardOutput=append:<dest>/build.log、--keep-failed、--collect），
#         参数与手册逐字一致；启动前再核一次恢复单元存在。
#   status 只读打印 5 支定时器状态、构建单元状态、恢复单元与兜底定时器状态、日志末 20 行、已用时长。
#   close 幂等 start 5 支定时器并核对；清理 /run 下的恢复脚本/单元/兜底 timer；daemon-reload。
set -Eeuo pipefail

TIMERS=(
  loongarch64nix-unstable-build.timer
  loongarch64nix-unstable-build-cont1.timer
  loongarch64nix-unstable-build-cont2.timer
  loongarch64nix-unstable-build-heavy.timer
  loongarch64nix-publish.timer
)
SEGMENT_UNITS=(
  loongarch64nix-unstable-build.service
  loongarch64nix-unstable-build-cont1.service
  loongarch64nix-unstable-build-cont2.service
  loongarch64nix-unstable-build-heavy.service
)
# /run 目录可被环境变量覆盖（测试替身用；生产默认 /run/systemd/system）
RUN_DIR=${CHROMIUM_WINDOW_RUN_DIR:-/run/systemd/system}
RESTORE_UNIT=chromium-restore-timers.service
RESTORE_UNIT_FILE=$RUN_DIR/chromium-restore-timers.service
# 前置核对用的真实锁（2026-12-13 预审修正）：夜间运行器锁在 /srv/unstable-build/lock
# （run.py 的 LOCK，gc.sh 同样 fuser 它）；部署闸门锁在 $DEPLOY_DIR/deploy.lock
# （deploy-gate.sh，DEPLOY_DIR 默认 /root/deploy）。
# 窗口构建产物的 GC 根（发布到缓存前保住产物；某次回收不认窗口构建单元，独立保险）
GC_ROOT_DIR=${CHROMIUM_WINDOW_GCROOTS:-/nix/var/nix/gcroots/chromium-window}
GC_ROOT_NAME=${CHROMIUM_WINDOW_GC_ROOT_NAME:-chromium-window-build-$(date +%Y%m%d%H%M%S)}
GC_ROOT_NAME_FILE=$RUN_DIR/gc-root-name
CGROUP_ROOT=${CHROMIUM_WINDOW_CGROUP_ROOT:-/sys/fs/cgroup}
PROC_ROOT=${CHROMIUM_WINDOW_PROC_ROOT:-/proc}
NIGHTLY_LOCK=${CHROMIUM_WINDOW_NIGHTLY_LOCK:-/srv/unstable-build/lock}
DEPLOY_LOCK=${CHROMIUM_WINDOW_DEPLOY_DIR:-/root/deploy}/deploy.lock
RESTORE_SH=$RUN_DIR/chromium-restore-timers.sh
FALLBACK_TIMER=$RUN_DIR/chromium-restore-fallback.timer
FALLBACK_SERVICE=$RUN_DIR/chromium-restore-fallback.service
DRY_RUN=0
# 克隆来源默认=发布树（周更对齐它；部署树 /root/nixos 不被周更对齐，可能缺补丁提交）
REPO=${CHROMIUM_WINDOW_REPO:-/srv/loongarch64nix-src}
DEST=/srv/chromium-build
COMMIT=
FALLBACK_AT=
OPEN_EPOCH=0
# status 的编译进度近似口径：ninja 日志按动作哈希去重后的边数，减去启动首轮的基线条数，
# 再除以计划总边数。两个值允许测试用环境变量替换；生产默认：总边数 57231 的依据是 docs/18 §18.6
# 「Chromium 全量约 5.7 万条构建边」（上一轮实测的约数，本轮可能略超，百分比因此封顶 100%）；
# 首轮基线 72 是 2026-12-15 实测：ninja 启动后的第一轮（14:14:05–14:14:22，chrome_sandbox、libc++ 等）
# 在日志里是单独的一组 72 条边。
NINJA_TOTAL_EDGES=${CHROMIUM_WINDOW_NINJA_TOTAL:-57231}
NINJA_FIRST_ROUND=${CHROMIUM_WINDOW_NINJA_FIRST_ROUND:-72}

log() { echo "[build-window] $*"; }
die() { echo "[build-window] 错误：$*" >&2; exit 1; }
# 统一执行点：--dry-run 时只打印不改状态
run() {
  if [ "$DRY_RUN" = 1 ]; then echo "DRY-RUN: $*"; else "$@"; fi
}
# 只读命令直接执行（不改状态，dry-run 也允许）
ro() { "$@"; }

fallback_epoch() { # $1=开窗 epoch；输出兜底 epoch
  echo $(( $1 + 40 * 3600 + 4 * 3600 ))
}

cmd_open() {
  local reasons=()
  local pub_state
  pub_state=$(unit_state loongarch64nix-publish.service)
  case "$pub_state" in
    active|activating|reloading)
      log "提示：每日发布作业正在运行（补跑/常规），开窗不拦截；它只做网络与求值，不占 CPU（只提示不拦截）" ;;
  esac
  # 前置 1：无段单元在跑
  for u in "${SEGMENT_UNITS[@]}"; do
    st=$(ro systemctl is-active "$u" 2>/dev/null || true)
    case "$st" in active|activating|reloading) reasons+=("段单元 $u 处于 $st");; esac
  done
  # 前置 2：发布未在跑
  st=$(ro systemctl is-active loongarch64nix-unstable-publish-segment.service 2>/dev/null || true)
  case "$st" in active|activating|reloading) reasons+=("发布单元 loongarch64nix-unstable-publish-segment.service 处于 $st");; esac
  # 前置 3：deploy/nightly 锁空闲（真实锁路径）
  for lock in "$NIGHTLY_LOCK" "$DEPLOY_LOCK"; do
    if ro fuser -s "$lock" 2>/dev/null; then reasons+=("锁 $lock 被持有"); fi
  done
  # 前置 4：5 支定时器都在位
  for t in "${TIMERS[@]}"; do
    if ! ro systemctl list-unit-files "$t" --no-legend 2>/dev/null | grep -q .; then reasons+=("定时器 $t 不在位"); fi
  done
  # 前置 5：目标目录不存在（避免克隆/检出失败后停在半开状态）
  if [ -e "$DEST" ]; then reasons+=("目标目录 $DEST 已存在"); fi
  if [ "${#reasons[@]}" -gt 0 ]; then
    echo "前置不满足，拒绝开窗：" >&2
    for r in "${reasons[@]}"; do echo "  - $r" >&2; done
    exit 1
  fi
  log "前置核对通过（无段/发布在跑、锁空闲、5 支定时器在位）"
  [ -n "$COMMIT" ] || die "open 需要 --commit <含 0023 的提交>"
  OPEN_EPOCH=$(date +%s)
  local fb fallback_at
  fb=$(fallback_epoch "$OPEN_EPOCH")
  if [ -n "$FALLBACK_AT" ]; then
    fallback_at=$FALLBACK_AT
    fb=$(date -d "$FALLBACK_AT" +%s) || die "兜底时点无法解析：$FALLBACK_AT"
  else
    fallback_at=$(date -d "@$fb" "+%Y-%m-%d %H:%M")
  fi
  # ① 克隆检出（来源树可能是游离 HEAD，故不带 --branch；不依赖定时器停没停，
  #    失败在停定时器之前暴露，避免「暂停了却没开起来」）
  # 本地来源先在来源树核对提交：dry-run 不创建 $DEST 也能得到结论。URL 来源
  # （如 --repo https://…）不能做 git -C 目录核对，跳过前置、保留克隆后核对。
  case "$REPO" in
    *://*)
      if [ "$DRY_RUN" = 1 ]; then
        echo "DRY-RUN: URL 来源：提交将在克隆后核对（$REPO）"
      fi
      ;;
    *)
      if ! ro git -C "$REPO" cat-file -e "$COMMIT^{commit}" 2>/dev/null; then
        die "提交 $COMMIT 在来源树 $REPO 中不可解析（来源可能是浅克隆或未对齐）：用 --repo 指向远端仓库，或先对齐来源树；换 --repo 指向含该提交的树，或先在该树 fetch+checkout"
      fi
      if [ -d "$REPO" ]; then
        shallow=$(ro git -C "$REPO" rev-parse --is-shallow-repository 2>/dev/null || true)
        if [ "$shallow" = "true" ] && ! ro git -C "$REPO" merge-base --is-ancestor "$COMMIT" HEAD 2>/dev/null; then
          if [ "$DRY_RUN" = 1 ]; then
            echo "DRY-RUN: 来源是浅克隆：刚 fetch 进来、HEAD 不可达的提交可能带不到克隆里；如 checkout 报「无法读取树」请改用 --repo 指向远端"
          else
            log "来源是浅克隆：刚 fetch 进来、HEAD 不可达的提交可能带不到克隆里；如 checkout 报「无法读取树」请改用 --repo 指向远端"
          fi
        fi
      fi
      ;;
  esac
  run git clone "$REPO" "$DEST"
  run git -C "$DEST" checkout "$COMMIT"
  if [ "$DRY_RUN" = 1 ]; then
    echo "DRY-RUN: git -C $DEST log -1（检出后核对，应看到 $COMMIT）"
  else
    if ! ro git -C "$DEST" cat-file -e "$COMMIT^{commit}" 2>/dev/null; then
      die "提交 $COMMIT 检出后在 $DEST 中不可解析（来源可能是浅克隆或未对齐）：用 --repo 指向远端仓库，或先对齐来源树"
    fi
    log "git log -1 核对（应看到 $COMMIT）：$(ro git -C "$DEST" log -1 --format=%H)"
  fi
  # ② 暂停 5 支定时器；此后任何一步失败都自动收窗（等价 close：start 5 支、
  #    清 /run 单元、daemon-reload），否则夜间构建被白停两天
  # 收窗按「实际停过的定时器」恢复：某次 stop 本身失败时，已停的被恢复、未停的不动（幂等）
  STOPPED_TIMERS=()
  window_abort() {
    echo "[build-window] 开窗失败、定时器已恢复" >&2
    if [ "${#STOPPED_TIMERS[@]}" -gt 0 ]; then
      for t in "${STOPPED_TIMERS[@]}"; do systemctl start "$t" || true; done
    fi
    rm -f "$RESTORE_SH" "$RESTORE_UNIT_FILE" "$FALLBACK_TIMER" "$FALLBACK_SERVICE" 2>/dev/null || true
    rm -f "$RUN_DIR/window-opened" 2>/dev/null || true
    systemctl daemon-reload 2>/dev/null || true
    exit 1
  }
  # trap 在第一次 stop 之前安装（dry-run 不安装会动手的 trap，只打印）
  if [ "$DRY_RUN" = 1 ]; then
    echo "DRY-RUN: 安装 trap window_abort ERR（失败自动收窗，按实际停过的恢复）"
  else
    trap window_abort ERR
  fi
  for t in "${TIMERS[@]}"; do
    run systemctl stop "$t"
    STOPPED_TIMERS+=("$t")
  done
  if [ "$DRY_RUN" = 1 ]; then
    log "（dry-run：未实际停，核对跳过）"
  else
    log "核对：仍有下次触发的相关定时器 $(timer_next_count) 个（应为 0）"
  fi
  # ② 写 /run 恢复脚本与单元（创建后不 start——start 等于立即恢复、撤销暂停）
  run mkdir -p "$RUN_DIR"
  if [ "$DRY_RUN" = 1 ]; then
    echo "DRY-RUN: 写 $RESTORE_SH（幂等 start 5 支定时器 + logger chromium-window）"
    echo "DRY-RUN: 写 $RESTORE_UNIT（Type=oneshot ExecStart=上述脚本）"
    echo "DRY-RUN: systemctl daemon-reload（创建后不 start 恢复单元）"
    echo "DRY-RUN: 写兜底 timer/service（OnCalendar=$(date -d "@$fb" '+%Y-%m-%d %H:%M:%S')，ExecStart=start $RESTORE_UNIT）"
    echo "DRY-RUN: systemctl daemon-reload"
  else
    cat > "$RESTORE_SH" <<RSH
#!/bin/sh
set -u
for t in ${TIMERS[*]}; do systemctl is-active --quiet "\$t" || systemctl start "\$t"; done
echo "已恢复夜间定时器" | logger -t chromium-window
exit 0
RSH
    chmod +x "$RESTORE_SH"
    cat > "$RESTORE_UNIT_FILE" <<USH
[Unit]
Description=恢复夜间定时器（Chromium 构建窗口收尾，幂等）
[Service]
Type=oneshot
ExecStart=$RESTORE_SH
USH
    run systemctl daemon-reload
    log "恢复单元已写（创建后不 start）：$(systemctl cat $RESTORE_UNIT | head -1)"
    # ③ 兜底定时器（若定时器仍暂停则强制恢复）
    run systemd-run --unit=chromium-restore-fallback --on-calendar="$(date -d "@$fb" '+%Y-%m-%d %H:%M:%S')" systemctl start $RESTORE_UNIT
    printf '%s\n' "$OPEN_EPOCH" > "$RUN_DIR/window-opened"
    printf '%s\n' "$GC_ROOT_NAME" > "$GC_ROOT_NAME_FILE"
  fi
  trap - ERR
  local est=$(( OPEN_EPOCH + 40 * 3600 ))
  log "开窗时间：$(date -d "@$OPEN_EPOCH" '+%F %T')"
  log "预计结束：$(date -d "@$est" '+%F %T')（约 40 小时，实际以构建为准）"
  log "兜底时点：$fallback_at（强制恢复定时器）"
  log "日志路径：$DEST/build.log（start 后生成）"
}

cmd_start() {
  [ -f "$RESTORE_SH" ] && [ -f "$RESTORE_UNIT_FILE" ] || die "恢复单元不存在（先 open）"
  # 根名由 open 写入，start 与后续 status/close 共用同一个名字（不能各按当前时间重算）。
  if [ -z "${CHROMIUM_WINDOW_GC_ROOT_NAME:-}" ] && [ -s "$GC_ROOT_NAME_FILE" ]; then
    GC_ROOT_NAME=$(head -1 "$GC_ROOT_NAME_FILE")
  elif [ -z "${CHROMIUM_WINDOW_GC_ROOT_NAME:-}" ]; then
    printf '%s\n' "$GC_ROOT_NAME" > "$GC_ROOT_NAME_FILE"
  fi
  # 构建成功才登记 GC 根（--out-link 直接建在 gcroots 下：失败时 nix 不会创建链接）；
  # 目录由本单元（root）创建；OnSuccess/OnFailure 钩子行为不变。
  # 解释器必须写绝对路径（2026-12-15 修）：这台 NixOS 机器没有 /bin/bash，
  # systemd-run 的 ExecStart 写裸 bash 会被 systemd 解析为 /bin/bash 而秒败
  # （日志「Unable to locate executable '/bin/bash'」）；运行时用 command -v 解析
  # 本机真实路径写进单元。Environment 显式给 PATH（sw/bin 在前），单元内 nix 可用。
  BASH_BIN=$(command -v bash)
  [ -x "$BASH_BIN" ] || die "找不到 bash 解释器" 2
  run systemd-run --collect --unit=chromium-build \
    -p WorkingDirectory="$DEST/nixos/packages/chromium" \
    -p StandardOutput=append:"$DEST/build.log" \
    -p Environment=PATH=/run/current-system/sw/bin:/run/current-system/sw/sbin:/usr/bin:/bin \
    -p OnSuccess=$RESTORE_UNIT \
    -p OnFailure=$RESTORE_UNIT \
    "$BASH_BIN" -c "set -o pipefail; export NIX_CONFIG='experimental-features = nix-command flakes'; mkdir -p $GC_ROOT_DIR; nix build --print-build-logs --keep-failed --out-link $GC_ROOT_DIR/$GC_ROOT_NAME .#chromiumLoong; rc=\$?; echo RESULT=\$rc; exit \$rc"
  # 秒败检测（2026-12-15 加）：单元一旦失败，OnFailure 会触发恢复单元把窗口悄悄收掉
  # （定时器全部重新 active），操作者会误以为窗口还开着。等 3 秒核一次 is-active，
  # 不 active 就明确报错退出（附 journal 末行），提示需重新 open。
  if [ "$DRY_RUN" != 1 ]; then
    sleep "${CHROMIUM_CHECK_WAIT:-3}"
    UNIT_STATE=$(systemctl is-active chromium-build 2>/dev/null || true)
    if [ "$UNIT_STATE" != "active" ]; then
      JLAST=$(journalctl -u chromium-build --no-pager 2>/dev/null | tail -1)
      echo "错误：构建单元未起来（journal 末行：${JLAST:-无}）" >&2
      echo "恢复单元已触发、定时器已恢复——修正后需重新 open" >&2
      exit 1
    fi
  fi
  log "构建单元已启动（chromium-build）；收窗用 close 或等 OnSuccess/OnFailure 自动恢复"
  log "产物 GC 根（构建成功后生成）：$GC_ROOT_DIR/$GC_ROOT_NAME"
}

unit_state() { # 单值状态：inactive/active/…；单元不存在时才输出 not-found
  local st
  st=$(systemctl is-active "$1" 2>/dev/null || true)
  if [ -z "$st" ]; then st=not-found; fi
  echo "$st"
}

# 只认直接启动的 nix 构建进程（comm=nix，命令行精确匹配 nix build .#chromiumLoong）；
# 不匹配外层 bash -c 包装，避免把 shell 当成构建进程。
build_processes() {
  ps -eo pid=,etimes=,comm=,args= 2>/dev/null | awk '
    $3 == "nix" && $0 ~ /(^|[[:space:]])nix[[:space:]]+build[[:space:]]+\.#chromiumLoong([[:space:]]|$)/ {
      print $1, $2
    }
  '
}

ninja_log_path() {
  local p f cg load
  if [ -n "${CHROMIUM_WINDOW_NINJA_LOG:-}" ] && [ -r "$CHROMIUM_WINDOW_NINJA_LOG" ]; then
    printf '%s\n' "$CHROMIUM_WINDOW_NINJA_LOG"
    return 0
  fi
  # 单元方式：ninja 在 chromium-build.service 的 cgroup 里；先由 ControlGroup 找它的 pid。
  load=$(systemctl show chromium-build.service -p LoadState --value 2>/dev/null | head -1 || true)
  if [ -n "$load" ] && [ "$load" != "not-found" ]; then
    cg=$(systemctl show chromium-build.service -p ControlGroup --value 2>/dev/null | head -1 || true)
    if [ -n "$cg" ]; then
      for p in $(cat "$CGROUP_ROOT$cg/cgroup.procs" 2>/dev/null || true); do
        for f in "$PROC_ROOT/$p/cwd/.ninja_log" "$PROC_ROOT/$p/root/build/src/out/Release/.ninja_log"; do
          if [ -r "$f" ]; then
            printf '%s\n' "$f"
            return 0
          fi
        done
      done
    fi
  fi
  # nix 与 ninja 可能在不同挂载命名空间：两种入口都试（root 与 cwd）。
  for p in $(build_processes | awk '{print $1}') \
           $(ps -eo pid=,comm=,args= 2>/dev/null | awk '$2 == "ninja" {print $1}'); do
    for f in "$PROC_ROOT/$p/root/build/src/out/Release/.ninja_log" \
             "$PROC_ROOT/$p/cwd/.ninja_log"; do
      if [ -r "$f" ]; then
        printf '%s\n' "$f"
        return 0
      fi
    done
  done
  return 1
}

status_build_process() {
  local p pid et h m
  p=$(build_processes | head -1)
  if [ -n "$p" ]; then
    read -r pid et <<< "$p"
    if [[ "$et" =~ ^[0-9]+$ ]]; then
      h=$((et / 3600))
      m=$(((et % 3600) / 60))
      log "直跑的构建进程：在（已运行 ${h} 小时 ${m} 分）"
    else
      log "直跑的构建进程：在（已运行时长读不到）"
    fi
  else
    log "直跑的构建进程：不在"
  fi
}

status_progress() {
  local f completed percent
  if ! f=$(ninja_log_path); then
    log "编译进度：读不到进度（非 root 读不到 /proc/<构建进程>/root 时属预期，不代表构建停了）"
    return 0
  fi
  completed=$(awk -F '\t' 'NR > 1 && NF >= 5 && $5 != "" { seen[$5] = 1 } END { print length(seen) }' "$f")
  if [[ ! "$completed" =~ ^[0-9]+$ ]]; then
    log "编译进度：读不到进度（日志格式与预期不符）"
    return 0
  fi
  completed=$(( completed > NINJA_FIRST_ROUND ? completed - NINJA_FIRST_ROUND : 0 ))
  percent=0
  if [ "$NINJA_TOTAL_EDGES" -gt 0 ]; then
    percent=$(( completed * 100 / NINJA_TOTAL_EDGES ))
    [ "$percent" -gt 100 ] && percent=100
  fi
  log "编译进度：按动作哈希分组去重后的边数（减首轮 ${NINJA_FIRST_ROUND}）${completed} / ${NINJA_TOTAL_EDGES} ≈ ${percent}%（近似口径，不是日志行数）"
}

resolve_gc_root_name() {
  local latest
  if [ -n "${CHROMIUM_WINDOW_GC_ROOT_NAME:-}" ]; then
    GC_ROOT_NAME=$CHROMIUM_WINDOW_GC_ROOT_NAME
    return 0
  fi
  if [ -s "$GC_ROOT_NAME_FILE" ]; then
    GC_ROOT_NAME=$(head -1 "$GC_ROOT_NAME_FILE")
    return 0
  fi
  latest=$(ls -1dt "$GC_ROOT_DIR"/chromium-window-build-* 2>/dev/null | head -1 || true)
  if [ -n "$latest" ]; then
    GC_ROOT_NAME=$(basename "$latest")
  fi
}

result_link_path() {
  local f
  for f in "$DEST/result" "$DEST/nixos/packages/chromium/result" "$GC_ROOT_DIR/$GC_ROOT_NAME"; do
    if [ -e "$f" ] || [ -L "$f" ]; then
      printf '%s\n' "$f"
      return 0
    fi
  done
  return 1
}

status_result() {
  local info load active result code tail failure marker marker_success=0 marker_failure=0 rlink
  info=$(systemctl show chromium-build.service -p LoadState -p ActiveState -p Result -p ExecMainStatus 2>/dev/null || true)
  load=$(printf '%s\n' "$info" | awk -F= '$1 == "LoadState" { print $2; exit }')
  active=$(printf '%s\n' "$info" | awk -F= '$1 == "ActiveState" { print $2; exit }')
  result=$(printf '%s\n' "$info" | awk -F= '$1 == "Result" { print $2; exit }')
  code=$(printf '%s\n' "$info" | awk -F= '$1 == "ExecMainStatus" { print $2; exit }')
  if [ -n "$load" ] && [ "$load" != "not-found" ]; then
    case "${active:-}" in
      active|activating|reloading)
        log "结果：进行中（构建单元 ${active}）" ;;
      *)
        if [ "$result" = "success" ] && [ "${code:-1}" = "0" ]; then
          log "结果：成功（单元方式：Result=success，ExecMainStatus=0）"
        else
          log "结果：失败（单元方式：Result=${result:-未知}，ExecMainStatus=${code:-未知}）"
        fi ;;
    esac
    return 0
  fi
  if [ -n "$(build_processes)" ]; then
    log "结果：进行中（直跑的构建进程在）"
    return 0
  fi
  tail=$(tail -n 300 "$DEST/build.log" 2>/dev/null || true)
  failure=$(printf '%s\n' "$tail" | grep -E 'error: Cannot build|builder failed with exit code|ninja: build stopped' | tail -1 || true)
  marker=$(printf '%s\n' "$tail" | awk -F= '/^RESULT=/ { v=$0; sub(/^RESULT=/, "", v) } END { print v }')
  case "${marker:-}" in
    0|success|ok|OK|true|done) marker_success=1 ;;
    '' ) ;;
    *) marker_failure=1 ;;
  esac
  if [ -n "$failure" ]; then
    log "结果：失败（直跑日志：${failure}）"
  elif [ "$marker_failure" = 1 ]; then
    log "结果：失败（RESULT=${marker}）"
  elif rlink=$(result_link_path) || [ "$marker_success" = 1 ]; then
    log "结果：成功（直跑：result 链接 ${rlink:-未见}，RESULT=${marker:-未见}）"
  else
    log "结果：未知（无单元结果；build.log 末尾无 Nix error/ninja failed，result 链接也不在位）"
  fi
}

cmd_status() {
  resolve_gc_root_name
  log "5 支定时器状态："
  for t in "${TIMERS[@]}"; do echo "  $t: $(unit_state "$t")"; done
  log "构建单元: $(unit_state chromium-build.service)"
  status_build_process
  log "口径：单元方式看构建单元行，直跑方式看直跑行，结论以「结果」行为准；构建单元 inactive 不代表构建没在跑；直跑行按命令行 nix build .#chromiumLoong 匹配。"
  status_result
  log "结果口径：单元方式读 systemctl show 的 Result/ExecMainStatus；直跑方式读 build.log 的 Nix error/ninja FAILED 与 result 链接，RESULT= 由 start 自己写、可信，不采信可能来自管道的 BUILD_EXIT=。"
  status_progress
  log "恢复单元: $(unit_state $RESTORE_UNIT)"
  log "兜底定时器: $(unit_state chromium-restore-fallback.timer)"
  if [ -e "$GC_ROOT_DIR/$GC_ROOT_NAME" ]; then
    log "产物 GC 根: 在位 → $(readlink "$GC_ROOT_DIR/$GC_ROOT_NAME" 2>/dev/null || echo "?")"
  else
    log "产物 GC 根: 不在位（构建未成功或已清理）"
  fi
  if [ -f "$DEST/build.log" ]; then
    log "日志末 20 行："; tail -20 "$DEST/build.log"
    if [ -f "$RUN_DIR/window-opened" ]; then
      local oe
      oe=$(cat "$RUN_DIR/window-opened" 2>/dev/null || echo 0)
      log "已用时长：$(( ($(date +%s) - oe) / 3600 )) 小时"
    else
      log "已用时长：未知"
    fi
  else
    log "日志尚不存在（$DEST/build.log）"
  fi
}

timer_next_count() {
  local out c=0 t
  out=$(ro systemctl list-timers --all --no-legend 2>/dev/null || true)
  for t in "${TIMERS[@]}"; do
    if printf '%s\n' "$out" | awk -v u="$t" 'index($0, u) > 0 && $1 != "-" {found=1} END {exit !found}'; then c=$((c+1)); fi
  done
  echo "$c"
}

list_window_artifacts() {
  local f found=0 units
  echo "  /run 单元与标记文件："
  for f in "$RUN_DIR/chromium-build.service" "$RUN_DIR"/chromium-restore-timers.* \
           "$RUN_DIR/chromium-restore-fallback.timer" "$RUN_DIR/chromium-restore-fallback.service" \
           "$RUN_DIR/window-opened" "$GC_ROOT_NAME_FILE"; do
    if [ -e "$f" ] || [ -L "$f" ]; then
      echo "    $f"
      found=1
    fi
  done
  [ "$found" = 1 ] || echo "    （无）"
  echo "  transient 单元："
  units=$(ro systemctl list-units --all --no-legend 2>/dev/null | awk '$1 ~ /^(chromium-build|chromium-restore-timers|chromium-restore-fallback)\./ { print $1 " [" $3 "]" }' || true)
  if [ -n "$units" ]; then
    printf '%s\n' "$units" | sed 's/^/    /'
  else
    echo "    （无）"
  fi
}

cmd_close() {
  resolve_gc_root_name
  for t in "${TIMERS[@]}"; do run systemctl start "$t"; done
  log "核对：仍有下次触发的相关定时器 $(timer_next_count) 个（应为 5）"
  # 兜底是 systemd-run 建的瞬态 timer（不在 /run 文件里），提前收窗也要停掉
  if ro systemctl list-units chromium-restore-fallback.timer --no-legend 2>/dev/null | grep -q .; then
    run systemctl stop chromium-restore-fallback.timer
  fi
  # 启动失败留下的 chromium-build.service 等也要清掉，否则下次 open 会看到残留单元。
  run systemctl stop chromium-build.service 2>/dev/null || true
  log "清理前："
  list_window_artifacts
  run rm -f "$RUN_DIR/chromium-build.service" "$RESTORE_SH" "$RESTORE_UNIT_FILE" \
    "$RUN_DIR"/chromium-restore-timers.* "$FALLBACK_TIMER" "$FALLBACK_SERVICE" \
    "$RUN_DIR"/chromium-restore-fallback.* "$RUN_DIR/window-opened" "$GC_ROOT_NAME_FILE"
  run systemctl daemon-reload
  log "清理后："
  list_window_artifacts
  log "收窗完成（幂等：重复执行无害）"
  local has_gc=0 has_result=0 rlink=""
  if [ -e "$GC_ROOT_DIR/$GC_ROOT_NAME" ] || [ -L "$GC_ROOT_DIR/$GC_ROOT_NAME" ]; then has_gc=1; fi
  if rlink=$(result_link_path); then has_result=1; fi
  if [ "$has_gc" = 1 ] && [ "$has_result" = 1 ]; then
    log "收口结果：成功（GC 根与 result 在位）"
    log "产物 GC 根保留中（发布到缓存前必须保住 40 小时的成果，本脚本不删它）：$GC_ROOT_DIR/$GC_ROOT_NAME"
    log "发布完成后的清理命令：rm $GC_ROOT_DIR/$GC_ROOT_NAME —— 先确认已签名发布到缓存再清理"
  elif [ "$has_gc" = 0 ] && [ "$has_result" = 0 ]; then
    log "收口结果：失败（GC 根与 result 均不在位）"
    log "构建失败，无产物；若用了 --keep-failed，保留树的路径见 Nix 日志"
  else
    log "收口结果：未知（GC 根=$has_gc，result=$has_result；请查看日志）"
  fi
}

usage() {
  cat <<U
用法：build-window.sh <open|start|status|close> [参数] [--dry-run]
  open [--repo <默认 /srv/loongarch64nix-src>] --dest /srv/chromium-build --commit <提交> [--fallback-at "YYYY-MM-DD HH:MM"]
U
  exit "${1:-0}"
}

CMD=
while [ $# -gt 0 ]; do
  case "$1" in
    open|start|status|close) CMD=$1; shift ;;
    --dry-run) DRY_RUN=1; shift ;;
    --repo) REPO=$2; shift 2 ;;
    --dest) DEST=$2; shift 2 ;;
    --commit) COMMIT=$2; shift 2 ;;
    --fallback-at) FALLBACK_AT=$2; shift 2 ;;
    -h|--help) usage 0 ;;
    *) usage 1 ;;
  esac
done
[ -n "$CMD" ] || usage 1
case "$CMD" in
  open) cmd_open ;;
  start) cmd_start ;;
  status) cmd_status ;;
  close) cmd_close ;;
esac
