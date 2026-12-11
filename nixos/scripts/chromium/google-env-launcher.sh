#!/usr/bin/env bash
# 「撤回带凭证版之后，自己机器上怎么继续用 Google 登录」的参考启动器：
# 用不带凭证的 chromium（公开缓存里那种），在启动时把凭证放进环境变量，由 Chromium 在运行时读取。
#
# 依据：Chromium（非 Chrome 品牌）在运行时按 GOOGLE_API_KEY / GOOGLE_DEFAULT_CLIENT_ID / GOOGLE_DEFAULT_CLIENT_SECRET
# 三个环境变量覆盖编译期内置值（chromium 源码 google_apis/api_key_cache.cc：allow_override_via_environment =
# !GOOGLE_CHROME_BRANDING）。本仓库的 chromium 是 Chromium 品牌，适用。
#
# 与编译进二进制相比的好处：二进制可以公开发行，凭证只留在自己的磁盘上（0600 文件）。
# 代价：凭证文件必须归启动它的用户可读；环境变量对同一用户的其它进程可见（与把凭证写进配置文件同级）。
#
# 用法：
#   bash google-env-launcher.sh <chromium 可执行文件> [参数…]        # 默认演练：只打印会设置哪些变量（长度）和最终命令
#   bash google-env-launcher.sh --run <chromium 可执行文件> [参数…]  # 真正启动
# 环境变量：CREDS_FILE（默认 ~/.config/chromium/google-api.json；JSON 里至少有 client_id、client_secret，api_key 可选——
#           没有就不设 GOOGLE_API_KEY，沿用构建里自带的那个）
set -euo pipefail

CREDS_FILE=${CREDS_FILE:-$HOME/.config/chromium/google-api.json}
RUN=0
[ "${1:-}" = --run ] && { RUN=1; shift; }
[ $# -ge 1 ] || { echo "用法：$0 [--run] <chromium 可执行文件> [参数…]" >&2; exit 2; }
BIN="$1"; shift
[ -x "$BIN" ] || { echo "[launcher] 找不到可执行文件：$BIN" >&2; exit 2; }
[ -r "$CREDS_FILE" ] || { echo "[launcher] 读不到凭证文件 $CREDS_FILE（应为 0600、归当前用户）" >&2; exit 2; }
perms=$(stat -c %a "$CREDS_FILE")
[ "$perms" = 600 ] || echo "[launcher] 提醒：凭证文件权限是 $perms，建议 0600" >&2

# 读三个字段（值只进变量，不打印）；优先 python3，其次 node
if command -v python3 >/dev/null 2>&1; then
  getf() { python3 -c 'import json,sys;v=json.load(open(sys.argv[1])).get(sys.argv[2]);print("" if v is None else v)' "$CREDS_FILE" "$1"; }
elif command -v node >/dev/null 2>&1; then
  getf() { node -e 'const j=require(process.argv[1]);const v=j[process.argv[2]];process.stdout.write(v==null?"":String(v))' "$CREDS_FILE" "$1"; }
else
  echo "[launcher] 需要 python3 或 node 来读 JSON" >&2; exit 2
fi
CLIENT_ID="$(getf client_id)"; CLIENT_SECRET="$(getf client_secret)"; API_KEY="$(getf api_key)"
[ -n "$CLIENT_ID" ] && [ -n "$CLIENT_SECRET" ] || { echo "[launcher] 凭证文件缺少 client_id 或 client_secret" >&2; exit 2; }

echo "[launcher] 凭证文件：$CREDS_FILE"
echo "[launcher] 将设置：GOOGLE_DEFAULT_CLIENT_ID（${#CLIENT_ID} 字符）  GOOGLE_DEFAULT_CLIENT_SECRET（${#CLIENT_SECRET} 字符）$([ -n "$API_KEY" ] && echo "  GOOGLE_API_KEY（${#API_KEY} 字符）" || echo "  GOOGLE_API_KEY 不设（沿用构建内置）")"
echo "[launcher] 命令：$BIN $*"
[ $RUN -eq 1 ] || { echo "[launcher] (演练) 未启动；要启动请加 --run"; exit 0; }

export GOOGLE_DEFAULT_CLIENT_ID="$CLIENT_ID" GOOGLE_DEFAULT_CLIENT_SECRET="$CLIENT_SECRET"
[ -n "$API_KEY" ] && export GOOGLE_API_KEY="$API_KEY"
exec "$BIN" "$@"
