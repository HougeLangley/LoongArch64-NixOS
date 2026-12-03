#!/usr/bin/env bash
# R10（#78）：解析当前生效的 unstable rev（供模块与 run.py 调用）。
#   文件存在且为 40 位小写 hex → 用它；
#   文件缺失/非法 → 回退到钉死值（可复现），非法时额外告警。
# 退出码：0 = 有可用 rev（stdout 输出）；2 = 无人可用的值（理论不会发生，因为钉死值兜底）。
set -uo pipefail

REV_FILE=${UNSTABLE_REV_FILE:-/etc/nix/loongarch64nix-unstable-rev}
PINNED=${UNSTABLE_PINNED:-0ff1aae797fc469769d26895ac2a393ba5a01e17}

cur=""
[ -f "$REV_FILE" ] && cur=$(tr -d '[:space:]' < "$REV_FILE" 2>/dev/null || true)

if printf '%s' "$cur" | grep -qE '^[0-9a-f]{40}$'; then
  printf '%s\n' "$cur"
  exit 0
fi

[ -n "$cur" ] && echo "WARN rev 文件非法 '${cur}'（不是 40 位 hex），回退钉死值 $PINNED" >&2
printf '%s\n' "$PINNED"
