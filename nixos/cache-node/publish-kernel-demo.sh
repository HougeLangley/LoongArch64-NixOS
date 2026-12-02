#!/usr/bin/env bash
# 演示：把人工放行的新内核（packages/linux-7.3）构建、签名、发布、同步到 VPS（docs/14 的端到端用例）
set -euo pipefail
SRC=/srv/loongarch64nix-src/nixos
CACHE=/srv/loongarch64nix-cache
KEY=/etc/nix/loongarch64nix.secret
cd "$SRC"
nix build .#linux-kernel-org --out-link /srv/loongarch64nix-result-linux --cores 4
# 内核有多个输出（out=vmlinuz/dtbs、modules、dev），nix copy 只带指定路径的运行时引用，modules/dev 必须显式列出
K="$(readlink -f /srv/loongarch64nix-result-linux)"
nix copy --to "file://$CACHE?compression=zstd&compression-level=5&secret-key=$KEY" \
  "$K" "${K%-linux-*}-linux-${K##*-linux-}-modules" "${K%-linux-*}-linux-${K##*-linux-}-dev"
find "$CACHE" ! -perm -o=r -exec chmod a+r {} \;
rsync -aW --partial "$CACHE/" root@43.132.149.98:/srv/http/cache/
