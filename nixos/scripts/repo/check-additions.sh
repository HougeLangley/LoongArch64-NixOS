#!/usr/bin/env bash
# check-additions.sh —— 推送前「新增行」检查：登录用户名 / 看板卡号 / 凭证形态 / 绝对机器路径 / 超长行。
# 用法：
#   ./check-additions.sh [基线] [--username-file <文件>] [--allow-no-username]
#   基线默认 --cached（已暂存改动）；也可给提交号检查其后的新增行。
# 退出码：用户名未检查且未 --allow-no-username、或发现违规（用户名/看板卡号/凭证）= 1；
#         绝对路径白名单外与超长行只告警（WARN），不影响退出码。
# 禁用词表（登录用户名）：默认为空；用 --username-file 提供仓库外文件（每行一个词），
# 或改本文件 USERNAME_PATTERNS 数组。未提供词表时用户名检查视为未执行，默认算失败。
set -u

BASE="--cached"
USERNAME_FILE=""
ALLOW_NO_USERNAME=0
while [ $# -gt 0 ]; do
  case "$1" in
    --username-file) USERNAME_FILE="${2:?需要文件路径}"; shift 2 ;;
    --allow-no-username) ALLOW_NO_USERNAME=1; shift ;;
    *) BASE="$1"; shift ;;
  esac
done

# 登录用户名禁用词：默认留空（真实账号名由仓库外配置文件提供，不写进仓库）。
USERNAME_PATTERNS=()
if [ -n "$USERNAME_FILE" ] && [ -f "$USERNAME_FILE" ]; then
  while IFS= read -r w; do
    [ -n "$w" ] && USERNAME_PATTERNS+=("$w")
  done < "$USERNAME_FILE"
fi
USERNAME_CHECKED=1
if [ "${#USERNAME_PATTERNS[@]}" -eq 0 ]; then
  USERNAME_CHECKED=0
  echo "NOTE: 用户名检查未执行（未提供词表）——加 --username-file 或 --allow-no-username"
fi

# 绝对机器路径白名单（项目约定的固定路径；可在此增补）。/srv/ 下不在白名单内的路径会告警。
WHITELIST_RES=(
  '/srv/unstable-build'
  '/srv/loongarch64nix-src'
  '/etc/nix'
  '/nix/store'
  '/run/current-system'
  '/run/user/[0-9]'
)

VIOL=0
WARN=0

emit() { printf '%s:%s:%s:%s\n' "$2" "$3" "$1" "$4"; }

# 看板卡号语境判断：$1=匹配点之前的全部前文。豁免返回 0（放行），1（判违规）。
# 豁免：紧挨编号的上游语境词（issue(s)/PR/pull request/merge request/MR，不分大小写，后可带空格）
#       或 owner/repo#N 形态；以及「坑 #N」「避坑 #N」参考文档条目号。
card_context_allowed() {
  local pre_lower="${1,,}"
  if printf '%s' "$pre_lower" | grep -qiE '(^|[^a-z])(issue|issues|pr|pull request|merge request|mr|坑|避坑)[[:space:]]*$'; then
    return 0
  fi
  if printf '%s' "$pre_lower" | grep -qE '(^|[^A-Za-z0-9_])[A-Za-z0-9_-]+/[A-Za-z0-9_-]+$'; then
    return 0
  fi
  return 1
}

current_file=""
current_line=0
CARD_RE='(^|[^A-Za-z0-9_${{])(#[0-9]{1,3})($|[^0-9A-Za-z])'
while IFS= read -r line; do
  case "$line" in
    '+++ '*) current_file="${line#'+++ b/'}"; continue ;;
    '@@'*) nl=$(printf '%s' "$line" | sed -E 's/^@@ -[0-9]+(,[0-9]+)? \+([0-9]+).*/\2/'); current_line="$nl"; continue ;;
    '--- '*) continue ;;
    '+'*) content="${line#+}" ;;
    *) continue ;;
  esac

  # a. 登录用户名
  if [ "$USERNAME_CHECKED" = "1" ]; then
    skip_rest=0
    for w in "${USERNAME_PATTERNS[@]}"; do
      if printf '%s' "$content" | grep -q "$w"; then
        emit "USERNAME($w)" "$current_file" "$current_line" "$content"
        VIOL=$((VIOL+1))
        skip_rest=1
        current_line=$((current_line+1))
        break
      fi
    done
    [ "$skip_rest" = "1" ] && continue
  fi

  # b. 看板卡号：逐个 #N 匹配做语境判断（豁免项放行，其余判违规）。
  rest="$content"
  card_violation=""
  while [[ "$rest" =~ $CARD_RE ]]; do
    num="${BASH_REMATCH[2]}"
    pre="${rest%%"$num"*}"
    if ! card_context_allowed "$pre"; then
      card_violation="$content"
      break
    fi
    rest="${rest#*"$num"}"
  done
  if [ -n "$card_violation" ]; then
    emit "CARD" "$current_file" "$current_line" "$content"
    VIOL=$((VIOL+1))
    current_line=$((current_line+1))
    continue
  fi

  # c. 凭证形态
  if printf '%s' "$content" | grep -qiE 'ghp_[A-Za-z0-9]|github_pat_[A-Za-z0-9]|x-access-token|(access_token|auth_token|token|secret|api_key)[[:space:]]*=|://[^/@[:space:]]+:[^/@[:space:]]+@|Authorization:|password[[:space:]]*=|-----BEGIN [A-Z ]*PRIVATE KEY-----'; then
    emit "CREDENTIAL" "$current_file" "$current_line" "$content"
    VIOL=$((VIOL+1))
    current_line=$((current_line+1))
    continue
  fi

  # d. 绝对机器路径（白名单外告警；覆盖 /root、/home、/tmp、/srv）
  ap=$(printf '%s' "$content" | grep -oE '/root/[A-Za-z0-9_./-]+|/home/[A-Za-z0-9_.-]+/[A-Za-z0-9_./-]+|/tmp/[A-Za-z0-9_./-]+|/srv/[A-Za-z0-9_./-]+' | head -1)
  if [ -n "$ap" ]; then
    wl=0
    for w in "${WHITELIST_RES[@]}"; do
      printf '%s' "$ap" | grep -qE "^$w" && wl=1 && break
    done
    if [ "$wl" = "0" ]; then
      emit "ABSPATH_WARN(需人工确认)" "$current_file" "$current_line" "$ap"
      WARN=$((WARN+1))
    fi
  fi

  # e. 超长行告警
  if [ "${#content}" -gt 200 ]; then
    emit "LONGLINE_WARN" "$current_file" "$current_line" "${content:0:80}…"
    WARN=$((WARN+1))
  fi

  current_line=$((current_line+1))
done <<< "$(git diff -U0 "$BASE")"

echo "SUMMARY: violations=$VIOL warnings=$WARN"
if [ "$USERNAME_CHECKED" = "0" ] && [ "$ALLOW_NO_USERNAME" != "1" ]; then
  echo "RESULT: FAIL（用户名检查未执行：未提供词表；加 --username-file 或 --allow-no-username）"
  exit 1
fi
if [ "$VIOL" -gt 0 ]; then
  echo "RESULT: FAIL（存在违规，见清单）"
  exit 1
fi
echo "RESULT: PASS（无违规；告警需人工确认）"
exit 0
