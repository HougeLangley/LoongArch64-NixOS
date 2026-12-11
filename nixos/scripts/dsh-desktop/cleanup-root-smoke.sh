#!/usr/bin/env bash
# 只清理 root 自己的冒烟进程与临时目录（按用户 root + 商店路径匹配；命令放在脚本文件里，避免 ssh 命令行自匹配）
for p in $(ps -u root -o pid=,args= | grep -E "deepseek-harness-desktop-0[.]34[.]0|dsh82-pkg-smoke" | awk '{print $1}'); do kill "$p" 2>/dev/null; done
sleep 2; pkill -u root -x Xvfb 2>/dev/null; pkill -u root -x "DSH Tauri" 2>/dev/null
for t in dsh-ct dsh-t1 dsh-t2 dsh-sys-test dsh-coretest dsh-coretest2 dsh-gpuprobe dsh-garble-home-default dsh-garble-home-nogpu dsh-addon-test dsh-addon-home dsh-lock dsh-cachetest; do rm -rf "/tmp/$t"; done
# 日常用户：从 DESKTOP_USER 取，没设就取 uid 1000 的登录名（只用于计数「用户的实例（不动）」，不改清理逻辑）
DESKTOP_USER="${DESKTOP_USER:-$(getent passwd 1000 | cut -d: -f1)}"
echo "root 的 DSH 冒烟进程: $(ps -u root -o args= --no-headers | grep -c "[d]eepseek-harness-desktop-0")  用户的 DSH 实例（不动）: $(ps -u "$DESKTOP_USER" -o args= --no-headers | grep -c "[d]eepseek-harness-desktop-0")"
