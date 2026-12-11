#!/usr/bin/env bash
# 内核新版本检查（#96）：取 kernel.org 最新稳定版号，与配方里钉的版本比对；有新版就醒目提示。
# 只检查、只提示——不下载源码、不改配方、不升级、不往任何地方写文件。
#
# 为什么要它：配方里版本号和源码包哈希各写一处（nixos/packages/linux-kernel-org/default.nix），
# kernel.org 的稳定版大约每周一版；之前没有人、也没有脚本会发现新版出来了。
#
# 用法：
#   check-kernel-update.sh                       # 查 kernel.org，和仓库里的配方比
#   check-kernel-update.sh --releases 文件或网址 # 换一份数据（测试或离线时用）
#   check-kernel-update.sh --recipe 配方文件      # 换一份配方
#   check-kernel-update.sh --json                # 机器可读的一行 JSON（巡检用）；退出码与人读输出相同
#   其它选项：--proxy 网址（直连失败后再走这个代理）--retries 次数（默认 3）
#   环境变量 KERNEL_RECIPE / KERNEL_RELEASES / KERNEL_UPDATE_PROXY / KERNEL_UPDATE_RETRIES 与上面的选项等价；
#   KERNEL_CHECK_NO_JQ=1 强制不用 jq（自测夹具用它把两条解析路径都走到）。
#
# 退出码：0 已是最新；10 同系列出了新的补丁版；11 上游进入了新的系列；20 取不到数据（不是「没有新版」）；2 用法或配方有问题。
set -uo pipefail

RECIPE="${KERNEL_RECIPE:-}"
REL="${KERNEL_RELEASES:-https://www.kernel.org/releases.json}"
PROXY="${KERNEL_UPDATE_PROXY:-}"
RETRIES="${KERNEL_UPDATE_RETRIES:-3}"
JSON=0
usage() { sed -n '2,18p' "$0" | sed 's/^# \{0,1\}//'; }
while [ $# -gt 0 ]; do
  case "$1" in
    --recipe) RECIPE="${2:?--recipe 需要文件路径}"; shift 2;;
    --releases) REL="${2:?--releases 需要文件路径或网址}"; shift 2;;
    --proxy) PROXY="${2:?--proxy 需要网址}"; shift 2;;
    --retries) RETRIES="${2:?--retries 需要次数}"; shift 2;;
    --json) JSON=1; shift;;
    -h|--help) usage; exit 0;;
    *) echo "不认识的参数：$1（用 --help 看用法）" >&2; exit 2;;
  esac
done

emit() { [ "$JSON" = 1 ] || printf '%s\n' "$*"; }
json_str() { printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' | tr '\n\t\r' '   '; }   # 放进 JSON 字符串前只转义引号、反斜杠和换行（不要按「可打印字符」过滤，中文会被弄坏）
fail() { emit "✗ $*"; if [ "$JSON" = 1 ]; then printf '{"status":"error","detail":"%s"}\n' "$(json_str "$*")"; fi; exit 2; }

[ -n "$RECIPE" ] || RECIPE="$(cd "$(dirname "$0")/../../packages/linux-kernel-org" 2>/dev/null && pwd)/default.nix"
[ -f "$RECIPE" ] || fail "找不到内核配方：$RECIPE（可用 --recipe 指定）"
recipe_line="$(grep -nE '^[[:space:]]*version[[:space:]]*=[[:space:]]*"[0-9]+\.[0-9]+\.[0-9]+"' "$RECIPE" | head -n 1)" \
  || fail "配方里找不到 version = \"x.y.z\" 这一行：$RECIPE"
recipe="$(printf '%s' "$recipe_line" | sed -E 's/^[0-9]+:[[:space:]]*version[[:space:]]*=[[:space:]]*"([^"]+)".*/\1/')"
recipe_lineno="$(printf '%s' "$recipe_line" | cut -d: -f1)"
case "$recipe" in
  *[!0-9.]*) fail "从配方里读出的版本号不对：$recipe";;
esac

# ---- 取数据：文件直接读；网址先直连，失败再走代理；整轮最多试 RETRIES 次 ----
FETCH_ERR=""; FETCH_TRIES=0
fetch() {
  case "$REL" in
    *://*) ;;                                             # 网址：往下走联网取
    *) [ -f "$REL" ] || { FETCH_ERR="文件不存在：$REL"; return 1; }   # 本地路径：不存在就直说，不联网重试
       cat "$REL"; return 0;;
  esac
  local proxies=() px out try
  proxies=(""); [ -n "$PROXY" ] && proxies+=("$PROXY")
  for try in $(seq 1 "$RETRIES"); do
    for px in "${proxies[@]}"; do
      FETCH_TRIES=$((FETCH_TRIES+1))
      if command -v curl >/dev/null 2>&1; then
        if out="$(curl -fsSL -m 25 ${px:+-x "$px"} "$REL" 2>&1)"; then printf '%s' "$out"; return 0; fi
        FETCH_ERR="curl $([ -n "$px" ] && echo "（经代理 $px）")：$(printf '%s' "$out" | tail -n 1 | cut -c1-160)"
      elif command -v python3 >/dev/null 2>&1; then
        if out="$(python3 - "$REL" "$px" <<'PY' 2>&1
import sys, urllib.request
url, proxy = sys.argv[1], sys.argv[2]
handlers = [urllib.request.ProxyHandler({"http": proxy, "https": proxy})] if proxy else []
opener = urllib.request.build_opener(*handlers)
print(opener.open(url, timeout=25).read().decode())
PY
        )"; then printf '%s' "$out"; return 0; fi
        FETCH_ERR="python3：$(printf '%s' "$out" | tail -n 1 | cut -c1-160)"
      else
        FETCH_ERR="找不到 curl 或 python3，没法取数据"; return 1
      fi
    done
    [ "$try" -lt "$RETRIES" ] && sleep 3
  done
  [ -n "$FETCH_ERR" ] || FETCH_ERR="原因不明（既没有取到数据，也没有留下错误信息）"
  return 1
}

unknown() {  # unknown <原因>：取不到数据——必须明确说「取不到」，不能说成「没有新版」
  emit "!! 取不到 kernel.org 的版本数据（试了 $FETCH_TRIES 次）：$1"
  emit "   这不是「没有新版」。常见原因是网络或域名解析超时；稍后重跑：$0${PROXY:+ --proxy $PROXY}"
  if [ "$JSON" = 1 ]; then
    printf '{"status":"unknown","recipe":"%s","latest_stable":null,"same_series_latest":null,"detail":"%s"}\n' "$recipe" \
      "$(json_str "$(printf '取不到 kernel.org 的版本数据（试了 %s 次）：%s' "$FETCH_TRIES" "$1")")"
  fi
  exit 20
}

# fetch 的返回值、重试次数、最后一次的错误要一起带回来：它如果在 $(…) 里跑就是子壳，外面的变量拿不到。
# 所以让它在同一个壳里把数据和一行状态标记一起打出来，再在这里拆开；不写临时文件。
_fetched="$(fetch; printf '\n@@K96@@rc=%s @@K96@@tries=%s @@K96@@err=%s\n' "$?" "$FETCH_TRIES" "$FETCH_ERR")" || true
_meta="${_fetched##*$'\n'}"; raw="${_fetched%$'\n'*}"
_frc="${_meta#*@@K96@@rc=}"; FETCH_RC="${_frc%% *}"
_tries="${_meta#*@@K96@@tries=}"; FETCH_TRIES="${_tries%% *}"
FETCH_ERR="${_meta#*@@K96@@err=}"
[ "$FETCH_RC" = 0 ] || unknown "$FETCH_ERR"
[ -n "$raw" ] || unknown "取回来的是空内容"

# ---- 解析：有 jq 用 jq，没有就用 sed/grep（台式机上没有 python3，巡检单元里也不一定有 jq）----
flat="$(printf '%s' "$raw" | tr -d '\n')"
have_jq=0; [ "${KERNEL_CHECK_NO_JQ:-}" != 1 ] && command -v jq >/dev/null 2>&1 && have_jq=1
if [ "$have_jq" = 1 ]; then
  latest="$(printf '%s' "$raw" | jq -r '.latest_stable.version // empty' 2>/dev/null)"
  released="$(printf '%s' "$raw" | jq -r '[.releases[] | select(.moniker=="stable") | .released.isodate][0] // empty' 2>/dev/null)"
else
  latest="$(printf '%s' "$flat" | sed -nE 's/.*"latest_stable"[^}]*"version"[[:space:]]*:[[:space:]]*"([^"]+)".*/\1/p')"
  released="$(printf '%s' "$flat" | sed -nE 's/.*"moniker"[[:space:]]*:[[:space:]]*"stable"[^}]*"isodate"[[:space:]]*:[[:space:]]*"([^"]+)".*/\1/p')"
fi
case "$latest" in
  [0-9]*.[0-9]*.[0-9]*) ;;
  *) unknown "数据里认不出最新稳定版的版本号（读到的是「$latest」）；数据开头：$(printf '%s' "$raw" | head -c 120 | tr -c '[:print:]' ' ')";;
esac
[ -n "$latest" ] || unknown "数据里没有 latest_stable.version；数据开头：$(printf '%s' "$raw" | head -c 120 | tr -c '[:print:]' ' ')"

series="${recipe%.*}"                      # 7.3.8 → 7.3
same="$(printf '%s' "$flat" | grep -oE "\"version\"[[:space:]]*:[[:space:]]*\"$series\.[0-9]+\"" \
        | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | sort -V | tail -n 1)"
[ -n "$same" ] || same="$recipe"           # 数据里没单列本系列时，就以配方版本为准

newer() { [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | tail -n 1)" = "$1" ] && [ "$1" != "$2" ]; }   # newer A B：A 是否比 B 新

if [ "$latest" = "$recipe" ]; then
  status=ok; verdict="已是最新：配方里的 $recipe 就是 kernel.org 的最新稳定版。"
elif newer "$latest" "$recipe"; then
  if [ "${latest%.*}" = "$series" ]; then
    status=new-patch
    verdict="有新版可用：同系列出了新的补丁版 $latest（配方还钉在 $recipe）。补丁版风险小，按 docs/19-kernel.md「内核升级操作清单」走。"
  else
    status=new-series
    verdict="上游进入了新的系列 $latest（配方钉在 $recipe）。换系列要重新过一遍补丁适配和启动验证，按 docs/19-kernel.md「内核升级操作清单」走。"
    newer "$same" "$recipe" && verdict="$verdict 另外，本系列也出了补丁版 $same，可以先升它。"
  fi
else
  status=ok; verdict="配方里的 $recipe 不低于 kernel.org 的最新稳定版 $latest，不用动。"
fi

if [ "$JSON" = 1 ]; then
  printf '{"status":"%s","recipe":"%s","recipe_file":"%s","recipe_line":%s,"latest_stable":"%s","latest_released":"%s","same_series_latest":"%s","checked_at":"%s","detail":"%s"}\n' \
    "$status" "$recipe" "$RECIPE" "$recipe_lineno" "$latest" "${released:-}" "$same" "$(date '+%Y-%m-%dT%H:%M:%S%z')" \
    "$(json_str "$verdict")"
  case "$status" in ok) exit 0;; new-patch) exit 10;; new-series) exit 11;; esac   # JSON 输出时退出码与人读输出一致，调用方只看退出码就行
fi
emit "配方里的版本：$recipe（$RECIPE 第 $recipe_lineno 行）"
emit "kernel.org 最新稳定版：$latest${released:+（$released 发布）}"
emit "同系列（$series.y）最新补丁版：$same"
case "$status" in
  ok)         emit "结论：$verdict"; exit 0;;
  new-patch)  emit "!! 结论：$verdict"; exit 10;;
  new-series) emit "!! 结论：$verdict"; exit 11;;
esac
