#!/usr/bin/env bash
# 二进制缓存发布（docs/13 §13.2）：源码 → 身份回填 → 构建台式机 heavy 与本机闭包 → 签名写入文件缓存 → rsync 到分发服务器。
# 由 loongarch64nix-publish.service 调用（每日）；不自动 nix flake update——版本以仓库锁定的 nixpkgs 为准，
# 升级 nixpkgs 是仓库维护动作，不是打包机的动作。
set -euo pipefail
# 缓存盘改为手动挂载后，盘未挂载时跳过（不报失败、不阻塞启动）
if ! mountpoint -q /srv/loongarch64nix-cache; then echo "SKIP: cache disk not mounted (/srv/loongarch64nix-cache)"; exit 0; fi
SRC=/srv/loongarch64nix-src
CACHE=/srv/loongarch64nix-cache
KEY=/etc/nix/loongarch64nix.secret
IDENTITY=/root/identity/identity.json
VPS=root@43.132.149.98:/srv/http/cache/
REPO=https://github.com/HougeLangley/LoongArch64-NixOS.git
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

# ② 公开仓库是通用身份（userName=user、公钥为空），本机要套回自己的身份再构建（否则系统里没有能登录的用户）
bash "$SRC/nixos/scripts/apply-local-identity.sh" "$SRC/nixos" "$IDENTITY"
bash "$SRC/nixos/scripts/check-identity-before-switch.sh" "$SRC/nixos"

# ③ 构建：台式机 heavy（缓存的主要消费对象）与本机
export https_proxy= http_proxy=   # 代理是台式机网络的事，笔记本直连
cd "$SRC/nixos"
SUBS="https://cache.nixos.org/ https://cache.nix4loong.cn https://mirrors.nju.edu.cn/nix4loong/store https://loongarch64nix.homebrewloongarch64.site/cache"
KEYS="cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY= cache.nix4loong.cn-2:ezZrinY0iBgG5wY+KJOATVPjtNQnQI3skCWrur4rnPk= loongarch64nix-cache-1:dyh4+oDJs84HY7t3oK6erXfg1BSZtdQORzBTeFDgs5I="
log "build heavy"
nix build .#nixosConfigurations.loongarch64-heavy.config.system.build.toplevel --out-link /srv/loongarch64nix-result-heavy --option substituters "$SUBS" --option trusted-public-keys "$KEYS"
log "build laptop"
nix build .#nixosConfigurations.loongarch64-laptop.config.system.build.toplevel --out-link /srv/loongarch64nix-result-laptop --option substituters "$SUBS" --option trusted-public-keys "$KEYS"

# ④ 签名发布：完整闭包一起进缓存（客户端不会缺依赖）
log "sign into $CACHE"
nix copy --to "file://$CACHE?compression=zstd&compression-level=5&secret-key=$KEY" \
  "$(readlink -f /srv/loongarch64nix-result-heavy)" "$(readlink -f /srv/loongarch64nix-result-laptop)"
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
log "published: $(ls "$CACHE"/*.narinfo | wc -l) narinfo, $(du -sh "$CACHE" | cut -f1)"
