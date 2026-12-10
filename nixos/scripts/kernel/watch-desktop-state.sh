#!/usr/bin/env bash
# #82/#83：台式机状态看守（青岚 agent-17，2026-12-10 23:05）。每 5 分钟记录一次，只在状态变化时写一行。
# 只记录、不改动。看的四件事：内核版本、系统代次、应用菜单里有没有原生 DSH 桌面、开机菜单里有没有 7.3.7 回滚项。
export NIX_CONFIG="experimental-features = nix-command flakes"
L=/root/k83-evidence/watch.log
last=""
while :; do
  k=$(uname -r)
  g=$(readlink -f /nix/var/nix/gcroots/current-system 2>/dev/null | cut -c11-19)
  d=$([ -e /run/current-system/sw/bin/deepseek-harness-desktop ] && echo yes || echo NO)
  r=$(bootctl list --no-pager 2>/dev/null | grep -c "Linux 7.3.7")
  f=$(systemctl is-system-running 2>/dev/null)
  line="kernel=$k gen=$g dsh_desktop=$d rollback_7.3.7_entries=$r state=$f"
  if [ "$line" != "$last" ]; then echo "$(date '+%F %T') $line" >> "$L"; last="$line"; fi
  sleep 300
done
