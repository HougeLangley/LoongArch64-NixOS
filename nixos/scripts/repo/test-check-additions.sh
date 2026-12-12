#!/usr/bin/env bash
# test-check-additions.sh —— check-additions.sh 的自测：五类正反用例 + 对抗用例（含保留项不误报）。
# 在临时 git 仓库里构造样例文件并跑被测脚本，逐用例断言输出与退出码。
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

# 保留项（不误报）
run_case "保留项：坑 #N 不误报"         PASS "参考 坑 #12：旧内核启动黑屏"            ""
run_case "保留项：避坑 #N 不误报"       PASS "参考 避坑 #26：shell.json 写回问题"     ""
run_case "保留项：上游 issue 字样不误报" PASS "见 deepseek-ai/dsh-node-addon#12 的讨论" ""
run_case "普通文本不误报"               PASS "这是一行普通的更新说明"                  ""

# 看板卡号（命中）
run_case "看板卡号：#N 命中"            FAIL "接入位：#35 把 dsh-desktop 传进来"       "CARD"
run_case "看板卡号：卡 #N 命中"         FAIL "卡 #111 的修复记录"                     "CARD"
run_case "看板卡号：任务 #N 命中"       FAIL "任务 #190 的补扫"                       "CARD"
run_case "看板卡号：裸 #N 命中"         FAIL "本轮 #182 的清扫"                       "CARD"

# 凭证形态（命中）
run_case "凭证：ghp_ 前缀命中"          FAIL "token: ghp_0123456789abcdef0123456789abcdef12345678" "CREDENTIAL"
run_case "凭证：github_pat_ 命中"       FAIL "github_pat_11ABC0DEF2a1b2c3d4e5f6g7h8i9j0k1l2m3n3o4p5q6r7s8t9u0v1w2x3yz" "CREDENTIAL"
run_case "凭证：x-access-token 命中"    FAIL "https://x-access-token:secret@github.com/owner/repo" "CREDENTIAL"
run_case "凭证：user:token@host 命中"   FAIL "https://someuser:ghp_secret@github.com/owner/repo" "CREDENTIAL"
run_case "凭证：Authorization 头命中"   FAIL "Authorization: Bearer eyJhbGciOi"                       "CREDENTIAL"
run_case "凭证：password= 命中"         FAIL "password=hunter2"                                       "CREDENTIAL"

# 对抗用例（白砚 13:39–13:50 实测组）
run_case "对抗1：十六进制颜色 #102030 不误报"   PASS 'grad.addColorStop(0, "#102030");'   ""
run_case '对抗2：bash 参数长度 ${#1} 不误报'    PASS 'len=${#1}'                          ""
run_case "对抗3：带空格的上游 PR #25 不误报"    PASS "见 hairyf/electron-rs PR #25 的修复" ""
run_case "对抗4：pull 字样行内的卡号仍命中"     FAIL "#97：每日 git pull 一次部署树"       "CARD"
run_case "对抗5：issue 字样行内的卡号仍命中"    FAIL "处理 issue 时别忘了 #182 的清扫"     "CARD"
run_case "对抗6a：token= 形态命中"              FAIL "curl https://example.com/api?token=abc123def456" "CREDENTIAL"
run_case "对抗6b：私钥块命中"                   FAIL "-----BEGIN OPENSSH PRIVATE KEY-----"             "CREDENTIAL"

# 绝对路径（白名单外告警、白名单内不告警）
run_case "绝对路径：/tmp/ 命中告警"      WARN "检出路径 /tmp/nixos-check/ 为空"          "ABSPATH_WARN"
run_case "绝对路径：/home/用户 命中告警" WARN "部署树 /home/user1/nixos80/nixos"  "ABSPATH_WARN"
run_case "绝对路径：/srv 白名单内不告警" PASS "台账 /srv/unstable-build/manual.jsonl"    ""
run_case "绝对路径：/src 白名单内不告警" PASS "检出树 /srv/loongarch64nix-src/nixos"     ""
run_case "白名单：/nix/store 不告警"     PASS "依赖 /nix/store/xxx-liblol-0.1.11/preload" ""
run_case "白名单：/srv/unstable-build 不告警" PASS "台账 /srv/unstable-build/manual.jsonl" ""

# 超长行告警
LONG=$(printf 'x%.0s' $(seq 1 210))
run_case "超长行命中告警"               WARN "$LONG" "LONGLINE_WARN"

# 多行新增用例：命中在中间与末尾，行号必须逐行递增准确
printf '第一行普通\n第二行普通\n第三行 #201 的卡号\n第四行普通\n第五行 裸 #77 的卡号\n' > "$T/repo/multi.txt"
git -C "$T/repo" add multi.txt
out=$(cd "$T/repo" && bash "$UNDER_TEST" --cached --allow-no-username 2>&1)
L3=$(printf '%s' "$out" | grep -F "multi.txt:3:" | head -1)
L5=$(printf '%s' "$out" | grep -F "multi.txt:5:" | head -1)
if [ -n "$L3" ] && [ -n "$L5" ]; then ok "多行新增：命中在第 3、5 行且行号准确"; else bad "多行新增（L3=${L3:+有}${L3:-无} L5=${L5:+有}${L5:-无}）"; fi

# 新文件用例：命中在第 4 行，行号必须是 4（不是 1）
printf '一行\n二行\n三行\n四行 #88 的卡号\n' > "$T/repo/new.txt"
git -C "$T/repo" add new.txt
out=$(cd "$T/repo" && bash "$UNDER_TEST" --cached --allow-no-username 2>&1)
L4=$(printf '%s' "$out" | grep -F "new.txt:4:" | head -1)
if [ -n "$L4" ]; then ok "新文件：命中在第 4 行行号准确"; else bad "新文件行号（${L4:-无}）"; fi

# 用户名未检查（无词表）：默认失败并输出提示；--allow-no-username 时通过
git -C "$T/repo" reset -q; git -C "$T/repo" checkout -q . 2>/dev/null
printf '普通内容\n' > "$T/repo/user.txt"; git -C "$T/repo" add user.txt
out=$(cd "$T/repo" && bash "$UNDER_TEST" --cached 2>&1); rc=$?
if [ "$rc" -ne 0 ] && printf '%s' "$out" | grep -q "用户名检查未执行"; then ok "用户名：无词表默认失败且有未检查提示"; else bad "用户名：无词表（rc=$rc）"; fi
out=$(cd "$T/repo" && bash "$UNDER_TEST" --cached --allow-no-username 2>&1); rc=$?
if [ "$rc" = "0" ] && printf '%s' "$out" | grep -q "用户名检查未执行"; then ok "用户名：--allow-no-username 通过且仍有提示"; else bad "用户名：--allow-no-username（rc=$rc）"; fi
printf 'testuser1\n' > "$T/uw.txt"
out=$(cd "$T/repo" && printf 'testuser1 的目录\n' > sample.txt && git -C "$T/repo" add sample.txt && bash "$UNDER_TEST" --cached --username-file "$T/uw.txt" 2>&1); rc=$?
if [ "$rc" -ne 0 ] && printf '%s' "$out" | grep -q "USERNAME"; then ok "用户名：词表提供的用户名命中"; else bad "用户名：词表命中（rc=$rc）"; fi

echo
echo "===== 自测结果：$PASS 过 / $FAIL 失败 ====="
[ "$FAIL" = "0" ] && echo "SELFTEST_ALL_OK" || echo "SELFTEST_HAS_FAILURE"
exit "$FAIL"
