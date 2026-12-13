#!/usr/bin/env bash
# verify-sandbox.sh —— Chromium 沙箱验证（只读、可重复；构建机上以 root 运行）。
# 用途：重编完成后的关键验收一步——「非 root、headless、不带 --no-sandbox」一条命令判定；
#       以后每次 Chromium 版本更新复用。
# 用法：
#   verify-sandbox.sh <包装层产物商店路径> [沙箱助手路径] [超时秒，默认 120]
#   环境变量：VERIFY_BUILD_USER（默认 nixbld1）、VERIFY_RUNUSER/VERIFY_TIMEOUT_CMD（测试替身用）
# 流程：核对产物 → 临时 setuid 助手副本（trap 清理）→ runuser 构建用户跑 headless dump-dom
#       （不带 --no-sandbox）→ 判定 → 对照组带 --no-sandbox（应 PASS）。
# 只读：不构建、不改商店/配置/定时器；所有临时文件用完即删。
set -Eeuo pipefail

PRODUCT="${1:?用法：verify-sandbox.sh <包装层产物商店路径> [沙箱助手路径] [超时秒]}"
HELPER_SRC="${2:-}"
TIMEOUT="${3:-120}"
BUILD_USER="${VERIFY_BUILD_USER:-nixbld1}"
RUNUSER_BIN="${VERIFY_RUNUSER:-$(command -v runuser || true)}"
TIMEOUT_BIN="${VERIFY_TIMEOUT_CMD:-$(command -v timeout || true)}"

log() { echo "[verify-sandbox] $*"; }
die() { echo "[verify-sandbox] FAIL：$*" >&2; exit 1; }

[ -n "$RUNUSER_BIN" ] || die "找不到 runuser（可用 VERIFY_RUNUSER 指定）"
[ -n "$TIMEOUT_BIN" ] || die "找不到 timeout（可用 VERIFY_TIMEOUT_CMD 指定）"
[ -d "$PRODUCT" ] || die "产物目录不存在：$PRODUCT"
[ -x "$PRODUCT/bin/chromium" ] || die "产物缺 bin/chromium：$PRODUCT"

if [ -z "$HELPER_SRC" ]; then
  # makeWrapper 的输出里有 `--set CHROME_DEVEL_SANDBOX <路径>` 或 `CHROME_DEVEL_SANDBOX=<路径>`
  HELPER_SRC=$(sed -n -E "s/.*CHROME_DEVEL_SANDBOX[= ]+['\"]?([^'\"]*)['\"]?[[:space:]]*.*/\\1/p" \
    "$PRODUCT/bin/chromium" 2>/dev/null | head -1 | sed -E "s/^['\"]+|['\"]+$//g" || true)
fi
if [ -z "$HELPER_SRC" ]; then
  HELPER_SRC=$(find "$(dirname "$PRODUCT")" -maxdepth 3 -name '__chromium-suid-sandbox' -path '*-sandbox/bin/*' 2>/dev/null | head -1 || true)
fi
[ -n "$HELPER_SRC" ] || die "包装脚本里没找到 CHROME_DEVEL_SANDBOX，也未以参数提供助手路径"
[ -f "$HELPER_SRC" ] || die "沙箱助手不存在：$HELPER_SRC"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/verify-sandbox.XXXXXX")"
cleanup() { rm -rf "$WORK"; }
trap cleanup EXIT INT TERM
chmod 755 "$WORK"   # 让非 root 构建用户能进入下面的 HOME/TMPDIR
HELPER="$WORK/__chromium-suid-sandbox"
cp "$HELPER_SRC" "$HELPER"
chmod 4755 "$HELPER"   # 商店副本没有 setuid 位；临时副本补上（用完即删）
HOME_DIR="$WORK/home"; TMP_DIR="$WORK/tmp"
mkdir -p "$HOME_DIR" "$TMP_DIR"
chown -R "$BUILD_USER" "$HOME_DIR" "$TMP_DIR" 2>/dev/null || true
chmod 700 "$HOME_DIR" "$TMP_DIR"

run_probe() { # $1 = 附加参数（空或 --no-sandbox）
  local extra="${1:-}"
  "$RUNUSER_BIN" -u "$BUILD_USER" -- env -i \
    HOME="$HOME_DIR" TMPDIR="$TMP_DIR" \
    CHROME_DEVEL_SANDBOX="$HELPER" \
    PATH=/run/current-system/sw/bin:/usr/bin:/bin \
    "$TIMEOUT_BIN" "$TIMEOUT" \
    "$PRODUCT/bin/chromium" --headless=new --disable-gpu \
      --dump-dom about:blank $extra \
    >"$WORK/stdout.txt" 2>"$WORK/stderr.txt"
}

check_pass() { # $1=标签 $2=rc
  local label="$1" rc="$2"
  if [ "$rc" -eq 0 ] && [ -s "$WORK/stdout.txt" ] \
     && ! grep -qE "seccomp-bpf failure|SIGSYS|Trap" "$WORK/stderr.txt"; then
    log "$label：PASS（退出 0、stdout 非空、无 seccomp 错误）"
    return 0
  fi
  log "$label：FAIL——退出码 $rc"
  [ -s "$WORK/stderr.txt" ] && { log "stderr 尾部："; tail -5 "$WORK/stderr.txt" | sed 's/^/  /'; }
  grep -E "seccomp-bpf failure|SIGSYS|Trap" "$WORK/stderr.txt" | head -3 | sed 's/^/  /' || true
  return 1
}

log "主验：非 root（$BUILD_USER）、headless、不带 --no-sandbox"
set +e; run_probe ""; rc=$?; set -e
main_ok=0; check_pass "主验" "$rc" && main_ok=1

log "对照组：同命令带 --no-sandbox（应 PASS，证明环境本身可用）"
set +e; run_probe "--no-sandbox"; rc=$?; set -e
ctrl_ok=0; check_pass "对照" "$rc" && ctrl_ok=1

if [ "$main_ok" = 1 ] && [ "$ctrl_ok" = 1 ]; then
  log "总结论：PASS——沙箱可用（非 root、不带 --no-sandbox 正常运行；临时助手副本已清理）"
  exit 0
else
  log "总结论：FAIL——主验=$([ $main_ok = 1 ] && echo PASS || echo FAIL) 对照=$([ $ctrl_ok = 1 ] && echo PASS || echo FAIL)"
  exit 1
fi
