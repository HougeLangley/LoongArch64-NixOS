#!/usr/bin/env bash
# #82：把 Nix 构建出来的 deepseek-harness-desktop（或任意一个闭包）发布到 unstable 二进制缓存。
# 走的是 docs/13 §发布步骤、docs/15 §15.5 的手工路径，只在「笔记本打包机」上运行：
#   ① （在台式机上）nix copy --no-check-sigs --to ssh-ng://root@192.168.50.244 <包的商店路径>
#   ② 本脚本：用 unstable 密钥把整个闭包签名写入本地独立缓存
#   ③ 本脚本：调用夜间自动管线自己的发布脚本，rsync 增量到服务器 /cache-unstable/（带 20G 配额检查、限速 450KB/s）
# 与夜间管线的关系：只往缓存目录追加文件，不写它的 state.jsonl 台账；7 天保留清理只按台账删，
# 所以手工发布的包不会被自动清掉（要清就按 rollback.sh 的做法手工删）。
# 青岚 agent-17，2026-12-10。用法（rsync 受限速，耗时十几分钟，必须脱离登录会话运行，
# 否则会话一断 rsync 就被杀；用 systemd 临时单元并给足环境）：
#   systemd-run --unit=dsh82-unstable-publish --collect -p Environment=PATH=/run/current-system/sw/bin \
#     /run/current-system/sw/bin/bash /root/publish-to-unstable-cache.sh /nix/store/xxxx-包名
set -euo pipefail
PKG=${1:?用法: publish-to-unstable-cache.sh <包的商店路径>}
CACHE=/srv/loongarch64nix-cache-unstable
KEY=/etc/nix/loongarch64nix-unstable.secret

[ -d "$PKG" ] || { echo "本机没有 $PKG（先在台式机 nix copy 过来）" >&2; exit 1; }
[ -f "$KEY" ] || { echo "没有 unstable 签名密钥 $KEY（这台机器不是打包机）" >&2; exit 1; }
[ -d "$CACHE" ] || { echo "缓存目录不存在：$CACHE" >&2; exit 1; }

echo "== ② 签名写入 $CACHE（闭包：$(nix path-info -S "$PKG" | awk '{print $2}') 字节）"
nix copy --to "file://$CACHE?compression=zstd&compression-level=5&secret-key=$KEY" "$PKG"

echo "== ③ rsync 增量到服务器"
# 用系统里那份发布脚本（与夜间管线完全相同的脚本，含配额闸门与状态页同步）。
# 它要用 root 的 ssh 密钥连服务器：以 systemd 临时单元运行时环境里没有 HOME，必须显式给。
export HOME=/root
export PATH=/run/current-system/sw/bin:$PATH
PUB=$(ls -t /nix/store/*-loongarch64nix-unstable-publish 2>/dev/null | head -1)
[ -x "$PUB" ] || { echo "找不到管线的发布脚本 loongarch64nix-unstable-publish" >&2; exit 1; }
"$PUB"

H=$(basename "$PKG" | cut -c1-32)
echo "== 核对：服务器上的 narinfo"
curl -fsS -o /dev/null -w "cache-unstable/$H.narinfo → HTTP %{http_code}\n" "https://loongarch64nix.homebrewloongarch64.site/cache-unstable/$H.narinfo"
echo "完成 $(date '+%F %T')"
