#!/usr/bin/env bash
# #83：保护 7.3.7 回滚入口（青岚 agent-17，2026-12-10 23:05）
#  ① 给「当前配置 + 7.3.7 内核」的系统闭包加 GC 根：即使有人再清系统代次，商店路径也不会被回收，
#     重加开机入口只需几十秒（见 /root/k83-rollback-entry.sh）。
#  ② 登记当前应当恒成立的三件事，供看守脚本比对。
set -euo pipefail
RB=/nix/store/2xmqvwifhjs2650x78f74d5w2c5qkyqp-nixos-system-loongarch64-27.05.20261127.6aa9dfb
export NIX_CONFIG="experimental-features = nix-command flakes"
[ -d "$RB" ] || { echo "回滚闭包不在商店里：$RB"; exit 1; }
nix-store --add-root /nix/var/nix/gcroots/k83-rollback-7.3.7 -r "$RB" >/dev/null
echo "GC 根: $(readlink -f /nix/var/nix/gcroots/k83-rollback-7.3.7 | cut -c1-90)"
nix-store --add-root /nix/var/nix/gcroots/k83-rollback-tree-7.3.7 -r /nix/store/srl69xwi3whk45dhcs6vpcx5a8qqdfph-linux-7.3.7 >/dev/null
echo "内核 7.3.7 GC 根: $(readlink -f /nix/var/nix/gcroots/k83-rollback-tree-7.3.7 | cut -c1-90)"
