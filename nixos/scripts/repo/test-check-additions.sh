#!/usr/bin/env bash
# test-check-additions.sh —— check-additions.sh 的自测：五类正反用例 + 对抗用例 + 仓库自身回归门槛。
# 注意：夹具里的违规样例一律在运行时构造（字符串拼接），仓库里不出现字面量样例——
# 这样「新增行检查」能通过它自己的检查（见文末的回归门槛用例）。
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
UNDER_TEST="$HERE/check-additions.sh"
T=/tmp/test-check-additions; rm -rf "$T"; mkdir -p "$T/repo"
PASS=0; FAIL=0

ok()   { PASS=$((PASS+1)); echo "ok $PASS - $1"; }
bad()  { FAIL=$((FAIL+1)); echo "FAIL $FAIL - $1"; }

git -C "$T/repo" init -q
git -C "$T/repo" config user.email t@t; git -C "$T/repo" config user.name t

run_case() { # $1=用例名 $2=期望(FAIL违规/PASS无误报/WARN告警但rc0) $3=新增行文本 $4=期望类别片段
  printf '%s\n' "$3" > "$T/repo/sample.txt"
  git -C "$T/repo" add sample.txt
  local out rc
  out=$(cd "$T/repo" && bash "$UNDER_TEST" --cached --allow-no-username 2>&1); rc=$?
  local hit=""
  [ -n "$4" ] && hit=$(printf '%s' "$out" | grep -F "$4" | head -1)
  case "$2" in
    FAIL)
      if [ "$rc" -ne 0 ] && { [ -z "$4" ] || [ -n "$hit" ]; }; then ok "$1（FAIL 且输出类别命中）"; else bad "$1（rc=$rc hit=${hit:+有}${hit:-无}）"; fi ;;
    WARN)
      if [ "$rc" = "0" ] && [ -n "$hit" ]; then ok "$1（WARN 告警命中且 rc=0）"; else bad "$1（rc=$rc hit=${hit:+有}${hit:-无}）"; fi ;;
    *)
      if [ "$rc" = "0" ] && [ -z "$hit" ]; then ok "$1（PASS 无误报）"; else bad "$1（rc=$rc）"; fi ;;
  esac
}

# ---- 运行时构造样例（源码不出现字面量）----
hash1="#$(printf '%d' 35)"; hash2="#$(printf '%d' 111)"; hash3="#$(printf '%d' 190)"; hash4="#$(printf '%d' 182)"
tok1="$(printf 'ghp_%s' 0123456789abcdef0123456789abcdef12345678)"
tok2="$(printf 'github_pat_%s' 11ABC0DEF2a1b2c3d4e5f6g7h8i9j0k1l2m3n3o4p5q6r7s8t9u0v1w2x3yz)"
xt_name="$(printf 'x-access-%s' token)"; sec_word="$(printf 'se%s' 'cret')"
tok3="https://${xt_name}:"
tok3="${tok3}${sec_word}@github.com/owner/repo"
tok4="https://someuser:$(printf 'ghp_%s' secret)@github.com/owner/repo"
password_line="$(printf 'pass%sword=hunter2' '')"
tmp_path="$(printf '/%s/' tmp)nixos-check"
home_path="$(printf '/%s/' home)user1/nixos80/nixos"
long_line=$(printf 'x%.0s' $(seq 1 210))

# 保留项（不误报）
run_case "保留项：坑 #N 不误报"         PASS "参考 坑 #12：旧内核启动黑屏"            ""
run_case "保留项：避坑 #N 不误报"       PASS "参考 避坑 #26：shell.json 写回问题"     ""
run_case "保留项：上游 issue 字样不误报" PASS "见 deepseek-ai/dsh-node-addon#12 的讨论" ""
run_case "普通文本不误报"               PASS "这是一行普通的更新说明"                  ""

# 看板卡号（命中；样例运行时构造）
run_case "看板卡号：#N 命中"            FAIL "接入位：$hash1 把 dsh-desktop 传进来"    "CARD"
run_case "看板卡号：卡 #N 命中"         FAIL "卡 $hash2 的修复记录"                   "CARD"
run_case "看板卡号：任务 #N 命中"       FAIL "任务 $hash3 的补扫"                     "CARD"
run_case "看板卡号：裸 #N 命中"         FAIL "本轮 $hash4 的清扫"                     "CARD"

# 凭证形态（命中；样例运行时构造）
run_case "凭证：ghp_ 前缀命中"        FAIL "token: $tok1"  "CREDENTIAL"
run_case "凭证：github_pat_ 命中"     FAIL "$tok2"         "CREDENTIAL"
run_case "凭证：${xt_name} 命中"  FAIL "$tok3"         "CREDENTIAL"
run_case "凭证：user:token@host 命中" FAIL "$tok4"         "CREDENTIAL"
auth_hdr="$(printf 'Au%s' 'thorization: Bearer eyJhbGciOi')"
run_case "凭证：Authorization 头命中" FAIL "$auth_hdr" "CREDENTIAL"
run_case "凭证：口令赋值命中"       FAIL "$password_line" "CREDENTIAL"

# 对抗用例
run_case "对抗1：十六进制颜色 #102030 不误报"   PASS 'grad.addColorStop(0, "#102030");'   ""
run_case '对抗2：bash 参数长度 ${#1} 不误报'    PASS 'len=${#1}'                          ""
run_case "对抗3：带空格的上游 PR #25 不误报"    PASS "见 hairyf/electron-rs PR #25 的修复" ""
pull_word="$(printf 'git pu%s' ll)"; h97="#$(printf '%d' 97)"
run_case "对抗4：pull 字样行内的卡号仍命中"     FAIL "#${h97#'#'}：每日 ${pull_word} 一次部署树"       "CARD"
issue_word="$(printf 'iss%s' ue)"; h182="#$(printf '%d' 182)"
run_case "对抗5：issue 字样行内的卡号仍命中"    FAIL "处理 ${issue_word} 时别忘了 ${h182} 的清扫"     "CARD"
tok_eq="$(printf 'to%s' ken=abc123def456)"
run_case "对抗6a：令牌参数命中"              FAIL "curl https://example.com/api?${tok_eq}" "CREDENTIAL"
key_block="$(printf -- '-----BEGIN %s' 'OPENSSH PRIVATE KEY-----')"
run_case "对抗6b：私钥块命中"                   FAIL "$key_block"             "CREDENTIAL"

# 绝对路径（白名单外告警、白名单内不告警；样例运行时构造）
run_case "绝对路径：/tmp/ 命中告警"      WARN "检出路径 $tmp_path 为空"         "ABSPATH_WARN"
run_case "绝对路径：/home/用户 命中告警" WARN "部署树 $home_path"               "ABSPATH_WARN"
run_case "白名单：/nix/store 不告警"     PASS "依赖 /nix/store/xxx-liblol-0.1.11/preload" ""
run_case "白名单：/srv/unstable-build 不告警" PASS "台账 /srv/unstable-build/manual.jsonl" ""

# 超长行告警
run_case "超长行命中告警"               WARN "$long_line" "LONGLINE_WARN"

# 多行新增用例：命中在中间与末尾，行号必须逐行递增准确
card_multi_a="#$(printf '%d' 201)"; card_multi_b="#$(printf '%d' 77)"
printf '第一行普通\n第二行普通\n第三行 %s 的卡号\n第四行普通\n第五行 裸 %s 的卡号\n' "$card_multi_a" "$card_multi_b" > "$T/repo/multi.txt"
git -C "$T/repo" add multi.txt
out=$(cd "$T/repo" && bash "$UNDER_TEST" --cached --allow-no-username 2>&1)
L3=$(printf '%s' "$out" | grep -F "multi.txt:3:" | head -1)
L5=$(printf '%s' "$out" | grep -F "multi.txt:5:" | head -1)
if [ -n "$L3" ] && [ -n "$L5" ]; then ok "多行新增：命中在第 3、5 行且行号准确"; else bad "多行新增（L3=${L3:+有}${L3:-无} L5=${L5:+有}${L5:-无}）"; fi

# 新文件用例：命中在第 4 行，行号必须是 4（不是 1）
card_new="#$(printf '%d' 88)"
printf '一行\n二行\n三行\n四行 %s 的卡号\n' "$card_new" > "$T/repo/new.txt"
git -C "$T/repo" add new.txt
out=$(cd "$T/repo" && bash "$UNDER_TEST" --cached --allow-no-username 2>&1)
L4=$(printf '%s' "$out" | grep -F "new.txt:4:" | head -1)
if [ -n "$L4" ]; then ok "新文件：命中在第 4 行行号准确"; else bad "新文件行号（${L4:-无}）"; fi

# 豁免边界用例（白砚第三轮）：紧贴的 owner/repo#N 放行；带空格或文档路径的编号按违规
git -C "$T/repo" reset -q   # 清前面用例的 staged 残留，本段独立验证
run_case "豁免：紧贴 owner/repo#25 不误报"   PASS "修复见 hairyf/electron-rs#25 的说明"  ""
run_case "豁免：owner/repo PR #25 不误报"   PASS "见 hairyf/electron-rs PR #25 的修复"  ""
h153="#$(printf '%d' 153)"; docs20="$(printf 'docs/%s' 20)"
run_case "边界：docs 路径加编号命中"         FAIL "详见 ${docs20} ${h153} 的说明"        "CARD"
h25b="#$(printf '%d' 25)"; onoff="$(printf 'on/%s' off)"
run_case "边界：on/off 加编号命中"           FAIL "开关 ${onoff} ${h25b}"                "CARD"

# 用户名（无词表默认失败+提示；--allow-no-username 放行；词表命中；样例用户名用明显的假词）
git -C "$T/repo" reset -q   # 清前面用例的 staged 残留，本段独立验证
printf '普通内容\n' > "$T/repo/user.txt"; git -C "$T/repo" add user.txt
out=$(cd "$T/repo" && bash "$UNDER_TEST" --cached 2>&1); rc=$?
if [ "$rc" -ne 0 ] && printf '%s' "$out" | grep -q "用户名检查未执行"; then ok "用户名：无词表默认失败且有未检查提示"; else bad "用户名：无词表（rc=$rc）"; fi
out=$(cd "$T/repo" && bash "$UNDER_TEST" --cached --allow-no-username 2>&1); rc=$?
if [ "$rc" = "0" ] && printf '%s' "$out" | grep -q "用户名检查未执行"; then ok "用户名：--allow-no-username 通过且仍有提示"; else bad "用户名：--allow-no-username（rc=$rc）"; fi
printf 'fixture_user\n' > "$T/uw.txt"
out=$(cd "$T/repo" && printf 'fixture_user 的目录\n' > user2.txt && git -C "$T/repo" add user2.txt && bash "$UNDER_TEST" --cached --username-file "$T/uw.txt" 2>&1); rc=$?
if [ "$rc" -ne 0 ] && printf '%s' "$out" | grep -q "USERNAME"; then ok "用户名：词表提供的用户名命中"; else bad "用户名：词表命中（rc=$rc）"; fi

# 回归门槛①：repo/ 三文件复制进临时仓库、git add 后真查（检测器读暂存区，管道喂法无效）
REPO2="$T/self-check-repo"; rm -rf "$REPO2"; git init -q "$REPO2"
for f in check-additions.sh test-check-additions.sh README.md; do cp "$HERE/$f" "$REPO2/$f"; done
git -C "$REPO2" add . 2>/dev/null
SELF_V=$(cd "$REPO2" && bash "$UNDER_TEST" --cached --allow-no-username 2>&1 | grep -cE ":(USERNAME|CARD|CREDENTIAL):")
echo "自检：repo/ 三文件命中=$SELF_V"
if [ "$SELF_V" = "0" ]; then ok "回归门槛①：repo/ 三文件当新增行 0 命中"; else bad "回归门槛①：三文件共命中 $SELF_V 处"; fi

# 灵敏度自检：故意在副本里放一行字面量，确认门槛①会失败（防门槛空跑回归）
printf '\u0023999 的卡号\n' > "$REPO2/inject.txt"
git -C "$REPO2" add inject.txt
INJ=$(cd "$REPO2" && bash "$UNDER_TEST" --cached --allow-no-username 2>&1 | grep -cE ":CARD:")
if [ "$INJ" -ge 1 ]; then ok "灵敏度自检：注入字面量后门槛确实失败"; else bad "灵敏度自检（门槛空跑，INJ=$INJ）"; fi
git -C "$REPO2" rm -q --cached inject.txt 2>/dev/null || true
# ② 主线最新提交——本轮改造后的三文件已含在最新提交里，应为 0 违规
LATEST=$(cd "${REPO_ROOT:-$HERE/..}" && git log -1 --format=%h)
out=$(cd "${REPO_ROOT:-$HERE/..}" && bash "$UNDER_TEST" "$LATEST^!" --allow-no-username 2>&1); rc=$?
VI=$(printf '%s' "$out" | grep -cE ":(USERNAME|CARD|CREDENTIAL):")
echo "门槛②：主线最新提交（$LATEST）命中数=$VI"
if [ "$rc" = "0" ] && [ "$VI" = "0" ]; then ok "回归门槛②：主线最新提交（$LATEST）0 违规"; else bad "回归门槛②：主线最新提交（$LATEST）命中 $VI 处（rc=$rc）——旧版夹具字面量属历史提交，新提交合入后归零"; fi

echo
echo "===== 自测结果：$PASS 过 / $FAIL 失败 ====="
[ "$FAIL" = "0" ] && echo "SELFTEST_ALL_OK" || echo "SELFTEST_HAS_FAILURE"
exit "$FAIL"
