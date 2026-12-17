#!/usr/bin/env bash
# readiness-check.sh —— 周更前的只读就绪巡检。
# 不构建、不切换、不改仓库/台式机；只读 git/nix/curl/ssh。
# 用法：
#   readiness-check.sh [--release-tree DIR] [--cache-url URL] [--jobs N]
#                      [--desktop-host HOST | --ssh-host HOST]
#                      [--paths-file FILE | --toplevel PATH] [--identity FILE] [--help]
set -uo pipefail

RELEASE_TREE=${READINESS_RELEASE_TREE:-/srv/loongarch64nix-src}
CACHE_URL_OVERRIDE=""
JOBS=32
DESKTOP_HOST=""
PATHS_FILE=""
TOPLEVEL=""
DESKTOP_IDENTITY=${READINESS_DESKTOP_IDENTITY:-/root/identity/desktop-identity.json}
TIMEOUT=${READINESS_TIMEOUT:-30}
MIN_NIX_FREE_GIB=${READINESS_MIN_NIX_FREE_GIB:-1}
MIN_BOOT_FREE_MIB=${READINESS_MIN_BOOT_FREE_MIB:-100}

usage() {
  sed -n '2,9p' "$0" | sed 's/^# \{0,1\}//'
  cat <<'EOF'
  退出码：0 全部通过；1 有检查失败；2 缓存不可达或查询失败。
  --cache-url 不写时从发布树 nixos/modules/nix.nix 的 extra-substituters 中读以 /cache 结尾的稳定缓存。
  --paths-file 与 --toplevel 供离线/自测使用；正常巡检不传，直接从发布树求值闭包。
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --release-tree) RELEASE_TREE="${2:?--release-tree 需要值}"; shift 2 ;;
    --cache-url) CACHE_URL_OVERRIDE="${2:?--cache-url 需要值}"; shift 2 ;;
    --jobs) JOBS="${2:?--jobs 需要值}"; shift 2 ;;
    --desktop-host|--ssh-host) DESKTOP_HOST="${2:?需要 host}"; shift 2 ;;
    --paths-file) PATHS_FILE="${2:?--paths-file 需要值}"; shift 2 ;;
    --toplevel) TOPLEVEL="${2:?--toplevel 需要值}"; shift 2 ;;
    --identity) DESKTOP_IDENTITY="${2:?--identity 需要值}"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "不认识的参数：$1（用 --help 看用法）" >&2; exit 2 ;;
  esac
done

case "$JOBS" in ''|*[!0-9]*) echo "--jobs 需要正整数" >&2; exit 2 ;; esac
[ "$JOBS" -ge 1 ] || { echo "--jobs 至少为 1" >&2; exit 2; }

PASS_COUNT=0
FAIL_COUNT=0
CHECK_FAILED=0
QUERY_FAILED=0
pass() { echo "PASS  $*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { echo "FAIL  $*"; FAIL_COUNT=$((FAIL_COUNT + 1)); CHECK_FAILED=1; }
info() { echo "INFO  $*"; }

summary() { # $1=退出码
  if [ "$1" -eq 2 ]; then
    echo "总结：缓存不可达或查询失败，无法判断（PASS $PASS_COUNT，FAIL $FAIL_COUNT）"
  elif [ "$CHECK_FAILED" = 0 ] && [ "$QUERY_FAILED" = 0 ]; then
    echo "总结：全部通过（PASS $PASS_COUNT，FAIL 0）"
  else
    echo "总结：未通过（PASS $PASS_COUNT，FAIL $FAIL_COUNT）"
  fi
  exit "$1"
}

resolve_cache_url() {
  local cfg="$RELEASE_TREE/nixos/modules/nix.nix"
  [ -r "$cfg" ] || return 1
  # 只取以 /cache 结尾的稳定缓存；cache-unstable 与其它 substituter 不匹配。
  sed -nE 's/.*"(https?:\/\/[^"]+\/cache)".*/\1/p' "$cfg" | head -1
}

CACHE_URL="${CACHE_URL_OVERRIDE:-}"
if [ -z "$CACHE_URL" ]; then
  CACHE_URL=$(resolve_cache_url || true)
fi
if [ -z "$CACHE_URL" ]; then
  fail "找不到稳定缓存 URL（发布树 nixos/modules/nix.nix 的 extra-substituters 或 --cache-url）"
  summary 1
fi
CACHE_URL="${CACHE_URL%/}"

echo "== 周更前只读就绪巡检 =="
echo "时间：$(date '+%F %T %Z')"
echo "发布树：$RELEASE_TREE"
echo "缓存：$CACHE_URL"
echo "闭包核对并发：$JOBS（缓存响应约 1–3 秒/条，耗时数分钟，可在后台运行）"

TMP=$(mktemp -d "${TMPDIR:-/tmp}/readiness-check.XXXXXX") || { echo "无法创建临时目录" >&2; exit 2; }
trap 'rm -rf "$TMP"' EXIT

# ① 发布树 HEAD 必须等于远端 origin/main。
HEAD=$(git -C "$RELEASE_TREE" rev-parse HEAD 2>/dev/null || true)
REMOTE_MAIN=$(timeout 20 git -C "$RELEASE_TREE" ls-remote origin refs/heads/main 2>/dev/null | awk 'NR == 1 { print $1 }' || true)
if [ -n "$HEAD" ] && [ -n "$REMOTE_MAIN" ] && [ "$HEAD" = "$REMOTE_MAIN" ]; then
  pass "发布树 HEAD == 远端 main（$HEAD）"
else
  fail "发布树 HEAD 未对齐：HEAD=${HEAD:-读不到} origin/main=${REMOTE_MAIN:-读不到}"
fi

# 缓存预检：不可达要停在退出码 2，不能把网络问题误报成缺产物。
CACHE_CODE=$(curl -sS -L -m 10 -o /dev/null -w '%{http_code}' "$CACHE_URL/nix-cache-info" 2>/dev/null)
CURL_RC=$?
if [ "$CURL_RC" -ne 0 ] || [ "$CACHE_CODE" != "200" ]; then
  fail "缓存不可达：$CACHE_URL/nix-cache-info（curl_rc=$CURL_RC，HTTP=${CACHE_CODE:-无}）"
  summary 2
fi
pass "缓存可达：$CACHE_URL/nix-cache-info → 200"

# ② 求值台式机系统闭包；③ 展开全闭包。
if [ -n "$PATHS_FILE" ]; then
  [ -r "$PATHS_FILE" ] || { fail "路径清单不可读：$PATHS_FILE"; summary 1; }
  mapfile -t STORE_PATHS < <(sed '/^[[:space:]]*$/d; /^[[:space:]]*#/d' "$PATHS_FILE")
  pass "检查对象：路径清单 $PATHS_FILE（${#STORE_PATHS[@]} 条）"
elif [ -n "$TOPLEVEL" ]; then
  pass "检查对象：指定闭包 $TOPLEVEL"
  mapfile -t STORE_PATHS < <(nix-store -qR "$TOPLEVEL" 2>/dev/null | grep -v '\.drv$' | sort -u)
else
  ATTR=$(tr -d '[:space:]' < "$RELEASE_TREE/nixos/deploy-attr.txt" 2>/dev/null || true)
  [ -n "$ATTR" ] || ATTR=loongarch64
  NIX_ERR="$TMP/nix-eval.err"
  if [ -d "$RELEASE_TREE/nixos" ]; then
    # 只读求值：复制 nixos/ 到临时目录，在副本上套台式机身份后求值，绝不改发布树。
    mkdir -p "$TMP/tree"
    cp -a "$RELEASE_TREE/nixos" "$TMP/tree/nixos" || { fail "无法复制发布树 nixos/ 到临时目录"; summary 1; }
    if [ -s "$DESKTOP_IDENTITY" ] && [ -f "$TMP/tree/nixos/scripts/apply-local-identity.sh" ]; then
      if ! bash "$TMP/tree/nixos/scripts/apply-local-identity.sh" "$TMP/tree/nixos" "$DESKTOP_IDENTITY" >/dev/null 2>"$TMP/identity.err"; then
        fail "套用台式机身份失败：$(head -n 2 "$TMP/identity.err" | tr '\n' ' ')"
      fi
    fi
    if [ "$CHECK_FAILED" = 0 ] && ( cd "$TMP/tree/nixos" && NIX_CONFIG="experimental-features = nix-command flakes" \
      nix eval --raw ".#nixosConfigurations.${ATTR}.config.system.build.toplevel.outPath" > "$TMP/toplevel.out" ) 2>"$NIX_ERR"; then
      NIX_RC=0
    else
      NIX_RC=$?
    fi
    TOPLEVEL=$(tr -d '\r\n' < "$TMP/toplevel.out" 2>/dev/null || true)
  else
    NIX_RC=1
    echo "发布树没有 nixos/ 目录" > "$NIX_ERR"
  fi
  if [ "${NIX_RC:-1}" -eq 0 ] && [[ "$TOPLEVEL" == /nix/store/* ]]; then
    pass "台式机闭包 toplevel（$ATTR）：$TOPLEVEL"
  else
    fail "台式机闭包求值失败（$ATTR）：$(head -n 2 "$NIX_ERR" | tr '\n' ' ')"
    TOPLEVEL=""
  fi
  if [ -n "$TOPLEVEL" ]; then
    mapfile -t STORE_PATHS < <(nix-store -qR "$TOPLEVEL" 2>/dev/null | grep -v '\.drv$' | sort -u)
  else
    STORE_PATHS=()
  fi
fi

# 只按 32 位 store 哈希拼 narinfo URL：先去掉 /nix/store/ 前缀，再取前 32 位。
hash32() {
  printf '%s\n' "$1" | sed 's#^/nix/store/##' | cut -c1-32
}

if [ -n "$TOPLEVEL" ] && [ "${#STORE_PATHS[@]}" -gt 0 ]; then
  TOP_HASH=$(hash32 "$TOPLEVEL")
  TOP_CODE=$(curl -sS -L -o /dev/null -m "$TIMEOUT" -w '%{http_code}' "$CACHE_URL/$TOP_HASH.narinfo" 2>/dev/null || true)
  if [ "$TOP_CODE" = "200" ]; then
    pass "toplevel narinfo 在缓存：$CACHE_URL/$TOP_HASH.narinfo → 200"
  else
    fail "toplevel narinfo 不在缓存：$CACHE_URL/$TOP_HASH.narinfo → ${TOP_CODE:-无}"
  fi
fi

if [ "${#STORE_PATHS[@]}" -eq 0 ]; then
  fail "没有可检查的 store 路径（闭包求值失败或路径清单为空）"
  summary 1
fi

TOTAL=${#STORE_PATHS[@]}
echo "store 路径总数：$TOTAL"
RESULTS="$TMP/results"
mkdir -p "$RESULTS"

check_one() {
  local p="$1" hash url code rc status base
  hash=$(printf '%s\n' "$p" | sed 's#^/nix/store/##' | cut -c1-32)
  url="${CACHE_URL%/}/$hash.narinfo"
  code=$(curl -sS -L -o /dev/null -m "$TIMEOUT" -w '%{http_code}' "$url" 2>/dev/null)
  rc=$?
  if [ "$rc" -eq 0 ] && [ "$code" = "200" ]; then
    status=ok
  elif [ "$rc" -eq 0 ] && [ "$code" = "404" ]; then
    status=missing
  else
    status=error
  fi
  base=$(basename "$p")
  printf '%s\t%s\t%s\t%s\n' "$status" "$p" "${code:-000}" "$url" > "$RESULTS/$base.result"
}
export -f check_one
export CACHE_URL RESULTS TIMEOUT

printf '%s\n' "${STORE_PATHS[@]}" | xargs -r -P "$JOBS" -n 1 bash -c 'check_one "$1"' _

ok=0; missing=0; err=0
: > "$TMP/missing.list"; : > "$TMP/error.list"
for f in "$RESULTS"/*.result; do
  [ -e "$f" ] || continue
  IFS=$'\t' read -r status path code url < "$f"
  case "$status" in
    ok) ok=$((ok + 1)) ;;
    missing) missing=$((missing + 1)); printf '%s\t%s\t%s\n' "$path" "$url" "$code" >> "$TMP/missing.list" ;;
    *) err=$((err + 1)); printf '%s\t%s\t%s\n' "$path" "$url" "$code" >> "$TMP/error.list" ;;
  esac
done
checked=$((ok + missing + err))
if [ "$checked" -ne "$TOTAL" ]; then
  fail "闭包核对未跑完：已检查 $checked / 应有 $TOTAL（不据此下结论）"
  summary 2
fi

if [ "$err" -gt 0 ]; then
  fail "全闭包核对：$ok/$TOTAL 全部 200；查询失败 $err"
  echo "查询失败（非 404 或网络错误）明细："
  sed 's/^/  /' "$TMP/error.list"
  summary 2
fi

if [ "$missing" -gt 0 ]; then
  fail "全闭包核对：$ok/$TOTAL 全部 200；缺失 $missing"
  echo "缺失明细（HTTP 404）："
  sed 's/^/  /' "$TMP/missing.list"
  summary 1
fi

pass "全闭包核对：$ok/$TOTAL 全部 200"

if [ -n "$DESKTOP_HOST" ]; then
  ssh_read() {
    ssh -o BatchMode=yes -o ConnectTimeout=10 "$DESKTOP_HOST" "$1" 2>/dev/null
  }

  if cur_out=$(ssh_read 'printf "CUR=%s\nGEN=%s\n" "$(readlink -f /run/current-system 2>/dev/null)" "$(readlink /nix/var/nix/profiles/system 2>/dev/null)"'); then
    cur=$(printf '%s\n' "$cur_out" | sed -n 's/^CUR=//p' | head -1)
    gen=$(printf '%s\n' "$cur_out" | sed -n 's/^GEN=//p' | head -1)
    if [[ "$cur" == /nix/store/* ]]; then
      pass "台式机当前代次：${gen:-未知} → $cur"
    else
      fail "台式机当前代次读取失败：${cur:-无}"
    fi
  else
    fail "台式机当前代次读取失败：ssh 不通或无输出"
  fi

  if mime_out=$(ssh_read 'for f in /etc/xdg/mimeapps.list /root/.config/mimeapps.list /home/*/.config/mimeapps.list; do [ -f "$f" ] || continue; grep -HnE "^(x-scheme-handler/(http|https)|text/html)=" "$f" 2>/dev/null || true; done'); then
    # 系统级（/etc/xdg）指向 Chromium 才算「默认浏览器被动了」；用户级（/root、/home/*）
    # 指向 Chromium 可能是使用者自己在 GNOME 里选的，只提示不判失败。
    mime_sys=$(printf '%s\n' "$mime_out" | grep -E '^/etc/xdg/' || true)
    mime_usr=$(printf '%s\n' "$mime_out" | grep -vE '^/etc/xdg/' || true)
    if printf '%s\n' "$mime_sys" | grep -qi 'chromium'; then
      fail "默认浏览器配置：系统级 mimeapps 的 http/https 默认指向 Chromium：$(printf '%s' "$mime_sys" | tr '\n' ' ')"
    else
      pass "默认浏览器配置未动：未发现 http/https 指向 Chromium 的 mimeapps 条目${mime_out:+（现有：$(printf '%s' "$mime_out" | tr '\n' ' ')）}"
    fi
    if printf '%s\n' "$mime_usr" | grep -qi 'chromium'; then
      info "默认浏览器（用户级）指向 Chromium：可能是使用者自选，不算失败：$(printf '%s' "$mime_usr" | tr '\n' ' ')"
    fi
  else
    fail "默认浏览器配置读取失败：ssh 不通"
  fi

  # /nix 可能不是独立挂载点（台式机上就在根文件系统上，df 的「挂载点」列是 / 而不是 /nix），
  # 所以两次单独查询、各取最后一行的「可用」列，不按挂载点名字匹配。
  if df_nix=$(ssh_read 'df -Pk /nix 2>/dev/null') && df_boot=$(ssh_read 'df -Pk /boot 2>/dev/null'); then
    nix_kb=$(printf '%s\n' "$df_nix" | tail -n 1 | awk '{ print $4 }')
    boot_kb=$(printf '%s\n' "$df_boot" | tail -n 1 | awk '{ print $4 }')
    nix_need=$((MIN_NIX_FREE_GIB * 1024 * 1024))
    boot_need=$((MIN_BOOT_FREE_MIB * 1024))
    if [[ "$nix_kb" =~ ^[0-9]+$ ]] && [[ "$boot_kb" =~ ^[0-9]+$ ]] \
       && [ "$nix_kb" -ge "$nix_need" ] && [ "$boot_kb" -ge "$boot_need" ]; then
      pass "磁盘余量：/nix 可用 $((nix_kb / 1048576)) GiB，/boot 可用 $((boot_kb / 1024)) MiB"
    else
      fail "磁盘余量不足或读不到：/nix=${nix_kb:-读不到} KiB，/boot=${boot_kb:-读不到} KiB（要求至少 ${MIN_NIX_FREE_GIB} GiB / ${MIN_BOOT_FREE_MIB} MiB）"
    fi
  else
    fail "磁盘余量读取失败：ssh 不通"
  fi

  if failed_out=$(ssh_read 'systemctl --failed --no-legend --plain 2>/dev/null'); then
    failed_count=$(printf '%s\n' "$failed_out" | sed '/^[[:space:]]*$/d' | wc -l | tr -d ' ')
    if [ "$failed_count" = "0" ]; then
      pass "台式机失败单元数：0"
    else
      fail "台式机失败单元数：$failed_count（$(printf '%s' "$failed_out" | head -n 3 | tr '\n' ' ')）"
    fi
  else
    fail "台式机失败单元数读取失败：ssh 不通"
  fi
fi

if [ "$CHECK_FAILED" != 0 ]; then
  summary 1
fi
if [ "$QUERY_FAILED" != 0 ]; then
  summary 2
fi
summary 0
