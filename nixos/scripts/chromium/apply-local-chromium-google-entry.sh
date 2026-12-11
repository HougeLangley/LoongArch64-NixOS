#!/usr/bin/env bash
# 给台式机装「带 Google 登录的 chromium」的应用菜单入口，并把它设成默认浏览器（#100）。
# 入口配置只放在部署树里不入库的本地模块中——参照本地身份回填（nixos/scripts/apply-local-identity.sh）的做法。
#
# 为什么要有它：Human 的决定——带个人凭证的 chromium 只装在他自己的台式机上，不发布到分发服务器；并且它是台式机
# 的默认浏览器。所以带凭证包的商店路径和入口配置都不能进公开仓库。做法是往部署树里放一个不入库的模块文件，再在
# nixos/configuration.nix 的 imports 里加一行（对已跟踪文件的本地修改，和身份回填一样；每次同步部署树之后重跑本脚本）。
#
# 不带选项时做四件事，都可以重复执行：
#   ① 给带凭证包和配套 sandbox 输出各加一个回收根（/nix/var/nix/gcroots/chromium-google、chromium-google-sandbox），
#      垃圾回收不会清掉它们。sandbox 输出若不在本机商店里，先从二进制缓存拉取（只是下载，不是编译）。
#      为什么不靠「被系统闭包引用」：nixos-rebuild 和部署门槛的核对都是纯求值，纯求值不允许在 Nix 文件里写
#      /nix/store/… 的路径字面量（builtins.storePath、fetchClosure 也被禁），所以在模块里引用不了它们的依赖关系。
#   ② 写 <nix/>modules/local-chromium-google.nix：一个模块——一个很小的入口包（启动脚本 + .desktop 文件）、
#      一个 setuid 沙箱助手（security.wrappers）、系统级的默认应用设置。路径都按字符串写。
#   ③ 在 <nix/>configuration.nix 的 imports 里加上这个模块（已有就不重复加）。
#   ④ 让 Nix 看得见这个模块，同时防止它被提交出去：在 git 里记一个「打算添加」的空条目（git add -N；git status 里
#      显示成「 A」，这是有意的），并装两个本地钩子（.git/hooks/pre-commit、pre-push，不入库）：模块一旦被暂存、
#      或出现在待推送的提交里，就拒绝并说明怎么撤销（实测：git commit -a 被拒、无关提交照常、强行提交后 push 被拒）。
# 另有两个选项：
#   --check               只检查上面几样在不在，不写任何东西（回收根、模块、导入、打算添加条目、钩子、setuid 助手）
#   --set-user-default    切换之后跑：把使用者自己那一层的默认浏览器也指到这个入口（见下面「默认浏览器」）
#
# 沙箱（2026-12-11 在台式机上实测，这份构建的两个问题）：
#   ① 直接地带沙箱启动会在 sandbox::SetuidSandboxHost::GetSandboxBinaryPath() 里以 SIGILL 崩掉（带沙箱的启动方式都崩，
#      --version 除外）；--no-sandbox 能起，但那等于没有浏览器沙箱。
#   ② 给它 setuid 沙箱助手（CHROME_DEVEL_SANDBOX）之后能起，但沙箱子进程被 seccomp-BPF 策略杀掉
#      （seccomp-bpf failure in syscall nr=0xde（mmap）…）：这个构建的龙芯 seccomp 策略有缺陷。
#   所以入口的做法是：模块里声明一个 setuid 沙箱助手（root 所有、4755），启动脚本设 CHROME_DEVEL_SANDBOX 指向它，
#   并加 --disable-seccomp-filter-sandbox——保留第一层沙箱（渲染进程仍在独立的网络/PID/IPC 命名空间里），只关掉
#   有缺陷的 seccomp-BPF 这一层。这是知情取舍；真正的修法在龙芯移植版的 seccomp 策略。
#
# 默认浏览器：系统级（/etc/xdg/mimeapps.list）由这个模块声明；但使用者自己 ~/.config/mimeapps.list 里的设置优先于
# 系统级，而那个文件是桌面自己维护的普通文件（里面有 Telegram、Kate、DSH 等别的关联）。所以不用 home-manager
# 整个接管它（会把别的关联冲掉），而是切换之后用 xdg-mime 以使用者身份只改网页地址与网页文件这三类。
#
# 它不做的事：不构建、不切换系统（切换走部署门槛，见 docs/22-deploy-gate.md）、不往公开仓库写任何东西。
# 本脚本不接触凭证文件，也不打印任何凭证值——它处理的只是商店路径。
#
# 用法：
#   apply-local-chromium-google-entry.sh <部署树里的 nix/ 目录> <带凭证 chromium 输出的商店路径> <配套 sandbox 输出的商店路径>
#   apply-local-chromium-google-entry.sh … --check
#   apply-local-chromium-google-entry.sh … --set-user-default
# 例：
#   bash apply-local-chromium-google-entry.sh /root/nixos-git/nixos \
#        /nix/store/<哈希>-chromium-unwrapped-158.0.8127.107 /nix/store/<哈希>-chromium-unwrapped-158.0.8127.107-sandbox
set -euo pipefail
usage() { local n; n="$(grep -n '^set -euo pipefail' "$0" | head -n 1 | cut -d: -f1)"; sed -n "2,$((n - 1))p" "$0" | sed 's/^# \{0,1\}//'; }
die() { echo "✗ $*" >&2; exit 2; }

CHECK=0; SETUSER=0; args=()
for a in "$@"; do
  case "$a" in
    --check) CHECK=1;;
    --set-user-default) SETUSER=1;;
    -h|--help) usage; exit 0;;
    --) ;;
    -*) die "不认识的参数：$a（用 --help 看用法）";;
    *) args+=("$a");;
  esac
done
[ "${#args[@]}" -eq 3 ] || { usage >&2; die "需要 3 个位置参数（配套 sandbox 输出的路径是必需的：没有它，这份构建只能以 --no-sandbox 启动）"; }
NIXDIR="${args[0]}"; GOOGLE="${args[1]}"; SANDBOX="${args[2]}"
# 自测夹具在没有 /nix/store 的机器上跑：设 CHROMIUM_ENTRY_SKIP_EXIST_CHECK=1 跳过「输出在不在本机商店里」一类的检查（生产上不要设）
SKIP="${CHROMIUM_ENTRY_SKIP_EXIST_CHECK:-}"

[ -f "$NIXDIR/configuration.nix" ] || die "$NIXDIR 里没有 configuration.nix——第一个参数应是部署树里的 nix/ 目录"
# 注意版本号有四段（158.0.8127.107），不是三段
[[ "$GOOGLE" =~ ^/nix/store/[0-9a-z]{32}-chromium-unwrapped-[0-9]+(\.[0-9]+)+$ ]] \
  || die "第二个参数应形如 /nix/store/<哈希>-chromium-unwrapped-158.0.8127.107，收到：$GOOGLE"
[[ "$SANDBOX" =~ ^/nix/store/[0-9a-z]{32}-chromium-unwrapped-[0-9]+(\.[0-9]+)+-sandbox$ ]] \
  || die "第三个参数应形如 /nix/store/<哈希>-chromium-unwrapped-158.0.8127.107-sandbox，收到：$SANDBOX"
if [ "$SKIP" != 1 ]; then
  [ -x "$GOOGLE/libexec/chromium/chromium" ] || die "本机商店里没有 $GOOGLE（或里面没有 libexec/chromium/chromium）"
fi

ROOT="$(cd "$NIXDIR/.." && pwd)"
GCROOTS=/nix/var/nix/gcroots
ROOT_MAIN="$GCROOTS/chromium-google"               # 指向带凭证的 chromium 输出
ROOT_SANDBOX="$GCROOTS/chromium-google-sandbox"    # 指向配套 sandbox 输出
MOD_REL="nixos/modules/local-chromium-google.nix"
MOD="$NIXDIR/modules/local-chromium-google.nix"
DESKTOP_ID="chromium-google.desktop"
SUID_HELPER="chromium-suid-sandbox"                 # security.wrappers 里的名字 → /run/wrappers/bin/<名字>
IMPORT_LINE='    ./modules/local-chromium-google.nix # 本地入口：带 Google 登录的 chromium（不入库；由 nixos/scripts/chromium/apply-local-chromium-google-entry.sh 维护）'
MARK="K100-GUARD-v2"   # 守卫逻辑改了就换标记：旧块会被当作「没有守卫」而追加新块（旧块无害）
# 使用者是谁：从部署树 modules/users.nix 的 userName 读（公开仓库里是占位的 user，本地身份回填后才是真名）
USER_NAME="$(sed -nE 's/^[[:space:]]*userName[[:space:]]*=[[:space:]]*"([^"]*)";.*/\1/p' "$NIXDIR/modules/users.nix" 2>/dev/null | head -n 1 || true)"

hook_block() {  # hook_block <pre-commit|pre-push>：输出一段带标记的守卫
  case "$1" in
    pre-commit) cat <<HOOK
# ---- $MARK（apply-local-chromium-google-entry.sh）：防止把带凭据 chromium 的本地入口模块提交出去（#100）----
K100_MOD="$MOD_REL"
if git diff --cached --name-only -- "\$K100_MOD" 2>/dev/null | grep -qx "\$K100_MOD"; then
  echo "拒绝提交：\$K100_MOD 是本地文件（含带凭据 chromium 的商店路径），不能进仓库。撤销暂存：git reset -q -- \$K100_MOD" >&2
  exit 1
fi
HOOK
    ;;
    pre-push)   cat <<HOOK
# ---- $MARK（apply-local-chromium-google-entry.sh）：防止把带凭据 chromium 的本地入口模块推送出去（#100）----
K100_MOD="$MOD_REL"
if [ -n "\$(git log --oneline --branches --not --remotes -- "\$K100_MOD" 2>/dev/null)" ]; then
  echo "拒绝推送：有待推送的提交包含 \$K100_MOD（本地文件，含带凭据 chromium 的商店路径）。请先把那个提交撤掉或改掉。" >&2
  exit 1
fi
HOOK
    ;;
  esac
}

check() {
  local ok=0
  if [ "$SKIP" != 1 ]; then
    { [ -e "$ROOT_MAIN" ] && [ "$(readlink -f "$ROOT_MAIN")" = "$GOOGLE" ]; } || { echo "✗ 回收根 $ROOT_MAIN 不存在或不是指向 $GOOGLE（一次垃圾回收就会清掉带凭证的 chromium）"; ok=1; }
    { [ -e "$ROOT_SANDBOX" ] && [ "$(readlink -f "$ROOT_SANDBOX")" = "$SANDBOX" ]; } || { echo "✗ 回收根 $ROOT_SANDBOX 不存在或不是指向 $SANDBOX"; ok=1; }
    [ -x "/run/wrappers/bin/$SUID_HELPER" ] || { echo "✗ /run/wrappers/bin/$SUID_HELPER 不存在（还没切换，或模块没被导入）"; ok=1; }
  fi
  [ -f "$MOD" ] || { echo "✗ 没有 $MOD"; ok=1; }
  grep -qF "$GOOGLE" "$MOD" 2>/dev/null || { echo "✗ 模块里没有指向 $GOOGLE"; ok=1; }
  grep -qF "$SANDBOX" "$MOD" 2>/dev/null || { echo "✗ 模块里没有指向配套 sandbox 输出 $SANDBOX"; ok=1; }
  grep -qF "./modules/local-chromium-google.nix" "$NIXDIR/configuration.nix" 2>/dev/null || { echo "✗ $NIXDIR/configuration.nix 没有导入这个模块"; ok=1; }
  git -C "$ROOT" ls-files --error-unmatch -- "$MOD_REL" >/dev/null 2>&1 || { echo "✗ git 里没有这个模块的「打算添加」条目（Nix 看不见它）"; ok=1; }
  if git -C "$ROOT" diff --cached --name-only -- "$MOD_REL" 2>/dev/null | grep -qx "$MOD_REL"; then
    echo "✗ 这个模块被完整地暂存了，会被提交！先撤销：git -C $ROOT reset -q -- $MOD_REL"; ok=1
  fi
  for h in pre-commit pre-push; do
    grep -qF "$MARK" "$ROOT/.git/hooks/$h" 2>/dev/null || { echo "✗ 钩子 $h 里没有防提交守卫（$ROOT/.git/hooks/$h）"; ok=1; }
  done
  if [ "$ok" = 0 ]; then
    echo "✓ 本地入口已就位：回收根在、模块在、已导入、git 里有「打算添加」条目、两个守卫钩子在${SKIP:+（夹具模式：没查回收根与 setuid 助手）}"
  else
    echo "→ 运行本脚本（不带选项）补齐"
  fi
  return "$ok"
}

set_user_default() {  # 切换之后跑：把使用者自己那一层的默认浏览器指到这个入口，只改网页地址与网页文件相关的类型
  local uid home mf envs
  # 自测夹具用 CHROMIUM_ENTRY_SYSTEM_DIR 指向一个空目录，让这里走「入口还没装」的分支（生产上不要设）
  [ -e "${CHROMIUM_ENTRY_SYSTEM_DIR:-/run/current-system/sw}/share/applications/$DESKTOP_ID" ] \
    || die "当前系统里还没有 $DESKTOP_ID——先经部署门槛切换，再跑 --set-user-default"
  [ -n "$USER_NAME" ] || die "没能从 $NIXDIR/modules/users.nix 读到 userName（本地身份回填了吗？）"
  id "$USER_NAME" >/dev/null 2>&1 || die "本机没有用户 $USER_NAME"
  uid="$(id -u "$USER_NAME")"
  home="$(getent passwd "$USER_NAME" | cut -d: -f6)"
  envs=(env "HOME=$home" "USER=$USER_NAME" "XDG_RUNTIME_DIR=/run/user/$uid" PATH=/run/current-system/sw/bin)
  mf="$home/.config/mimeapps.list"
  if [ -f "$mf" ]; then cp -a "$mf" "$mf.bak-before-chromium-google-$(date +%Y%m%d)"; chown "$USER_NAME" "$mf".bak-before-chromium-google-* 2>/dev/null || true; fi
  runuser -u "$USER_NAME" -- "${envs[@]}" xdg-mime default "$DESKTOP_ID" x-scheme-handler/http
  runuser -u "$USER_NAME" -- "${envs[@]}" xdg-mime default "$DESKTOP_ID" x-scheme-handler/https
  runuser -u "$USER_NAME" -- "${envs[@]}" xdg-mime default "$DESKTOP_ID" text/html
  echo "使用者一级的默认浏览器已指向 $DESKTOP_ID（只改了 http、https、text/html 三类；原文件备份为 $mf.bak-before-chromium-google-<日期>）："
  for t in x-scheme-handler/http x-scheme-handler/https text/html; do
    printf '  xdg-mime query default %-24s → %s\n' "$t" "$(runuser -u "$USER_NAME" -- "${envs[@]}" xdg-mime query default "$t")"
  done
  printf '  xdg-settings get default-web-browser      → %s\n' "$(runuser -u "$USER_NAME" -- "${envs[@]}" xdg-settings get default-web-browser)"
}

if [ "$CHECK" = 1 ]; then check; exit $?; fi
if [ "$SETUSER" = 1 ]; then set_user_default; exit $?; fi

export NIX_CONFIG="${NIX_CONFIG:-} experimental-features = nix-command flakes"
# ① 回收根：两个输出都要先在本机商店里才加得了根；不在就先从缓存拉取（nix-store -r 只会下载或报告失败，
#    不会触发本地构建——这两个路径的派生项在别的机器上，本机没有它们的构建能力）
gc_root() {  # gc_root <根路径> <商店路径>
  local root="$1" path="$2"
  [ -e "$path" ] || { echo "   $path 不在本机商店里，先从缓存拉取…"; nix-store -r "$path" >/dev/null || die "拉不到 $path（缓存里没有，或网络不通）"; }
  if [ -e "$root" ] && [ "$(readlink -f "$root")" = "$path" ]; then echo "① 回收根 $root 已经指向 ${path##*/}，不用改"; return; fi
  mkdir -p "$GCROOTS"
  nix-store --add-root "$root" -r "$path" >/dev/null
  echo "① 已加回收根 $root → ${path##*/}"
}
if [ "$SKIP" = 1 ]; then
  echo "① （夹具模式）跳过回收根"
else
  gc_root "$ROOT_MAIN" "$GOOGLE"
  gc_root "$ROOT_SANDBOX" "$SANDBOX"
  [ -e "$SANDBOX/bin/__chromium-suid-sandbox" ] || die "$SANDBOX 里没有 bin/__chromium-suid-sandbox（这不是 chromium 的 sandbox 输出）"
fi

# ② 模块
mkdir -p "$NIXDIR/modules"
tmp="$(mktemp "$NIXDIR/modules/.local-chromium-google.XXXXXX")"
trap 'rm -f "$tmp"' EXIT
cat > "$tmp" <<'NIXEOF'
# 本地模块（不入库）：给台式机装「带 Google 登录的 chromium」的应用菜单入口，并设成默认浏览器。
# 由 nixos/scripts/chromium/apply-local-chromium-google-entry.sh 生成，别手改（重跑脚本即可）。
#
# 为什么不入库：Human 的决定——带个人凭证的 chromium 只装在他自己的台式机上，不发布到分发服务器。
# 带凭证包的商店路径只应出现在这里和台式机自己的商店里。
#
# 做了什么：
#   - environment.systemPackages 里加一个很小的入口包（启动脚本 + .desktop 文件）。启动脚本、图标、菜单命令里按
#     字符串写着下面两个商店路径。不能写成路径字面量（纯求值不允许），所以带凭证的 chromium 靠脚本加的两个回收根
#     （/nix/var/nix/gcroots/chromium-google、chromium-google-sandbox）保住不被垃圾回收。
#   - security.wrappers：一个 setuid 沙箱助手（内容按 base64 写在模块里、构建时还原，原因见模块里的注释）。这份构建只会走 setuid 沙箱这一条路；它的 seccomp-BPF 策略又有缺陷，
#     所以启动脚本设 CHROME_DEVEL_SANDBOX 指向这个助手，并加 --disable-seccomp-filter-sandbox（保留第一层沙箱）。
#   - xdg.mime.defaultApplications：系统级的默认浏览器指向这个入口。使用者自己 ~/.config/mimeapps.list 里的设置
#     优先于系统级，那部分切换之后由脚本的 --set-user-default 以使用者身份改（不用 home-manager 整个接管那个文件）。
{ pkgs, lib, ... }:

let
  # 带凭证的 chromium 输出（chromium-unwrapped：没有 bin/，主程序在 libexec/chromium/chromium）
  google = "@GOOGLE@";
  # 配套的 sandbox 输出：里面是 setuid 沙箱助手 bin/__chromium-suid-sandbox
  sandbox = "@SANDBOX@";
  suidHelper = "@SUID_HELPER@";
  # setuid 沙箱助手：这里把它的内容按 base64 写进来，在构建时还原成文件。为什么不直接引用 sandbox 输出里的那个文件：
  # 纯求值下这个路径只能是字符串（没有依赖上下文），系统构建里的「包装程序完整性检查」在沙箱里看不到它；
  # 还原成本地生成的文件后，包装程序的来源就是一个真实的构建产物，检查能过。助手本身是公开的 chromium 源码
  # 编出来的（和 nixpkgs 给普通 chromium 装的是同一种东西），不是凭证；原始文件由回收根保护着以备核对。
  suidHelperPkg = pkgs.runCommandNoCC "chromium-suid-sandbox"
    {
      preferLocalBuild = true;
      allowSubstitutes = false;
    }
    ''
      mkdir -p "$out/bin"
      printf '%s' "@SUID_B64@" | base64 -d > "$out/bin/__chromium-suid-sandbox"
      chmod 0755 "$out/bin/__chromium-suid-sandbox"
      echo "@SUID_SHA@  $out/bin/__chromium-suid-sandbox" | sha256sum -c
    '';
  entry = pkgs.runCommandNoCC "chromium-google-entry"
    {
      preferLocalBuild = true;      # 只是写两个文本文件，本机当场生成（runCommandNoCC 已改名 runCommand，这个写法仍可用）
      allowSubstitutes = false;
    }
    ''
      mkdir -p "$out/bin" "$out/share/applications"

      # WRAP 这个 here-document 的引号不能去掉：不加引号时构建用的 shell 会把启动脚本里的 "$@" 展开成空字符串
      cat > "$out/bin/chromium-google" <<'WRAP'
#!/bin/sh
# 带 Google 登录的 chromium 的启动入口（#100，本地文件，不入库）
# 沙箱：setuid 助手由系统模块装成 /run/wrappers/bin/下面那个；seccomp-BPF 这一层关掉（这份构建的策略有缺陷，见模块头注释）
export CHROME_DEVEL_SANDBOX="/run/wrappers/bin/@SUID_HELPER@"
exec "@GOOGLE@/libexec/chromium/chromium" --disable-seccomp-filter-sandbox "$@"
WRAP
      chmod +x "$out/bin/chromium-google"

      # DESK 也带引号：里面的 Exec 用 @OUT@ 占位，写完后在下面换成输出目录（带引号时 $out 不会被展开）
      cat > "$out/share/applications/@DESKTOP_ID@" <<'DESK'
[Desktop Entry]
Version=1.0
Name=Chromium (Google Login)
Name[zh_CN]=Chromium（Google 登录）
Comment=Chromium with Google account sign-in
Comment[zh_CN]=带 Google 账户登录的 Chromium（本机构建，不对外发布）
Exec=@OUT@/bin/chromium-google %U
Icon=@GOOGLE@/share/icons/hicolor/256x256/apps/chromium.png
Terminal=false
Type=Application
Categories=Network;WebBrowser;
MimeType=text/html;text/xml;application/xhtml+xml;x-scheme-handler/http;x-scheme-handler/https;x-scheme-handler/chrome;application/x-extension-htm;application/x-extension-html;application/x-extension-shtml;application/x-extension-xhtml;application/x-extension-xht;
StartupWMClass=chromium-browser
Actions=new-window;new-private-window;

[Desktop Action new-window]
Name=New Window
Name[zh_CN]=新建窗口
Exec=@OUT@/bin/chromium-google

[Desktop Action new-private-window]
Name=New Incognito Window
Name[zh_CN]=新建隐身窗口
Exec=@OUT@/bin/chromium-google --incognito
DESK
      sed -i "s|@OUT@|$out|g" "$out/share/applications/chromium-google.desktop"
      # 入口文件里不能再有没替换的占位符（2026-12-11 第一次切换就是栽在这里：Exec 里留着 $out，系统不认这个菜单项）
      # 用 if 而不用「grep … && { …; }」：后者在没匹配到时整条命令的退出码是 1，放在脚本末尾会让构建以 1 结束（2026-12-11 实测）
      if grep -qE '@[A-Z_]+@|\$out' "$out/share/applications/chromium-google.desktop"; then echo "入口文件里还有没替换的占位符"; exit 1; fi
    '';

  # 系统级的默认应用：网页地址与网页文件都指向这个入口（类型清单与 Firefox 当时在用户文件里登记的一致）
  webTypes = [
    "x-scheme-handler/http" "x-scheme-handler/https" "x-scheme-handler/chrome"
    "text/html" "application/xhtml+xml"
    "application/x-extension-htm" "application/x-extension-html" "application/x-extension-shtml"
    "application/x-extension-xhtml" "application/x-extension-xht"
  ];
in
{
  environment.systemPackages = [ entry ];
  # setuid 沙箱助手：root 所有，带 setuid 位（这一版 nixpkgs 的 security.wrappers 没有 mode 选项，权限由 setuid 自动给）。
  security.wrappers.${suidHelper} = {
    source = "${suidHelperPkg}/bin/__chromium-suid-sandbox";
    owner = "root";
    group = "root";
    setuid = true;
  };
  xdg.mime.defaultApplications = builtins.listToAttrs (map (t: lib.nameValuePair t "@DESKTOP_ID@") webTypes);
}
NIXEOF
# 自测夹具在没有 /nix/store 的机器上跑：用 CHROMIUM_ENTRY_SUID_HELPER_FILE 指向一个假文件（生产上不要设）
HELPER="${CHROMIUM_ENTRY_SUID_HELPER_FILE:-$SANDBOX/bin/__chromium-suid-sandbox}"
[ -e "$HELPER" ] || HELPER="${CHROMIUM_ENTRY_SUID_HELPER_FILE:-/不存在的文件}"
SUID_B64="$(base64 -w0 "$HELPER")" || die "读不了 $SANDBOX/bin/__chromium-suid-sandbox（不是 chromium 的 sandbox 输出，或文件缺失）"
SUID_SHA="$(sha256sum "$HELPER" | cut -d' ' -f1)"
sed -i -e "s|@GOOGLE@|$GOOGLE|g" -e "s|@SANDBOX@|$SANDBOX|g" -e "s|@DESKTOP_ID@|$DESKTOP_ID|g" -e "s|@SUID_HELPER@|$SUID_HELPER|g" \
       -e "s|@SUID_SHA@|$SUID_SHA|g" -e "s|@SUID_B64@|$SUID_B64|g" "$tmp"
grep -qE "@(GOOGLE|SANDBOX|DESKTOP_ID|SUID_HELPER|SUID_B64|SUID_SHA)@" "$tmp" && die "模板里的占位符没有全部替换"
chmod 0644 "$tmp"; mv "$tmp" "$MOD"; trap - EXIT
echo "② 已写 $MOD"

# ③ 导入
if grep -qF "./modules/local-chromium-google.nix" "$NIXDIR/configuration.nix"; then
  echo "③ $NIXDIR/configuration.nix 已导入这个模块，不用改"
else
  cp -a "$NIXDIR/configuration.nix" "$NIXDIR/configuration.nix.bak-chromium-google"
  # 在第一处「imports = [」的下一行插入（GNU sed 的 a\ 命令；这一行文本里没有需要转义的字符）
  sed -i "/^[[:space:]]*imports[[:space:]]*=[[:space:]]*\[/a\\
$IMPORT_LINE" "$NIXDIR/configuration.nix"
  grep -qF "./modules/local-chromium-google.nix" "$NIXDIR/configuration.nix" || { mv "$NIXDIR/configuration.nix.bak-chromium-google" "$NIXDIR/configuration.nix"; die "没能在 configuration.nix 的 imports 列表里加上这一行（原文件已还原）"; }
  rm -f "$NIXDIR/configuration.nix.bak-chromium-google"
  echo "③ 已在 $NIXDIR/configuration.nix 的 imports 里加上这一行（对已跟踪文件的本地修改，和身份回填一样不入库）"
fi

# ④ 让 Nix 看得见 + 防误提交
mkdir -p "$ROOT/.git/hooks"
# 旧版本曾把模块写进 .git/info/exclude——被排除的路径 git add 会拒绝，所以先清掉那条；-f 是防别的忽略规则再拦
[ -f "$ROOT/.git/info/exclude" ] && sed -i "\|^${MOD_REL}\$|d" "$ROOT/.git/info/exclude"
git -C "$ROOT" add -N -f -- "$MOD_REL" 2>/dev/null || die "git add -N $MOD_REL 失败"
if git -C "$ROOT" diff --cached --name-only -- "$MOD_REL" 2>/dev/null | grep -qx "$MOD_REL"; then
  git -C "$ROOT" reset -q -- "$MOD_REL"; git -C "$ROOT" add -N -f -- "$MOD_REL"
fi
echo "④ 已在 git 里给这个模块记了「打算添加」的空条目（Nix 看得见它；git status 里显示为「 A」，这是有意的）"
for h in pre-commit pre-push; do
  f="$ROOT/.git/hooks/$h"
  if [ -e "$f" ] && grep -qF "$MARK" "$f"; then echo "   钩子 $h 已有防提交守卫，不用改"; continue; fi
  if [ -e "$f" ]; then
    { printf '\n'; hook_block "$h"; } >> "$f"
    echo "   已在现有的钩子 $h 末尾追加防提交守卫"
  else
    { printf '#!/usr/bin/env bash\n'; hook_block "$h"; } > "$f"; chmod +x "$f"
    echo "   已装本地钩子 $h（这个模块一旦被$([ "$h" = pre-commit ] && echo 暂存 || echo 放进待推送的提交)就拒绝）"
  fi
done

echo
echo "接下来（都不在本脚本里）："
echo "  1. 试启动：nix build --no-link --print-out-paths '$ROOT/nixos#nixosConfigurations.loongarch64.config.system.build.toplevel'，然后用生成的入口包启动一次"
echo "  2. 登记放行、切换：走 /root/deploy/deploy-gate.sh（docs/22-deploy-gate.md）"
if [ -n "$USER_NAME" ]; then
  echo "  3. 切换之后把使用者一级的默认浏览器也指过去：$0 $NIXDIR $GOOGLE $SANDBOX --set-user-default（使用者：$USER_NAME）"
else
  echo "  3. 切换之后把使用者一级的默认浏览器也指过去：$0 … --set-user-default（现在没从 modules/users.nix 读到 userName，先做本地身份回填）"
fi
echo "  4. 核对：菜单入口、系统状态、回收根（nix-store --gc --print-roots | grep chromium-google）、setuid 助手、默认浏览器查询（见 #100 的卡面）"
echo "提醒：每次同步部署树之后重跑本脚本；切换前可用 --check 确认都在。"
check
