#!/usr/bin/env bash
# apply-local-chromium-google-entry.sh 的自测夹具：在一棵假的部署树（真的 git 仓库）里跑一遍，核对它写了什么、
# 能不能重复执行、--check 与参数检查对不对、防提交守卫管不管用。不需要 nix、不碰系统、不碰真的部署树。
# 用法：bash test-apply-local-chromium-google-entry.sh        （退出码 0 = 全部通过）
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
S="$HERE/apply-local-chromium-google-entry.sh"
T="$(mktemp -d)"; trap 'rm -rf "$T"; [ -z "$FAKE" ] || $FAKE' EXIT
pass=0; fail=0
ok()  { pass=$((pass+1)); echo "  ✓ $1"; }
bad() { fail=$((fail+1)); echo "  ✗ $1"; }
check() { if [ "$2" = "$3" ]; then ok "$1（退出码 $3）"; else bad "$1（期望退出码 $2，实际 $3）"; fi; }
has() {  # has <文本> <子串> <说明>：失败时把文本的开头带出来，方便定位
  if printf '%s' "$1" | grep -qF -- "$2"; then ok "$3"; else bad "$3（文本开头：$(printf '%s' "$1" | tr '\n' '|' | cut -c1-160)）"; fi
}
hasnot() { printf '%s' "$1" | grep -qF -- "$2" && bad "$3" || ok "$3"; }

bash -n "$S" || { echo "脚本语法不过"; exit 1; }
GIT="git -c user.name=夹具 -c user.email=fixture@example.invalid -c init.defaultBranch=master"
mkrepo() {
  rm -rf "$T/repo" "$T/remote.git"
  mkdir -p "$T/repo/nixos/modules"
  printf '{ config, pkgs, lib, ... }:\n\n{\n  imports = [\n    ./hardware-configuration.nix\n    ./modules/users.nix\n  ];\n\n  system.stateVersion = "27.05";\n}\n' > "$T/repo/nixos/configuration.nix"
  printf '{ ... }:\n{\n  userName = "user";\n  adminKeys = [ ];\n}\n' > "$T/repo/nixos/modules/users.nix"
  ( cd "$T/repo" && $GIT init -q && $GIT add -A && $GIT commit -qm "base" )
  $GIT init -q --bare "$T/remote.git"
  ( cd "$T/repo" && $GIT remote add origin "$T/remote.git" && $GIT push -q origin master 2>/dev/null )
}
h32() { printf '%s%s' "$(printf 'a%.0s' $(seq 1 $((32 - ${#1}))))" "$1"; }   # 32 位的假哈希：前面全是 a，结尾换成给定字符
G="/nix/store/$(h32 0)-chromium-unwrapped-158.0.8127.107"
SB="/nix/store/$(h32 1)-chromium-unwrapped-158.0.8127.107-sandbox"
N="$T/repo/nixos"; MOD="$N/modules/local-chromium-google.nix"
# 替身路径必须「名字足够长」：清理命令只认这三个确切路径，这里先确认它们确实是完整的商店路径
for p in "$G" "$SB"; do
  case "$p" in
    /nix/store/*-chromium-unwrapped-*.*.*|/nix/store/*-chromium-unwrapped-*.*.*-sandbox) ;;
    *) echo "夹具内部错误：替身路径不像完整的商店路径，中止（不执行任何清理）：$p"; trap - EXIT; rm -rf "$T"; exit 1;;
  esac
done
# 清理只删「本夹具自己建的那几个确切的替身路径」，绝不由变量去推导父目录：2026-12-11 的教训——曾写成
# rm -rf ${SB%/*}，对一个只有一层名字的商店路径来说它等于 rm -rf /nix/store。当时没出事纯属侥幸（那一串被当成了
# 一个不存在的命令名，而且台式机的商店是只读挂载）。FAKE 里只允许出现确切路径，并且只作为一条 rm 命令的参数。
FAKE=""
if mkdir -p "$G/libexec/chromium" "$SB/bin" 2>/dev/null; then
  : > "$G/libexec/chromium/chromium"; chmod +x "$G/libexec/chromium/chromium"
  : > "$SB/bin/__chromium-suid-sandbox"; chmod +x "$SB/bin/__chromium-suid-sandbox"
  FAKE="rm -rf -- \"$G\" \"$SB\""
else
  export CHROMIUM_ENTRY_SKIP_EXIST_CHECK=1
  # 没有 /nix/store 时，setuid 助手用一个假文件代替（脚本读它的内容做 base64）
  printf 'fake suid helper for the fixture\n' > "$T/fake-suid-helper"
  export CHROMIUM_ENTRY_SUID_HELPER_FILE="$T/fake-suid-helper"
fi
run() { "$S" "$N" "$@"; }

echo "== T1 第一次执行：回收根之外的三样都写了（模块、导入、打算添加条目 + 守卫钩子）"
mkrepo
out="$(run "$G" "$SB" 2>&1)"; rc=$?
[ "$rc" = 0 ] || { echo "$out" | head -20; }
[ "$rc" = 0 ] && ok "执行成功" || bad "执行失败（退出码 $rc）"
[ -f "$MOD" ] && ok "模块文件已写出" || bad "模块文件没有写出"
M="$(cat "$MOD" 2>/dev/null)"
has "$M" "google = \"$G\";" "模块里按字符串钉着带凭证包的商店路径（纯求值只认字符串，不认路径字面量）"
has "$M" "sandbox = \"$SB\";" "模块里按字符串钉着配套 sandbox 输出的商店路径"
hasnot "$M" "google = /nix/store" "没有把商店路径写成路径字面量（纯求值会拒绝）"
has "$M" 'Exec=@OUT@/bin/chromium-google %U' "入口命令是入口包里的启动脚本（输出目录用占位符，构建时替换）"
has "$M" 'sed -i "s|@OUT@|$out|g"' "构建时把占位符换成输出目录"
hasnot "$M" 'Exec=$out' "入口文件模板里没有直接写 \$out（here-document 带引号时它不会被展开——第一次切换就栽在这里）"
has "$M" 'Name[zh_CN]=Chromium（Google 登录）' "菜单名称"
has "$M" 'exec "'"$G"'/libexec/chromium/chromium" --disable-seccomp-filter-sandbox "$@"' "启动脚本执行带凭证包的主程序，只关掉 seccomp-BPF 这一层沙箱"
has "$M" 'export CHROME_DEVEL_SANDBOX="/run/wrappers/bin/chromium-suid-sandbox"' "启动脚本指向系统装的 setuid 沙箱助手"
hasnot "$M" "--no-sandbox" "没有用 --no-sandbox（那等于没有浏览器沙箱）"
has "$M" 'security.wrappers.${suidHelper}' "模块里声明了 setuid 沙箱助手（名字来自变量）"
has "$M" 'source = "${suidHelperPkg}/bin/__chromium-suid-sandbox";' "包装程序的来源是本地还原出来的那份助手（真实的构建产物，完整性检查能过）"
has "$M" '| base64 -d > "$out/bin/__chromium-suid-sandbox"' "助手的内容按 base64 写在模块里、构建时还原"
has "$M" '| sha256sum -c' "还原后校验 sha256"
has "$M" "if grep -qE '@[A-Z_]+@" "占位符检查用 if（放在脚本末尾的「grep … && { …; }」会在没匹配时让构建以退出码 1 结束）"
hasnot "$M" "exit 1; }" "没有把「&& { …; exit 1; }」放在构建脚本末尾"
hasnot "$M" 'source = "${sandbox}/bin/__chromium-suid-sandbox"' "没有把纯字符串路径当包装程序的来源（完整性检查在沙箱里看不到它）"
if [ "${CHROMIUM_ENTRY_SKIP_EXIST_CHECK:-}" != 1 ]; then
  b="$(grep -oE 'printf .%s. ."@?[A-Za-z0-9+/=]{8,}"' "$MOD" | head -n 1 | grep -oE '"[A-Za-z0-9+/=]{8,}"' | tr -d '"')"
  [ "$(printf '%s' "$b" | base64 -d | sha256sum | cut -d' ' -f1)" = "$(sha256sum "$SB/bin/__chromium-suid-sandbox" | cut -d' ' -f1)" ] && ok "模块里的 base64 还原出来就是 sandbox 输出里的助手（逐字节一致）" || bad "模块里的 base64 与助手不一致"
fi
has "$M" 'xdg.mime.defaultApplications' "模块里声明了系统级默认应用"
has "$M" '"x-scheme-handler/http" "x-scheme-handler/https"' "网页地址两类指向入口"
has "$M" '"text/html"' "网页文件指向入口"
has "$M" 'Actions=new-window;new-private-window;' "入口文件带两个动作"
has "$M" "<<'WRAP'" "启动脚本的 here-document 带引号（否则构建时 \"\$@\" 会被展开成空字符串，实测会让入口起来就崩）"
hasnot "$M" 'home-manager.users' "没有用 home-manager 接管使用者的默认应用文件（那会冲掉别的关联）"
grep -qF 'environment.systemPackages = [ entry ];' "$MOD" && ok "入口包装进了系统软件列表" || bad "入口包装进了系统软件列表"
hasnot "$M" "@GOOGLE@\|@SANDBOX@\|@DESKTOP_ID@\|@SUID_HELPER@" "模板里的占位符都已替换"
sed -n '5p' "$N/configuration.nix" | grep -qF "./modules/local-chromium-google.nix" && ok "导入这一行加在 imports 列表的第一项之后" || bad "导入这一行的位置不对"
grep -qF "./hardware-configuration.nix" "$N/configuration.nix" && grep -qF "./modules/users.nix" "$N/configuration.nix" && ok "原有的导入项都还在" || bad "原有的导入项被弄坏了"
ls "$N"/*.bak* 2>/dev/null | grep -q . && bad "留下了备份文件" || ok "没有留下备份文件"

echo "== T2 让 Nix 看得见、又提交不出去"
( cd "$T/repo" && git ls-files --error-unmatch -- nixos/modules/local-chromium-google.nix >/dev/null 2>&1 ) && ok "git 里有这个模块的「打算添加」条目（Nix 看得见它）" || bad "git 里没有「打算添加」条目"
( cd "$T/repo" && [ -z "$(git diff --cached --name-only -- nixos/modules/local-chromium-google.nix)" ] ) && ok "模块的内容没有进暂存区" || bad "模块内容进了暂存区"
for h in pre-commit pre-push; do grep -qF "K100-GUARD" "$T/repo/.git/hooks/$h" 2>/dev/null && ok "装了本地钩子 $h（防提交守卫）" || bad "没有装钩子 $h"; done
( cd "$T/repo" && $GIT commit -qam "夹具：想连模块一起提交" 2>"$T/commit.err" ) && bad "commit -a 没被拒绝" || ok "commit -a 被钩子拒绝"
has "$(cat "$T/commit.err")" "拒绝提交" "拒绝的理由写清楚了（含带凭据 chromium 的商店路径）"
has "$(cat "$T/commit.err")" "撤销暂存" "告诉了怎么撤销"
( cd "$T/repo" && git ls-tree -r --name-only HEAD | grep -qx "nixos/modules/local-chromium-google.nix" ) && bad "模块进了提交历史" || ok "模块没有进提交历史"
echo "夹具的无关改动" > "$T/repo/nixos/unrelated.txt"
( cd "$T/repo" && $GIT add nixos/unrelated.txt && $GIT commit -qm "夹具：无关提交" && $GIT push -q origin master 2>/dev/null ) && ok "无关的提交与推送照常（钩子不碍事）" || bad "无关提交或推送被误拦"
( cd "$T/repo" && git add nixos/modules/local-chromium-google.nix && $GIT commit -q --no-verify -m "夹具：强行提交模块" )
( cd "$T/repo" && $GIT push origin master 2>"$T/push.err" ) && bad "带着模块的提交被推走了" || ok "带着模块的提交推不出去（pre-push 守卫）"
has "$(cat "$T/push.err")" "拒绝推送" "拒绝的理由写清楚了"
( cd "$T/repo" && git reset -q --hard HEAD~1 )

echo "== T3 --check：都在 → 0；缺一样 → 1"
run "$G" "$SB" >/dev/null 2>&1   # 上一段动过仓库，先让它回到「都在」
run "$G" "$SB" --check >/dev/null 2>&1; check "都在" 0 "$?"
cp "$MOD" "$T/mod.bak"; rm "$MOD"
out="$(run "$G" "$SB" --check 2>&1)"; check "模块被删掉后" 1 "$?"; has "$out" "没有 $MOD" "指出模块不在"
cp "$T/mod.bak" "$MOD"
cp "$N/configuration.nix" "$T/conf.bak"; sed -i '/local-chromium-google/d' "$N/configuration.nix"
out="$(run "$G" "$SB" --check 2>&1)"; check "导入被去掉后" 1 "$?"; has "$out" "没有导入" "指出没导入"
cp "$T/conf.bak" "$N/configuration.nix"
rm -f "$T/repo/.git/hooks/pre-commit"
out="$(run "$G" "$SB" --check 2>&1)"; check "守卫钩子被删掉后" 1 "$?"; has "$out" "没有防提交守卫" "指出钩子里没有守卫"
( cd "$T/repo" && git add nixos/modules/local-chromium-google.nix )
out="$(run "$G" "$SB" --check 2>&1)"; check "模块被完整暂存后" 1 "$?"; has "$out" "撤销" "告诉了怎么撤销"
( cd "$T/repo" && git reset -q -- nixos/modules/local-chromium-google.nix )
cp "$MOD" "$T/mod.bak"; sed -i "s|$G|/nix/store/$(h32 3)-chromium-unwrapped-158.0.8127.107|" "$MOD"
out="$(run "$G" "$SB" --check 2>&1)"; check "模块里的路径不对（换过构建）" 1 "$?"
cp "$T/mod.bak" "$MOD"

echo "== T4 重复执行：结果不变（幂等）"
mkrepo; run "$G" "$SB" >/dev/null 2>&1
a="$(cat "$MOD" "$N/configuration.nix" "$T/repo/.git/hooks/pre-commit" "$T/repo/.git/hooks/pre-push" | sha256sum)"
run "$G" "$SB" >/dev/null 2>&1; b="$(cat "$MOD" "$N/configuration.nix" "$T/repo/.git/hooks/pre-commit" "$T/repo/.git/hooks/pre-push" | sha256sum)"
[ "$a" = "$b" ] && ok "执行两次与执行一次的结果相同" || bad "执行两次结果不同（不幂等）"
[ "$(grep -c "local-chromium-google" "$N/configuration.nix")" = 1 ] && ok "导入这一行只有一条" || bad "导入这一行重复了"
[ "$(grep -c "K100-GUARD" "$T/repo/.git/hooks/pre-commit")" = 1 ] && ok "钩子里的守卫没有重复追加" || bad "钩子里的守卫重复了"

echo "== T5 换了带凭证包的路径：模块跟着更新，--check 认新的"
G2="/nix/store/$(h32 2)-chromium-unwrapped-158.0.8127.108"
if mkdir -p "$G2/libexec/chromium" 2>/dev/null; then : > "$G2/libexec/chromium/chromium"; FAKE="${FAKE:+$FAKE \"$G2\"}"; [ -n "$FAKE" ] || FAKE="rm -rf -- \"$G2\""; fi
run "$G" "$SB" --check >/dev/null 2>&1; check "旧路径时" 0 "$?"
run "$G2" "$SB" >/dev/null 2>&1; check "换成新路径执行" 0 "$?"
run "$G2" "$SB" --check >/dev/null 2>&1; check "新路径检查通过" 0 "$?"
run "$G" "$SB" --check >/dev/null 2>&1; check "再拿旧路径去检查：不通过" 1 "$?"
run "$G" "$SB" >/dev/null 2>&1

echo "== T6 参数不对：拒绝"
mkrepo
run /etc/hostname "$SB" >/dev/null 2>&1; check "不是商店路径" 2 "$?"
run "$G" "$G" >/dev/null 2>&1; check "sandbox 参数不是 -sandbox 结尾" 2 "$?"
run "$T/没有这个目录/x" "$G" "$SB" >/dev/null 2>&1; check "部署目录不存在" 2 "$?"
run "$G" "$SB" extra >/dev/null 2>&1; check "参数太多" 2 "$?"
out="$(run "$G" 2>&1)"; check "不带 sandbox 参数：拒绝（否则只能 --no-sandbox）" 2 "$?"; has "$out" "必需" "说明了 sandbox 参数是必需的"
if [ "${CHROMIUM_ENTRY_SKIP_EXIST_CHECK:-}" = 1 ]; then ok "（本机没有 /nix/store；「商店里没有这个输出时拒绝」在台式机或笔记本上测）"; else
  run "/nix/store/$(h32 9)-chromium-unwrapped-158.0.8127.107" "$SB" >/dev/null 2>&1; check "商店里没有这个输出" 2 "$?"
fi
"$S" >/dev/null 2>&1; check "不给参数" 2 "$?"
run --help >/dev/null 2>&1; check "--help" 0 "$?"
h="$(run --help 2>&1)"
{ printf '%s' "$h" | head -n 1 | grep -q "^给台式机装" && printf '%s' "$h" | grep -qF -- "--set-user-default" && ! printf '%s' "$h" | grep -qF 'MARK="K100-GUARD'; } && ok "--help 从说明第一行打印到用法示例为止" || bad "--help 的范围不对（共 $(printf '%s' "$h" | wc -l) 行）"
"$S" --check >/dev/null 2>&1; check "只给 --check 不给路径" 2 "$?"

echo "== T7 使用者一级的默认浏览器：从 users.nix 读到用户名时提示切换后怎么改；入口还没装进系统时拒绝执行"
out="$(run "$G" "$SB" 2>&1)"; has "$out" "使用者：user" "提示里带着从 users.nix 读到的用户名"
out="$(CHROMIUM_ENTRY_SYSTEM_DIR="$T/空目录" run "$G" "$SB" --set-user-default 2>&1)"; rc=$?
check "入口没装进系统时拒绝" 2 "$rc"; has "$out" "当前系统里还没有 chromium-google.desktop" "说明要先切换"

echo "== T8 没有写进公开仓库的任何东西"
hasnot "$(cat "$S")" "client_secret *=" "脚本里没有凭证赋值"
printf '%s' "$(cat "$S")" | grep -qE "/nix/store/[0-9a-z]{32}-chromium-unwrapped" && bad "脚本里写了 chromium-unwrapped 的商店路径（路径应当是参数传进来的）" || ok "脚本里没有任何 chromium-unwrapped 商店路径的字面量（路径是参数传进来的）"

echo
echo "通过 $pass 项，失败 $fail 项"
[ "$fail" -eq 0 ]
