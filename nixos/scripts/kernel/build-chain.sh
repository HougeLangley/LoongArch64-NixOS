#!/usr/bin/env bash
# #83 内核 7.3.8（clang-23 + full-LTO + PREEMPT_RT）构建链 —— 在台式机 .14 的 tmux 里运行
# 青岚 agent-17，2026-12-10。只做「构建到 nix store」，不切换系统、不重启。
#
# 第一步：构建内核包（out / dev / modules 三个输出），日志 /root/k83-kernel.log
# 第二步：内核成功后自动构建系统闭包（部署目标 = 默认配置 loongarch64 = GNOME + 国产/重型应用），
#         日志 /root/k83-sys.log
# 结束标记：/root/k83-run.log 里出现 K83_EXIT=<rc>（0 成功；非 0 时先看对应日志末尾）。
# --keep-failed：失败时保留沙箱内的构建目录（/nix/store/*-linux-7.3.8 的临时目录），便于只重跑失败的那一步。
set -u
cd /root/nixos-git/nixos || exit 97
export NIX_CONFIG="experimental-features = nix-command flakes"

date '+%F %T 内核构建开始（配方：/root/nixos-git/nixos/packages/linux-kernel-org/default.nix）'
nice -n 10 nix build -L --keep-failed --no-link --print-out-paths .#linux-kernel-org > /root/k83-kernel.log 2>&1
rc=$?
echo "K83K_EXIT=$rc" >> /root/k83-kernel.log
date "+%F %T 内核构建结束 rc=$rc"
if [ "$rc" -ne 0 ]; then
  echo "K83_EXIT=$rc (kernel)"
  exit "$rc"
fi
tail -n 3 /root/k83-kernel.log

date '+%F %T 系统闭包构建开始（.#nixosConfigurations.loongarch64）'
nice -n 10 nix build -L --keep-failed --no-link --print-out-paths \
  '.#nixosConfigurations.loongarch64.config.system.build.toplevel' > /root/k83-sys.log 2>&1
rc=$?
echo "K83S_EXIT=$rc" >> /root/k83-sys.log
date "+%F %T 系统闭包构建结束 rc=$rc"
tail -n 1 /root/k83-sys.log
echo "K83_EXIT=$rc (system)"
exit "$rc"
