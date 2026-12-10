#!/usr/bin/env bash
# 启动一次包级冒烟（root 自己的实例）。用法：OUT=<包路径> [SMOKE_SECONDS=250] bash dsh82-launch-smoke.sh
# 清理只针对 root 用户、且命令行里带包路径的进程——绝不按进程名杀（2026-12-11 01:48 按名字误杀了 Human 的窗口）。
set -u
O=${OUT:?需要 OUT=<包路径>}
for p in $(ps -u root -o pid=,args= | grep -E "deepseek-harness-desktop-0[.]34[.]0|dsh82-pkg-smoke" | awk '{print $1}'); do kill "$p" 2>/dev/null; done
sleep 2
pkill -u root -x Xvfb 2>/dev/null
tmux kill-session -t dshpkg 2>/dev/null
tmux new-session -d -s dshpkg -c /root "OUT=$O SMOKE_SECONDS=${SMOKE_SECONDS:-250} bash /root/dsh82-pkg-smoke.sh > /root/dsh82-pkg-smoke-run.log 2>&1"
echo "launched $(date '+%T') OUT=$O"
