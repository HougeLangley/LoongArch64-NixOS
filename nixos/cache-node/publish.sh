#!/usr/bin/env bash
# 二进制缓存发布（docs/13 §13.2）：源码 → 身份回填 → 构建台式机 heavy 与本机闭包 → 签名写入文件缓存 → rsync 到分发服务器。
# 由 loongarch64nix-publish.service 调用（每日）；不自动 nix flake update——版本以仓库锁定的 nixpkgs 为准，
# 升级 nixpkgs 是仓库维护动作，不是打包机的动作。
set -euo pipefail
# #67: 缓存盘改为手动挂载后，盘未挂载时跳过（不报失败、不阻塞启动）
if ! mountpoint -q /srv/loongarch64nix-cache; then echo "SKIP: cache disk not mounted (/srv/loongarch64nix-cache)"; exit 0; fi
SRC=/srv/loongarch64nix-src
CACHE=/srv/loongarch64nix-cache
KEY=/etc/nix/loongarch64nix.secret
IDENTITY=/root/identity/identity.json
VPS=root@43.132.149.98:/srv/http/cache/
REPO=https://github.com/HougeLangley/LoongArch64-NixOS.git
log() { echo "[$(date -u +%FT%TZ)] $*"; }

[ -s "$KEY" ] || { log "缺少签名私钥 $KEY"; exit 1; }
[ -s "$IDENTITY" ] || { log "缺少身份文件 $IDENTITY"; exit 1; }
mountpoint -q "$CACHE" || { log "缓存盘未挂载：$CACHE"; exit 1; }

# ① 源码：首次克隆，之后跟随远端 main。reset 之前先确认远端已包含笔记本模块——公开仓库还没推送这些文件时，
#    reset 会抹掉本地覆盖、随后构建出的系统没有 Wi-Fi 配置，所以宁可中止也不 reset。
LAPTOP_FILES="nixos/modules/laptop.nix nixos/modules/cache-node.nix nixos/cache-node/publish.sh"
if [ ! -d "$SRC/.git" ]; then
  log "clone $REPO"
  git clone -q --depth 1 "$REPO" "$SRC"
else
  git -C "$SRC" fetch -q origin main
fi
for f in $LAPTOP_FILES; do
  git -C "$SRC" cat-file -e "origin/main:$f" 2>/dev/null || { log "远端 main 还没有 $f（公开仓库未推送笔记本模块），本次不更新源码"; exit 2; }
done
git -C "$SRC" reset -q --hard origin/main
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

# ⑤ 同步到分发服务器（只增不删；删除由 gc 脚本负责并带 --delete）
# #94 顺序纪律：先推 nar/ 数据文件、再推 narinfo 索引文件——消除「索引在、数据不在」的窗口。
log "rsync to VPS（先数据后索引）"
if [ -d "$CACHE/nar" ]; then
  rsync -aW --partial --info=progress2 "$CACHE/nar/" "${VPS%/}/nar/"
fi
rsync -aW --partial --info=progress2 --exclude 'nar/' "$CACHE/" "$VPS"
log "published: $(ls "$CACHE"/*.narinfo | wc -l) narinfo, $(du -sh "$CACHE" | cut -f1)"
