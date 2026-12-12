# align_src [SRC] —— 把源码树对齐到 origin/main（publish 与 update 共用）。
# 做法：fetch origin main → 确认远端已包含笔记本模块 → reset --hard origin/main。
# 失败（网络/远端缺模块）→ 输出原因并返回 1（调用方决定跳过与告警）。
align_src() {
  local SRC="${1:-/srv/loongarch64nix-src}"
  # 首次引导（publish 原有行为，本周恢复）：目录不存在或不是 git 仓库 → 先克隆。
  if [ ! -d "$SRC/.git" ]; then
    echo "[$(date -u +%FT%TZ)] $SRC 不是 git 仓库，先做浅克隆引导"
    # 克隆地址：第二个参数优先；默认 REPO_URL（与 publish.sh 的 REPO 一致，可环境覆盖）。
    local repo_url="${2:-${REPO_URL:-}}"
    [ -n "$repo_url" ] || { echo "[$(date -u +%FT%TZ)] 未提供克隆地址（REPO_URL）"; return 1; }
    git clone --depth 1 -b main "$repo_url" "$SRC" || {
      echo "[$(date -u +%FT%TZ)] 克隆引导失败，中止对齐"
      return 1
    }
  fi
  git -C "$SRC" fetch -q origin main || {
    echo "[$(date -u +%FT%TZ)] fetch origin main 失败（网络或远端不可用），中止对齐"
    return 1
  }
  local f
  for f in nixos/modules/laptop.nix nixos/modules/cache-node.nix; do
    git -C "$SRC" cat-file -e "origin/main:$f" 2>/dev/null || {
      echo "[$(date -u +%FT%TZ)] 远端 main 还没有 $f（公开仓库更新有延迟），中止对齐"
      return 1
    }
  done
  git -C "$SRC" reset -q --hard origin/main || {
    echo "[$(date -u +%FT%TZ)] reset --hard origin/main 失败，中止对齐"
    return 1
  }
  echo "[$(date -u +%FT%TZ)] 源码树已对齐 origin/main"
}

# update_precheck SRC DEPLOY_TREE —— 每周自动切换的前置检查。
# 步骤：① 对齐源码树（失败→告警并返回 1）；② 部署树领先保护（部署树包含 /srv 树没有
#       的提交→说明当天有更新的手工切换链，告警跳过返回 1）；③ 构建单元在跑→拒绝（返回 1）。
# 返回 0=可以继续构建与切换；返回 1=已告警、跳过（调用方直接退出，不要再走 OnFailure）。
update_precheck() {
  local SRC="${1:-/srv/loongarch64nix-src}"
  local DEPLOY_TREE="${2:-/root/nixos}"
  local msg=""

  if ! align_src "$SRC"; then
    msg="每周自动切换：源码树对齐 origin/main 失败（网络或远端缺模块），本周已跳过"
    echo "[$(date -u +%FT%TZ)] $msg"
    "${UNSTABLE_NOTIFY:?UNSTABLE_NOTIFY 未设置}" --stage service --pkg loongarch64nix-update --error "$msg"
    date -u +%FT%TZ > /tmp/loongarch64nix-update-skip-notice 2>/dev/null || true
    return 1
  fi

  if [ ! -d "$DEPLOY_TREE/.git" ]; then
    msg="每周自动切换：部署树不可读（$DEPLOY_TREE），无法做领先保护，本周已跳过"
    echo "[$(date -u +%FT%TZ)] $msg"
    "${UNSTABLE_NOTIFY:?}" --stage service --pkg loongarch64nix-update --error "$msg"
    date -u +%FT%TZ > /tmp/loongarch64nix-update-skip-notice 2>/dev/null || true
    return 1
  fi

  local src_head deploy_head
  src_head=$(git -C "$SRC" rev-parse HEAD)
  deploy_head=$(git -C "$DEPLOY_TREE" rev-parse HEAD)
  if [ "$src_head" != "$deploy_head" ] && git -C "$DEPLOY_TREE" merge-base --is-ancestor "$src_head" "$deploy_head" 2>/dev/null; then
    msg="每周自动切换：部署树领先于源码树（当天已有更新的手工切换链），本周跳过自动切换"
    echo "[$(date -u +%FT%TZ)] $msg"
    "${UNSTABLE_NOTIFY:?}" --stage service --pkg loongarch64nix-update --error "$msg"
    date -u +%FT%TZ > /tmp/loongarch64nix-update-skip-notice 2>/dev/null || true
    return 1
  fi

  local u st
  for u in loongarch64nix-unstable-build.service \
           loongarch64nix-unstable-build-cont1.service \
           loongarch64nix-unstable-build-cont2.service \
           loongarch64nix-unstable-build-heavy.service; do
    st=$(systemctl is-active "$u" 2>/dev/null || true)
    if [ "$st" = "active" ] || [ "$st" = "activating" ]; then
      msg="每周自动切换：构建单元仍在运行（$u=$st），拒绝自动切换；请改到构建结束后手动切换"
      echo "[$(date -u +%FT%TZ)] $msg"
      "${UNSTABLE_NOTIFY:?}" --stage service --pkg loongarch64nix-update --error "$msg"
      return 1
    fi
  done

  echo "[$(date -u +%FT%TZ)] 前置检查通过：源码树已对齐、部署树未领先、构建未在跑"
  return 0
}
