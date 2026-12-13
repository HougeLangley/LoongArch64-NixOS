#!/usr/bin/env bash
# check-desktop-closure.sh —— 校验台式机目标闭包的每个 store 路径都能从分发服务器取到。
#
# 背景：台式机不做本地构建/编译（Human 的规定），需要编译的软件都在笔记本构建并分发到分发服务器；
#       分发服务器缺产物时台式机本周不更新该包。本脚本在笔记本侧做周更前的完整性校验：
#       目标闭包按发布作业构建台式机系统闭包的同一属性求值（属性从 publish.sh 里取，不另写第二份），
#       从已对齐的源码树（默认 /srv/loongarch64nix-src）求值；然后逐个 store 路径只读查询
#       分发服务器的 <hash>.narinfo（并发有限、超时 10 秒、最多 2 次尝试）。
#
# 用法：
#   bash check-desktop-closure.sh                    # 从源码树求值台式机闭包并检查
#   bash check-desktop-closure.sh --toplevel PATH    # 直接检查已构建好的系统闭包
#   bash check-desktop-closure.sh --paths-file FILE  # 只检查文件里列出的 store 路径（自测用）
#   可选参数：--cache-url URL、--concurrency N、--timeout 秒、--attempts N、--src DIR、
#            --tmp-tree        # 只读模式：把 <同一提交> 的 nixos/ 归档到临时副本，套身份求值，不动源码树
#            --identity FILE（台式机身份文件，默认 /root/identity/desktop-identity.json）、
#            --restore-identity FILE（求值后恢复的笔记本身份，默认 /root/identity/identity.json）、--help
#
# 退出码：0 全部可取到；1 有缺失；2 无法判断（查询失败/分发服务器不可达，或既有缺失又有查询失败）；
#         3 用法或环境错误（求值失败、闭包不在本机、参数不对）。
set -uo pipefail

SELF_DIR="$(cd "$(dirname "$0")" && pwd)"
PUBLISH_SH="$SELF_DIR/publish.sh"
SRC="${DESKTOP_CHECK_SRC:-/srv/loongarch64nix-src}"
CACHE_URL="${DESKTOP_CHECK_CACHE_URL:-https://loongarch64nix.homebrewloongarch64.site/cache}"
CONCURRENCY="${DESKTOP_CHECK_CONCURRENCY:-8}"
TIMEOUT="${DESKTOP_CHECK_TIMEOUT:-10}"
ATTEMPTS="${DESKTOP_CHECK_ATTEMPTS:-3}"   # 单条路径最多尝试次数（含首次；2026-12-13 由 2 提到 3，抗链路抖动）
RETRY_DELAY="${DESKTOP_CHECK_RETRY_DELAY:-2}"
# 台式机身份文件（2026-12-13 加）：台式机闭包的哈希随身份变化，求值前必须临时套用台式机身份；
# 求值后恢复笔记本身份。两份文件都只读、内容不打印。
DESKTOP_IDENTITY="${DESKTOP_CHECK_IDENTITY:-/root/identity/desktop-identity.json}"
RESTORE_IDENTITY="${DESKTOP_CHECK_RESTORE_IDENTITY:-/root/identity/identity.json}"
RESTORED_DESC=""
# apply-local-identity.sh 会改写的文件；求值前后用它恢复/切换身份。
IDENTITY_FILES=(nixos/modules/users.nix nixos/configuration.nix nixos/modules/home.nix nixos/modules/desktop/gnome.nix)
TOPLEVEL=""
PATHS_FILE=""

die() { echo "✗ $*" >&2; exit 3; }

while [ $# -gt 0 ]; do
  case "$1" in
    --toplevel) TOPLEVEL="${2:?--toplevel 需要值}"; shift 2 ;;
    --paths-file) PATHS_FILE="${2:?--paths-file 需要值}"; shift 2 ;;
    --cache-url) CACHE_URL="${2:?--cache-url 需要值}"; shift 2 ;;
    --concurrency) CONCURRENCY="${2:?--concurrency 需要值}"; shift 2 ;;
    --timeout) TIMEOUT="${2:?--timeout 需要值}"; shift 2 ;;
    --attempts) ATTEMPTS="${2:?--attempts 需要值}"; shift 2 ;;
    --src) SRC="${2:?--src 需要值}"; shift 2 ;;
    --tmp-tree) TMP_TREE=1; shift ;;
    --identity) DESKTOP_IDENTITY="${2:?--identity 需要值}"; shift 2 ;;
    --restore-identity) RESTORE_IDENTITY="${2:?--restore-identity 需要值}"; shift 2 ;;
    -h|--help) sed -n '2,25p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "不认识的参数：$1（用 --help 看用法）" ;;
  esac
done

case "$CONCURRENCY" in ''|*[!0-9]*) die "--concurrency 需要正整数，收到：$CONCURRENCY" ;; esac
case "$TIMEOUT" in ''|*[!0-9]*) die "--timeout 需要正整数秒，收到：$TIMEOUT" ;; esac
case "$ATTEMPTS" in ''|*[!0-9]*) die "--attempts 需要正整数，收到：$ATTEMPTS" ;; esac
case "$RETRY_DELAY" in ''|*[!0-9]*) die "重试间隔需要非负整数秒，收到：$RETRY_DELAY" ;; esac
[ "$CONCURRENCY" -ge 1 ] || die "--concurrency 至少为 1"
[ "$TIMEOUT" -ge 1 ] || die "--timeout 至少为 1 秒"
[ "$ATTEMPTS" -ge 1 ] || die "--attempts 至少为 1"

TMP="$(mktemp -d "${TMPDIR:-/tmp}/check-desktop-closure.XXXXXX")" || die "建不了临时目录"
trap 'rm -rf "$TMP"' EXIT
RESULTS="$TMP/results"; mkdir -p "$RESULTS"

# 只读模式（--tmp-tree）：不写真实源码树。复制 nixos/ 到临时目录，并把「有本地改动的跟踪文件」
# 与 deploy-attr.txt 从 HEAD 恢复成主线版本；求值与套身份全部在副本上做，生产树零写入。
SRC_REAL="$SRC"
SRC_HEAD="$(git -C "$SRC_REAL" log -1 --oneline 2>/dev/null)"
if [ "${TMP_TREE:-0}" = "1" ]; then
  git -C "$SRC_REAL" rev-parse HEAD >/dev/null 2>&1 || die "只读模式需要源码树是 git 仓库（--src 指向的 $SRC_REAL 不是 git 仓库）"
  mkdir -p "$TMP/tree"
  cp -a "$SRC_REAL/nixos" "$TMP/tree/nixos" || die "只读模式：复制源码树 nixos/ 失败"
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    mkdir -p "$TMP/tree/$(dirname "$f")"
    if git -C "$SRC_REAL" show "HEAD:$f" > "$TMP/tree/$f.tmp" 2>/dev/null; then
      mv "$TMP/tree/$f.tmp" "$TMP/tree/$f"
    else
      rm -f "$TMP/tree/$f.tmp"
    fi
  done < <(git -C "$SRC_REAL" diff --name-only HEAD -- nixos 2>/dev/null; echo nixos/deploy-attr.txt)
  # 旧树（HEAD 还没有 deploy-attr.txt）过渡：用工作区那份（若存在），保证副本能取到属性
  if [ ! -s "$TMP/tree/nixos/deploy-attr.txt" ]; then
    cp "$SRC_REAL/nixos/deploy-attr.txt" "$TMP/tree/nixos/deploy-attr.txt" 2>/dev/null || true
  fi
  SRC="$TMP/tree"
  echo "ℹ 只读模式：求值在临时副本上做（源码树 HEAD $SRC_HEAD），生产树零写入"
fi

# 身份切换（只用于「从源码树求值」这一路；--toplevel/--paths-file 不碰源码树身份）：
#   ① 恢复主线 → ② 套台式机身份 → ③ 求值 → ④ 恢复主线 → ⑤ 有笔记本身份文件就套回并校验。
restore_identity_files() {
  if [ "${TMP_TREE:-0}" = "1" ]; then
    # 只读模式：副本是一次性的，求值后不需要恢复（生产树零写入）。
    return 0
  fi
  git -C "$SRC" checkout -- "${IDENTITY_FILES[@]}" 2>/dev/null || return 1
  git -C "$SRC" diff --quiet -- "${IDENTITY_FILES[@]}" 2>/dev/null || return 1
}
restore_source_identity() {
  if [ "${TMP_TREE:-0}" = "1" ]; then
    RESTORED_DESC="临时副本求值，生产源码树零写入"
    return 0
  fi
  restore_identity_files || true
  if [ -s "$RESTORE_IDENTITY" ] && [ -f "$SRC/nixos/scripts/apply-local-identity.sh" ]; then
    if bash "$SRC/nixos/scripts/apply-local-identity.sh" "$SRC/nixos" "$RESTORE_IDENTITY" >/dev/null 2>&1; then
      RESTORED_DESC="已套回笔记本身份（$RESTORE_IDENTITY）"
    else
      RESTORED_DESC="恢复笔记本身份失败（$RESTORE_IDENTITY），源码树可能仍是台式机身份，请手动恢复"
      echo "WARN：$RESTORED_DESC" >&2
    fi
  else
    RESTORED_DESC="已恢复主线版本（未找到笔记本身份文件 $RESTORE_IDENTITY）"
  fi
}
apply_desktop_identity() {
  [ -f "$SRC/nixos/scripts/apply-local-identity.sh" ] || die "源码树里没有 apply-local-identity.sh，无法套用台式机身份求值"
  [ -s "$DESKTOP_IDENTITY" ] || die "台式机身份文件缺失：$DESKTOP_IDENTITY（无法按台式机身份求值台式机闭包；请让执行卡把台式机身份文件放到笔记本，或用 --identity 指定）"
  restore_identity_files || die "把身份回填文件恢复到主线版本失败（源码树 $SRC）"
  bash "$SRC/nixos/scripts/apply-local-identity.sh" "$SRC/nixos" "$DESKTOP_IDENTITY" >/dev/null \
    || die "套用台式机身份失败：$DESKTOP_IDENTITY"
}

DESKTOP_ATTR=""
if [ -z "$PATHS_FILE" ] && [ -z "$TOPLEVEL" ]; then
  # 求值口径与发布作业一致：属性名从唯一出处 nixos/deploy-attr.txt 取，不再按名字猜属性。
  ATTR_FILE="$SRC/nixos/deploy-attr.txt"
  [ -f "$ATTR_FILE" ] || die "找不到台式机部署属性唯一出处：$ATTR_FILE（无法确定要检查哪个台式机闭包；--src 应指向对齐后的源码树）"
  ATTR_NAME="$(tr -d '[:space:]' < "$ATTR_FILE")"
  case "$ATTR_NAME" in
    ''|*[!A-Za-z0-9._-]*) die "nixos/deploy-attr.txt 里的属性名非法：'$ATTR_NAME'" ;;
  esac
  DESKTOP_ATTR="nixosConfigurations.$ATTR_NAME.config.system.build.toplevel"
  command -v nix >/dev/null 2>&1 || die "找不到 nix，无法求值台式机目标闭包"
  [ -d "$SRC/nixos" ] || die "源码树不可读：$SRC/nixos（发布作业会先对齐源码树；也可用 --src 指定）"
  apply_desktop_identity
  TOPLEVEL="$(cd "$SRC/nixos" && NIX_CONFIG="${NIX_CONFIG:-} experimental-features = nix-command flakes" nix eval --raw ".#$DESKTOP_ATTR" 2>"$TMP/nix-eval.err")"
  eval_rc=$?
  restore_source_identity
  [ "$eval_rc" -eq 0 ] || true   # 求值失败在下面统一处理
  if [ -z "$TOPLEVEL" ] || [ ! -e "$TOPLEVEL" ]; then
    echo "---- 求值报错 ----" >&2
    grep -vE '^warning: Git tree' "$TMP/nix-eval.err" 2>/dev/null | head -n 10 >&2
    echo "（↑ 求值报错前 10 行，定位用）" >&2
    die "求值台式机目标闭包失败，或闭包不在本机商店里（源码树 $SRC，属性 $DESKTOP_ATTR）。请在笔记本的发布作业跑完后再执行：对齐会抹掉源码树上的身份回填，闭包哈希随身份变化，别把「闭包不在商店」误当成构建失败"
  fi
fi

if [ -n "$PATHS_FILE" ]; then
  [ -f "$PATHS_FILE" ] || die "路径清单不存在：$PATHS_FILE"
  mapfile -t STORE_PATHS < <(grep -vE '^[[:space:]]*(#|$)' "$PATHS_FILE")
  SOURCE_DESC="路径清单 $PATHS_FILE"
else
  [ -e "$TOPLEVEL" ] || die "目标闭包不在本机商店里：$TOPLEVEL（请先在笔记本上构建，或换 --toplevel）"
  mapfile -t STORE_PATHS < <(nix-store -qR "$TOPLEVEL" 2>/dev/null | grep -v '\.drv$' | sort -u)
  SOURCE_DESC="目标闭包 $TOPLEVEL"
fi
[ "${#STORE_PATHS[@]}" -gt 0 ] || die "没有可检查的 store 路径（清单为空或闭包展开为空）"

[ -n "${SRC_HEAD:-}" ] || { [ -n "${DESKTOP_ATTR:-}" ] && SRC_HEAD="$(git -C "$SRC" log -1 --oneline 2>/dev/null)"; }
TOTAL="${#STORE_PATHS[@]}"

echo "== 台式机目标闭包完整性检查 =="
echo "时间：$(date '+%F %T %Z')"
[ -n "$SRC_HEAD" ] && echo "源码树 HEAD：$SRC_HEAD"
[ -n "${DESKTOP_ATTR:-}" ] && echo "求值口径：$SRC/nixos#$DESKTOP_ATTR"
[ -n "${DESKTOP_ATTR:-}" ] && echo "求值身份：台式机身份文件 $DESKTOP_IDENTITY（求值前临时回填；求值后：${RESTORED_DESC:-未执行恢复}）"
echo "检查对象：$SOURCE_DESC"
echo "分发服务器：$CACHE_URL"
echo "store 路径总数：$TOTAL"
echo "提示：每个路径要查一次分发服务器（共 $TOTAL 次，默认并发 $CONCURRENCY）；通路慢时耗时数分钟，可用 --concurrency 调高"

# 单个路径的检查：200=可取到；404=确实缺失（不重试）；其它/网络错误=查询失败（最多尝试 $ATTEMPTS 次）
check_one() {
  local p="$1" base hash url code rc attempt status
  base="$(basename "$p")"
  hash="${base%%-*}"
  url="${CACHE_URL%/}/$hash.narinfo"
  attempt=1
  while :; do
    code="$(curl -sS -o /dev/null -m "$TIMEOUT" -w '%{http_code}' "$url" 2>/dev/null)"
    rc=$?
    if [ "$rc" -eq 0 ] && [ "$code" = "200" ]; then status=ok; break; fi
    if [ "$rc" -eq 0 ] && [ "$code" = "404" ]; then status=missing; break; fi
    if [ "$attempt" -ge "$ATTEMPTS" ]; then status=error; break; fi
    attempt=$((attempt + 1))
    sleep "$RETRY_DELAY"
  done
  printf '%s\t%s\t%s\n' "$status" "$p" "${code:-curl-rc-$rc}" > "$RESULTS/$base.result"
  [ "$status" = "ok" ] && [ "$attempt" -gt 1 ] && echo "$base" >> "$RESULTS/recovered.list" || true
}
export -f check_one
export RESULTS CACHE_URL TIMEOUT ATTEMPTS RETRY_DELAY

printf '%s\n' "${STORE_PATHS[@]}" | xargs -r -P "$CONCURRENCY" -n 1 bash -c 'check_one "$1"' _

ok=0; missing=0; err=0
: > "$TMP/missing-paths"; : > "$TMP/error-paths"
for f in "$RESULTS"/*.result; do
  [ -e "$f" ] || continue
  IFS=$'\t' read -r status p detail < "$f"
  case "$status" in
    ok) ok=$((ok + 1)) ;;
    missing) missing=$((missing + 1)); printf '%s\n' "$p" >> "$TMP/missing-paths" ;;
    *) err=$((err + 1)); printf '%s\t%s\n' "$p" "$detail" >> "$TMP/error-paths" ;;
  esac
done

echo "可取到：$ok"
echo "缺失：$missing"
echo "查询失败（网络或非 404 响应）：$err"
recovered=$(wc -l < "$RESULTS/recovered.list" 2>/dev/null || echo 0)
[ "$recovered" -gt 0 ] && echo "其中 $recovered 条查询在重试后成功（链路瞬时抖动，已自动恢复，不影响结论）"

# 结果条数必须等于路径总数：逐个检查整体没跑起来（xargs 失败、PATH 异常等）时结果目录是空的，
# 不核对就会把「0 可取到 + 0 缺失 + 0 查询失败」误报成通过。
checked=$((ok + missing + err))
if [ "$checked" -ne "$TOTAL" ]; then
  echo "✗ 无法判断：逐个检查没有跑完（已得结果 $checked / 应有 $TOTAL）——不据此下任何结论" >&2
  exit 2
fi

# 缺失路径归属哪个顶层包（只在真有缺失时算，避免常态开销）：发布作业的台式机闭包的直接依赖当作顶层包，
# 每个顶层包的闭包里包含某缺失路径，就算该路径属于它。
top_of() {  # $1=store 路径 → 所属顶层包（可能为空）
  [ -s "$TMP/topmap" ] || return 0
  awk -F'\t' -v p="$1" '$1==p {print $2; exit}' "$TMP/topmap"
}
if [ "$missing" -gt 0 ] && [ -z "$PATHS_FILE" ]; then
  : > "$TMP/topmap"
  while IFS= read -r dep; do
    [ -n "$dep" ] || continue
    nix-store -qR "$dep" 2>/dev/null | awk -v d="$dep" '{print $0 "\t" d}' >> "$TMP/topmap"
  done < <(nix-store -q --references "$TOPLEVEL" 2>/dev/null)
fi

name_of() {  # store 路径 → 包名（去掉 store 哈希前缀）
  local b; b="$(basename "$1")"
  printf '%s' "${b#*-}"
}

if [ "$missing" -gt 0 ]; then
  mapfile -t MISSING_PATHS < "$TMP/missing-paths"
  declare -A PKG_PATHS=() PKG_TOPS=()
  for p in "${MISSING_PATHS[@]}"; do
    pkg="$(name_of "$p")"
    top="$(top_of "$p")"
    topname=""
    [ -n "$top" ] && topname="$(name_of "$top")"
    PKG_PATHS["$pkg"]="${PKG_PATHS[$pkg]:-}$p "
    [ -n "$topname" ] && PKG_TOPS["$pkg"]="${PKG_TOPS[$pkg]:-}$topname "
  done
  mapfile -t PKG_NAMES < <(printf '%s\n' "${!PKG_PATHS[@]}" | sort)
  echo "本周因缺产物未更新：$(printf '%s' "${PKG_NAMES[*]}" | sed 's/ /、/g')"
  echo "缺失明细（按包名聚合）："
  for pkg in "${PKG_NAMES[@]}"; do
    tops="$(printf '%s' "${PKG_TOPS[$pkg]:-}" | tr ' ' '\n' | grep -v '^$' | sort -u | paste -sd '、' -)"
    [ -n "$tops" ] || tops="（未确定所属顶层包）"
    echo "  - $pkg：属于顶层包 $tops"
    for p in ${PKG_PATHS[$pkg]}; do
      echo "      路径：$p"
    done
  done
fi

if [ "$err" -gt 0 ]; then
  echo "查询失败明细（前 10 条）：" >&2
  head -n 10 "$TMP/error-paths" | sed 's/^/  /' >&2
  if [ "$err" -eq "$TOTAL" ]; then
    echo "✗ 无法判断（分发服务器不可达）：全部 $TOTAL 个 store 路径查询失败" >&2
  else
    echo "✗ 无法判断（分发服务器查询失败）：$err/$TOTAL 个 store 路径查询失败，无法确认完整性" >&2
  fi
  exit 2
fi

if [ "$missing" -gt 0 ]; then
  echo "✗ 有缺失：$missing/$TOTAL 个 store 路径在分发服务器上取不到（见上面的「本周因缺产物未更新」清单）" >&2
  exit 1
fi

echo "✓ 通过：台式机目标闭包的 $TOTAL 个 store 路径都能从分发服务器取到"
exit 0
