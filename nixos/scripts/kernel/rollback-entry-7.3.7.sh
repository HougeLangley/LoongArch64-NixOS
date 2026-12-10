#!/usr/bin/env bash
# #83：一键重加 7.3.7 回滚启动项，并把 7.3.8 切回为默认与当前（青岚 agent-17，2026-12-10 23:05）
# 用法：bash /root/k83-rollback-entry.sh     （不需要重启；当前运行的系统内容不变）
# 前提：/root/nixos-rollback/nixos 是「当前配置 + 12-04 的 7.3.7 内核配方」的副本（已建好），
#       /root/nixos-git 是正常部署树（已接入 DSH 桌面）。两者的闭包都有 GC 根，不会被垃圾回收。
set -euo pipefail
export NIX_CONFIG="experimental-features = nix-command flakes"
nixos-rebuild boot --flake /root/nixos-rollback/nixos#loongarch64
nixos-rebuild switch --flake /root/nixos-git/nixos#loongarch64
bootctl list --no-pager | grep -E "title: NixOS" | cut -c1-110
