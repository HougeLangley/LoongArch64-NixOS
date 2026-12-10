#!/usr/bin/env bash
# #82 第二项：在 Nix 沙箱里构建 deepseek-harness-desktop（龙芯原生 DSH 桌面包）。
# 用独立的配方副本 /root/nixos-dsh/nixos（与仓库 nixos/ 同步），不动部署用的 /root/nixos-git。
# 青岚 agent-17，2026-12-10。日志 /root/dsh82-nix.log，结束标记 DSH_NIX_EXIT=<rc>。
set -u
export NIX_CONFIG="experimental-features = nix-command flakes"
# 固定输出派生项（源码、crates、Electron 包、官方 deb）要联网：github 走 host 的 v2rayA，nix 缓存直连
export https_proxy=http://192.168.50.29:20171 http_proxy=http://192.168.50.29:20171
export no_proxy=localhost,127.0.0.1,cache.nix4loong.cn,mirrors.nju.edu.cn,192.168.50.0/24
export NO_PROXY="$no_proxy"
cd /root/nixos-dsh/nixos || { echo "DSH_NIX_EXIT=97 (no flake dir)"; exit 97; }
echo "=== DSH_NIX_START $(date '+%F %T')"
nice -n 15 nix build -L path:.#deepseek-harness-desktop --out-link /root/dsh82-nix-result > /root/dsh82-nix.log 2>&1
rc=$?
echo "DSH_NIX_EXIT=$rc $(date '+%F %T')" | tee -a /root/dsh82-nix.log
exit "$rc"
