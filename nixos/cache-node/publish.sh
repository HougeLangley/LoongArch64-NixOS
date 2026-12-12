#!/usr/bin/env bash
# 二进制缓存发布（docs/13 §13.2）：源码 → 套台式机身份 → 构建台式机闭包（属性取自 nixos/deploy-attr.txt，台式机实际部署的那份）
# → 换回本机身份 → 构建笔记本闭包 → 签名写入文件缓存 → rsync 到分发服务器 → 按台式机身份的完整性校验。
# 由 loongarch64nix-publish.service 调用（每日）；不自动 nix flake update——版本以仓库锁定的 nixpkgs 为准，
# 升级 nixpkgs 是仓库维护动作，不是打包机的动作。
set -euo pipefail
# 缓存盘改为手动挂载后，盘未挂载时跳过（不报失败、不阻塞启动）
if ! mountpoint -q /srv/loongarch64nix-cache; then echo "SKIP: cache disk not mounted (/srv/loongarch64nix-cache)"; exit 0; fi
SRC=/srv/loongarch64nix-src
CACHE=/srv/loongarch64nix-cache
KEY=/etc/nix/loongarch64nix.secret
IDENTITY=/root/identity/identity.json
# 台式机自己的身份文件（2026-12-13 加）：发布作业构建的是台式机闭包，必须用台式机的身份回填，
# 否则 users.nix 里的公钥集/用户名不同 → 闭包哈希不同 → 分发服务器上的「台式机闭包」不是台式机要装的。
# 路径可配置；文件建议 root 专用 600，只放两台机器本地，不进仓库、不进证据。
DESKTOP_IDENTITY=${PUBLISH_DESKTOP_IDENTITY:-/root/identity/desktop-identity.json}
# 身份回填会改写的文件（apply-local-identity.sh 的四类改动）；每次套用前都先从主线恢复，确保两份身份不残留。
IDENTITY_FILES=(nixos/modules/users.nix nixos/configuration.nix nixos/modules/home.nix nixos/modules/desktop/gnome.nix)
VPS=root@43.132.149.98:/srv/http/cache/
REPO=https://github.com/HougeLangley/LoongArch64-NixOS.git
# 构建结果链接（自测可指到临时目录；正常部署保持 /srv 下的固定路径）
DESKTOP_LINK=${PUBLISH_DESKTOP_LINK:-/srv/loongarch64nix-result-desktop}
LAPTOP_LINK=${PUBLISH_LAPTOP_LINK:-/srv/loongarch64nix-result-laptop}
# rsync 到分发服务器的有限重试与退避（2026-12-12 加）：到境外 VPS 的通路会瞬时抖动
# （TCP 能连上但拿不到 SSH 横幅，rsync 以 255 断开）——一次抖动不该让整晚的发布失败。
# 次数与等待写在脚本顶部，可用环境变量覆盖（自测把等待设成 0 秒）。
RSYNC_MAX_ATTEMPTS="${RSYNC_MAX_ATTEMPTS:-4}"      # 最多尝试次数（含第一次）
RSYNC_BACKOFF_START="${RSYNC_BACKOFF_START:-30}"   # 第一次重试前等多少秒，之后每次翻倍
RSYNC_BACKOFF_MAX="${RSYNC_BACKOFF_MAX:-240}"      # 单次等待的上限（秒）

# 拒绝名单（docs/13「公网缓存不得包含带个人凭证的产物」一节）：分发服务器的两套公网缓存不得包含
# 带个人凭证的产物。名单里的 store 路径一律拒绝发布；按路径的 32 位哈希比对（narinfo 文件名就是它）。
# 三处发布脚本（cache-node/publish-artifact.sh、cache-node/publish.sh、unstable-build/publish.sh）各带一份同样的名单，
# test-publish-artifact.sh 会校验三份一致；增删条目三处同改。名单里只有路径，不写任何凭证值。
PUBLISH_DENY=(
  # 带 Google 凭证的 chromium 158（2026-12-11 Human 决定：只在台式机编译维护，永不发布到分发服务器）
  "/nix/store/qf3px2hywhi0gdfldvljwpdz1ssby134-chromium-unwrapped-158.0.8127.107"
  "/nix/store/rzvfq9fz63jkcxp80k9mvj83vnyfqg4v-chromium-unwrapped-158.0.8127.107-sandbox"
)
log() { echo "[$(date -u +%FT%TZ)] $*"; }

# 说明性告警：沿用 cache-node 现有的 UNSTABLE_NOTIFY 接线（update.sh 也这么用）；没接线时只写 journal。
publish_alert() {
  local msg="$1"
  log "ALERT: $msg"
  [ -n "${UNSTABLE_NOTIFY:-}" ] && "$UNSTABLE_NOTIFY" --stage service --pkg loongarch64nix-publish --error "$msg" || true
}

# 把身份回填涉及的文件恢复到 origin/main（每次套用身份前调用），并断言恢复后没有本地改动。
restore_identity_files() {
  git -C "$SRC" checkout -- "${IDENTITY_FILES[@]}" || { publish_alert "身份回填文件恢复到主线版本失败"; return 1; }
  if ! git -C "$SRC" diff --quiet -- "${IDENTITY_FILES[@]}"; then
    publish_alert "身份回填文件恢复后仍有本地改动（两份身份可能残留）"
    return 1
  fi
  log "identity-files：已恢复到 origin/main（无身份残留）"
}

# 套用一份身份并校验（只打印文件路径/公钥条数，不打印身份内容）。
apply_identity() {  # $1=身份文件 $2=名字（desktop|laptop）
  local ident="$1" name="$2" out
  [ -s "$ident" ] || { publish_alert "缺少${name}身份文件：$ident（不构建对应闭包）"; return 1; }
  if ! out="$(bash "$SRC/nixos/scripts/apply-local-identity.sh" "$SRC/nixos" "$ident" 2>&1)"; then
    publish_alert "套用${name}身份失败（文件 $ident）"
    return 1
  fi
  if ! bash "$SRC/nixos/scripts/check-identity-before-switch.sh" "$SRC/nixos" >/dev/null 2>&1; then
    publish_alert "${name}身份套用后校验未通过（文件 $ident）"
    return 1
  fi
  assert_identity_in_tree "$ident" "$name" || return 1
  log "identity applied：$name（文件 $ident；内容不打印）"
}

# 从身份文件读 userName（只用于断言，不打印）
identity_user() {
  grep -oE '"userName"[[:space:]]*:[[:space:]]*"[^"]*"' "$1" 2>/dev/null | head -1 \
    | sed -E 's/^.*"userName"[[:space:]]*:[[:space:]]*"([^"]*)"$/\1/'
}
# 身份文件 authorizedKeys 数组里的公钥条数（与 apply-local-identity.sh 的解析口径一致）
identity_key_count() {
  awk '
    { line=$0
      if (!inarr && line ~ /"authorizedKeys"[[:space:]]*:[[:space:]]*\[/) {
        inarr=1; sub(/^.*"authorizedKeys"[[:space:]]*:[[:space:]]*\[/, "", line) }
      if (inarr) {
        if (line ~ /\]/) { sub(/\].*$/, "", line); inarr=0 }
        while (match(line, /"[^"]*"/)) {
          s=substr(line, RSTART+1, RLENGTH-2); if (s != "") n++; line=substr(line, RSTART+RLENGTH) } } }
    END { print n+0 }' "$1" 2>/dev/null || echo 0
}
# 身份文件 authorizedKeys 数组里的公钥（一行一条；只用于残留比对，不打印）
identity_keys() {
  awk '
    { line=$0
      if (!inarr && line ~ /"authorizedKeys"[[:space:]]*:[[:space:]]*\[/) {
        inarr=1; sub(/^.*"authorizedKeys"[[:space:]]*:[[:space:]]*\[/, "", line) }
      if (inarr) {
        if (line ~ /\]/) { sub(/\].*$/, "", line); inarr=0 }
        while (match(line, /"[^"]*"/)) {
          s=substr(line, RSTART+1, RLENGTH-2); if (s != "") print s; line=substr(line, RSTART+RLENGTH) } } }' "$1" 2>/dev/null || true
}
# 断言源码树上已经套用身份 X（用户名一致、adminKeys 条数一致、且不残留另一份身份的公钥）
assert_identity_in_tree() {  # $1=身份文件 $2=名字
  local ident="$1" name="$2" want_user want_keys got_user got_keys k allowed residue=0
  want_user="$(identity_user "$ident")"; want_keys="$(identity_key_count "$ident")"
  [ -n "$want_user" ] || { publish_alert "${name}身份文件里没有合法的 userName（$ident）"; return 1; }
  got_user="$(sed -nE 's/^[[:space:]]*userName[[:space:]]*=[[:space:]]*"([^"]*)";.*/\1/p' "$SRC/nixos/modules/users.nix" | head -1)"
  got_keys="$(sed -nE '/^[[:space:]]*adminKeys[[:space:]]*=[[:space:]]*\[/,/^[[:space:]]*\];/p' "$SRC/nixos/modules/users.nix" | grep -cE '^[[:space:]]*"(ssh-|ecdsa-|sk-)')"
  if [ "$got_user" != "$want_user" ] || [ "$got_keys" != "$want_keys" ]; then
    publish_alert "${name}身份断言失败：users.nix 的 userName/公钥条数与身份文件不一致（期望 $want_keys 条，实际 $got_keys 条）"
    return 1
  fi
  allowed="$(identity_keys "$ident")"
  while IFS= read -r k; do
    [ -n "$k" ] || continue
    if ! printf '%s\n' "$allowed" | grep -qxF "$k"; then residue=1; break; fi
  done < <(sed -nE '/^[[:space:]]*adminKeys[[:space:]]*=[[:space:]]*\[/,/^[[:space:]]*\];/p' "$SRC/nixos/modules/users.nix" \
             | grep -oE '"(ssh-|ecdsa-|sk-)[^"]*"' | tr -d '"')
  if [ "$residue" = 1 ]; then
    publish_alert "${name}身份断言失败：users.nix 里残留了不属于该身份的公钥（可能是另一份身份没清干净）"
    return 1
  fi
  log "identity assert：$name 身份已在树上（公钥 $got_keys 条，用户名与身份文件一致）"
}

# 对已构建的台式机闭包做产物断言（2026-12-13 加，QA 要求）：发布出去的必须确实是台式机的身份。
# 真实闭包里没有 etc/passwd（NixOS 的 /etc/passwd 由激活脚本生成，不在系统闭包内），所以不能用它；
# 用真实存在的 etc/ssh/authorized_keys.d/<user>：文件必须在、条数等于台式机身份文件、且不能有占位用户 user 的文件。
# 用户名是否进了用户表，由上面 assert_identity_in_tree 对源码树 users.nix 的断言覆盖。
assert_desktop_closure_identity() {  # $1=已构建的 toplevel
  local top="$1" user want got ak_dir
  user="$(identity_user "$DESKTOP_IDENTITY")"; want="$(identity_key_count "$DESKTOP_IDENTITY")"
  [ -n "$user" ] || { publish_alert "台式机闭包身份断言失败：读不出台式机身份文件里的 userName"; return 1; }
  ak_dir="$top/etc/ssh/authorized_keys.d"
  # 数「以密钥类型开头的行」，不能用 wc -l：NixOS 生成的 authorized_keys 在密钥后面带一个空行，
  # 用行数会多数 1（1 条数成 2、9 条数成 10）。与仓库里数 adminKeys 的口径一致。
  got="$(grep -cE '^(ssh-|ecdsa-|sk-)' "$ak_dir/$user" 2>/dev/null || echo 0)"
  if [ "$got" != "$want" ]; then
    publish_alert "台式机闭包身份断言失败：authorized_keys.d/$user 期望 $want 条、实际 $got 条（文件不存在也按 0 条算）——不发布"
    return 1
  fi
  if [ "$user" != "user" ] && [ -e "$ak_dir/user" ]; then
    publish_alert "台式机闭包身份断言失败：闭包里还残留占位用户 user 的公钥文件（$ak_dir/user）——不发布"
    return 1
  fi
  log "desktop-closure identity assert：authorized_keys.d/$user $got 条（与台式机身份一致），无占位用户文件"
}

rsync_with_retry() {  # rsync_with_retry <数据|索引> <rsync 参数…>：有限次重试+指数退避；耗尽返回非零
  local label="$1"; shift
  local attempt=1 delay="$RSYNC_BACKOFF_START"
  while :; do
    if rsync "$@"; then return 0; fi
    if [ "$attempt" -ge "$RSYNC_MAX_ATTEMPTS" ]; then
      if [ "$label" = "数据" ]; then
        log "rsync to VPS（数据）失败：已尝试 $attempt 次仍失败——本地已构建并签名、未分发（数据步失败，索引步未执行）"
      else
        log "rsync to VPS（索引）失败：已尝试 $attempt 次仍失败——本地已构建并签名；数据步已推送，但索引未分发"
      fi
      return 1
    fi
    log "rsync to VPS（$label）第 $attempt 次失败，${delay} 秒后重试（最多 $RSYNC_MAX_ATTEMPTS 次）"
    sleep "$delay"
    attempt=$((attempt + 1))
    delay=$((delay * 2))
    [ "$delay" -gt "$RSYNC_BACKOFF_MAX" ] && delay="$RSYNC_BACKOFF_MAX"
  done
}

[ -s "$KEY" ] || { log "缺少签名私钥 $KEY"; exit 1; }
[ -s "$IDENTITY" ] || { log "缺少身份文件 $IDENTITY"; exit 1; }
mountpoint -q "$CACHE" || { log "缓存盘未挂载：$CACHE"; exit 1; }


# 拒绝名单：整目录同步前先查缓存源目录里有没有名单里的 <hash>.narinfo——有就拒绝，不带上网
for d in "${PUBLISH_DENY[@]}"; do
  h=$(basename "$d"); h=${h:0:32}
  if [ -f "$CACHE/$h.narinfo" ]; then
    echo "拒绝发布：缓存源目录里有拒绝名单中的产物 $d（$CACHE/$h.narinfo）——带个人凭证的产物不得发布到公网缓存（docs/13）。先移除它：nixos/scripts/chromium/revoke-google-artifacts.sh --drv <其派生项> --apply-local" >&2
    exit 1
  fi
done

# ① 源码：对齐到 origin/main（与 update.sh 共用 align_src，不复制第二份）：
#    首次克隆引导 → fetch origin main → 确认远端已包含笔记本模块（否则中止，
#    宁可不 reset——公开 reset 会抹掉本地覆盖、构建出的系统没有 Wi-Fi 配置）→
#    reset --hard origin/main。对齐失败时 align_src 返回 1，本脚本经 set -e 中止。
  align_src "$SRC" "$REPO"
# 门槛：公开仓库必须已包含笔记本模块（否则 reset 会抹掉本地覆盖，update 会切到没有 Wi-Fi 的系统）
require_laptop_modules() {
  for f in nixos/modules/laptop.nix nixos/modules/cache-node.nix nixos/cache-node/publish.sh; do
    [ -f "$SRC/$f" ] || { log "仓库缺少 $f（公开仓库尚未推送笔记本模块），中止"; exit 2; }
  done
}

# ② 身份回填（2026-12-13 改）：公开仓库是通用身份（userName=user、公钥为空）。两份身份各管各的闭包——
#    台式机 heavy 用台式机身份，笔记本用笔记本自己的身份。每次套用前先把身份文件恢复到主线，
#    确保两份身份互不残留（否则闭包哈希会互相污染，发布出去的台式机闭包不是台式机要装的）。
export https_proxy= http_proxy=   # 代理是台式机网络的事，笔记本直连
cd "$SRC/nixos"
SUBS="https://cache.nixos.org/ https://cache.nix4loong.cn https://mirrors.nju.edu.cn/nix4loong/store https://loongarch64nix.homebrewloongarch64.site/cache"
KEYS="cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY= cache.nix4loong.cn-2:ezZrinY0iBgG5wY+KJOATVPjtNQnQI3skCWrur4rnPk= loongarch64nix-cache-1:dyh4+oDJs84HY7t3oK6erXfg1BSZtdQORzBTeFDgs5I="

# 2a. 台式机闭包：先恢复主线、套台式机身份，再按「台式机实际部署的属性」构建。
#     属性名的唯一出处是仓库里的 nixos/deploy-attr.txt（对齐后的源码树里有它）；发布、完整性校验、
#     放行脚本默认值、周更单元都引用同一处。不再用「名字含 heavy」的并存备选去猜。
restore_identity_files
apply_identity "$DESKTOP_IDENTITY" desktop || exit 3
DEPLOY_ATTR_FILE="$SRC/nixos/deploy-attr.txt"
[ -f "$DEPLOY_ATTR_FILE" ] || { publish_alert "缺少部署属性唯一出处：$DEPLOY_ATTR_FILE（无法确定要构建哪个台式机闭包）"; exit 2; }
DEPLOY_ATTR="$(tr -d '[:space:]' < "$DEPLOY_ATTR_FILE")"
case "$DEPLOY_ATTR" in
  ''|*[!A-Za-z0-9._-]*) publish_alert "部署属性名非法：'$DEPLOY_ATTR'（$DEPLOY_ATTR_FILE）"; exit 2 ;;
esac
attr_mismatch() { publish_alert "台式机部署属性不一致：nixos/deploy-attr.txt=$DEPLOY_ATTR，$1=$2。请先统一属性出处再构建"; exit 2; }
gate_attr="$(sed -nE 's/^DEPLOY_ATTR="\$\{DEPLOY_ATTR:-([^}]*)\}".*/\1/p' "$SRC/nixos/scripts/deploy/deploy-gate.sh" 2>/dev/null | head -1)"
[ -n "$gate_attr" ] || attr_mismatch "放行脚本默认 DEPLOY_ATTR" "（未取到）"
[ "$gate_attr" = "$DEPLOY_ATTR" ] || attr_mismatch "放行脚本默认 DEPLOY_ATTR" "$gate_attr"
# 周更单元（在途文件，落地后必须引用同一出处；未落地时至少校验其脚本默认值）
if [ -f "$SRC/nixos/desktop-update/weekly-update.sh" ]; then
  if grep -qF 'deploy-attr.txt' "$SRC/nixos/desktop-update/weekly-update.sh"; then
    log "周更脚本 FLAKE_ATTR：引用同一出处 nixos/deploy-attr.txt"
  else
    weekly_attr="$(sed -nE 's/^[[:space:]]*FLAKE_ATTR="?\$\{FLAKE_ATTR:-([^}\"[:space:]]*)"?.*/\1/p' "$SRC/nixos/desktop-update/weekly-update.sh" 2>/dev/null | head -1)"
    [ -n "$weekly_attr" ] || attr_mismatch "周更脚本默认 FLAKE_ATTR" "（未取到）"
    [ "$weekly_attr" = "$DEPLOY_ATTR" ] || attr_mismatch "周更脚本默认 FLAKE_ATTR" "$weekly_attr"
  fi
fi
if [ -f "$SRC/nixos/modules/desktop-weekly-update.nix" ]; then
  grep -qF 'deploy-attr.txt' "$SRC/nixos/modules/desktop-weekly-update.nix" \
    || attr_mismatch "周更单元 FLAKE_ATTR 是否引用同一出处" "未引用 nixos/deploy-attr.txt"
else
  log "WARN：周更单元文件尚未落地（在途），本次只校验放行脚本与周更脚本的默认值"
fi
log "build desktop（属性 $DEPLOY_ATTR：台式机实际部署的配置）"
nix build ".#nixosConfigurations.$DEPLOY_ATTR.config.system.build.toplevel" --out-link "$DESKTOP_LINK" --option substituters "$SUBS" --option trusted-public-keys "$KEYS"
assert_desktop_closure_identity "$(readlink -f "$DESKTOP_LINK")" || exit 3

# 2b. 笔记本闭包：先恢复主线（清掉台式机身份），再套笔记本自己的身份并校验，再构建
restore_identity_files
apply_identity "$IDENTITY" laptop || exit 3
log "build laptop"
nix build .#nixosConfigurations.loongarch64-laptop.config.system.build.toplevel --out-link "$LAPTOP_LINK" --option substituters "$SUBS" --option trusted-public-keys "$KEYS"

# ④ 签名发布：完整闭包一起进缓存（客户端不会缺依赖）
log "sign into $CACHE"
nix copy --to "file://$CACHE?compression=zstd&compression-level=5&secret-key=$KEY" \
  "$(readlink -f "$DESKTOP_LINK")" "$(readlink -f "$LAPTOP_LINK")"
chmod 644 "$CACHE/nix-cache-info"
find "$CACHE" ! -perm -o=r -exec chmod a+r {} \;

# 拒绝名单第二道闸：nix copy 会把闭包里的一切写进缓存（包括将来某个闭包若引用了带凭证的产物），
# 所以签名之后、rsync 之前再查一次缓存源目录；命中就拒绝同步（服务以非零退出，告警链路会报）。
for d in "${PUBLISH_DENY[@]}"; do
  h=$(basename "$d"); h=${h:0:32}
  if [ -f "$CACHE/$h.narinfo" ]; then
    log "拒绝发布：签名后缓存源目录里出现拒绝名单中的产物 $d（$CACHE/$h.narinfo）——带个人凭证的产物不得发布到公网缓存（docs/13）。先移除它再重跑"
    exit 1
  fi
done

# ⑤ 同步到分发服务器（只增不删；删除由 gc 脚本负责并带 --delete）
# 顺序纪律：先推 nar/ 数据文件、再推 narinfo 索引文件——消除「索引在、数据不在」的窗口。
log "rsync to VPS（先数据后索引）"
if [ -d "$CACHE/nar" ]; then
  rsync_with_retry 数据 -aW --partial --info=progress2 "$CACHE/nar/" "${VPS%/}/nar/"
fi
rsync_with_retry 索引 -aW --partial --info=progress2 --exclude 'nar/' "$CACHE/" "$VPS"

# ⑥ 发布后的端到端断言（2026-12-13 加）：按台式机身份求值台式机闭包，逐个路径查分发服务器；
#    有缺失 → 明确以「台式机闭包不完整」失败（台式机周更不可采用这批产物），不静默当作成功。
CHECK_DESKTOP_CLOSURE="$SRC/nixos/cache-node/check-desktop-closure.sh"
if [ -f "$CHECK_DESKTOP_CLOSURE" ]; then
  log "check desktop closure from distributor（台式机身份求值）"
  check_rc=0
  bash "$CHECK_DESKTOP_CLOSURE" --src "$SRC" --identity "$DESKTOP_IDENTITY" || check_rc=$?
  if [ "$check_rc" = 1 ]; then
    publish_alert "台式机闭包不完整：分发服务器上仍有台式机目标闭包的路径缺失——本次发布不完整，台式机周更请勿采用"
    exit 4
  elif [ "$check_rc" = 2 ]; then
    # 无法判断（分发服务器查询失败/通路抖动）不等于不完整：告警留痕，但不让通路抖动把整晚发布判成失败。
    publish_alert "台式机闭包完整性无法判断（分发服务器查询失败/通路抖动；退出码 2）——不据此判定为不完整，请人工复核分发服务器状态"
  elif [ "$check_rc" != 0 ]; then
    publish_alert "台式机闭包完整性检查异常（退出码 $check_rc）——按不完整处理，台式机周更请勿采用"
    exit 4
  fi
else
  log "WARN：源码树里没有 check-desktop-closure.sh（公开仓库尚未包含），跳过发布后完整性断言"
fi

# ⑦ 残留检查（QA 要求）：发布结束后源码树必须是笔记本自己的身份，套台式机身份时不能残留笔记本公钥。
#    走到这里时树上应是笔记本身份；再显式断言一次（用户名/条数/逐条公钥归属），防止中间步骤把台式机身份漏回来。
assert_identity_in_tree "$IDENTITY" laptop || exit 3
log "identity residue check：源码树为笔记本身份（台式机身份未残留）"
log "published: $(ls "$CACHE"/*.narinfo | wc -l) narinfo, $(du -sh "$CACHE" | cut -f1)"
