#!/usr/bin/env bash
# check-lag.sh —— 构建机「落后主线超 7 天」告警。
# 判据（离线可复算）：
#   SRC 树（默认 /srv/loongarch64nix-src，每日对齐的主线检出）HEAD 的提交时间（git log -1 --format=%ct）
#   其修改时间等于最近一次切换时间——白砚实测两台机器均如此；
#   差值超过阈值（默认 7 天）→ 调用既有告警链路发一条告警；不超 → 无输出、退出 0。
# 测试注入：
#   --src-dir DIR        指定检出树（默认 /srv/loongarch64nix-src）
#   --system-path PATH   指定代次档链接（默认 /nix/var/nix/profiles/system；它在磁盘上、不随开机重建，
#   --max-age-days N     阈值天数（默认 7）
#   --dry-run            只打印判定与将要发送的内容，不发送、不写文件
#   --alert-cmd CMD      告警命令模板（默认：nixos/cache-node/notify-failure.sh 同链路；
#                        测试时用 echo 之类的占位验证接线）
# 注意：全程不打印 webhook 地址与令牌。src 树缺失/HEAD 不可读时告警「无法判断」而不是静默通过。
set -uo pipefail

SRC_DIR=/srv/loongarch64nix-src
SYSTEM_PATH=/nix/var/nix/profiles/system
MAX_AGE_DAYS=7
DRY_RUN=0
ALERT_CMD=""

while [ $# -gt 0 ]; do
  case "$1" in
    --src-dir) SRC_DIR="${2:?需要路径}"; shift 2 ;;
    --system-path) SYSTEM_PATH="${2:?需要路径}"; shift 2 ;;
    --max-age-days) MAX_AGE_DAYS="${2:?需要数字}"; shift 2 ;;
    --dry-run) DRY_RUN=1; shift ;;
    --alert-cmd) ALERT_CMD="${2:?需要命令}"; shift 2 ;;
    *) echo "未知参数: $1" >&2; exit 2 ;;
  esac
done

now=$(date +%s)
threshold=$((MAX_AGE_DAYS * 86400))

# 主线检出树 HEAD 的提交时间
if [ ! -d "$SRC_DIR/.git" ] && [ ! -f "$SRC_DIR/.git" ]; then
  echo "LAG_UNKNOWN: 无法判断（检出树不可读：$SRC_DIR 不是 git 仓库）——需要人工确认" >&2
  exit 1
fi
src_ct=$(git -C "$SRC_DIR" log -1 --format=%ct 2>/dev/null)
if ! printf '%s' "$src_ct" | grep -qE '^[0-9]+$'; then
  echo "LAG_UNKNOWN: 无法判断（读不到检出树 HEAD 提交时间）——需要人工确认" >&2
  exit 1
fi

# 运行系统代次的切换时间
if [ ! -e "$SYSTEM_PATH" ]; then
  echo "LAG_UNKNOWN: 无法判断（运行系统代次路径不可读：$SYSTEM_PATH）——需要人工确认" >&2
  exit 1
fi
sys_ct=$(stat -c %Y "$SYSTEM_PATH" 2>/dev/null)
if ! printf '%s' "$sys_ct" | grep -qE '^[0-9]+$'; then
  echo "LAG_UNKNOWN: 无法判断（读不到代次切换时间）——需要人工确认" >&2
  exit 1
fi

lag=$((now - src_ct))          # 主线树 HEAD 距今
behind=$((src_ct - sys_ct))    # 运行系统落后主线检出树多少秒（src HEAD 比系统代次新多少；可为负=系统比树还新）

src_date=$(date -d "@$src_ct" '+%Y-%m-%d %H:%M' 2>/dev/null || echo "$src_ct")
sys_date=$(date -d "@$sys_ct" '+%Y-%m-%d %H:%M' 2>/dev/null || echo "$sys_ct")

echo "判定：检出树 HEAD=$src_date；运行系统代次=$sys_date；系统落后检出树 $((behind / 86400)) 天 $((behind % 86400 / 3600)) 小时；阈值 $MAX_AGE_DAYS 天"

if [ "$behind" -le "$threshold" ]; then
  exit 0
fi

msg="构建机系统落后主线：运行系统代次 $sys_date 落后检出树 HEAD（$src_date）$((behind / 86400)) 天（阈值 $MAX_AGE_DAYS 天）——请安排一次系统切换"

if [ "$DRY_RUN" = "1" ]; then
  echo "[dry-run] 将发送告警：$msg"
  exit 0
fi

if [ -n "$ALERT_CMD" ]; then
  # 测试注入：占位命令验证接线
  eval "$ALERT_CMD \"$msg\""
else
  dir=$(dirname "$0")
  if [ -z "${UNSTABLE_NOTIFY:-}" ]; then
  echo "告警链路未配置（UNSTABLE_NOTIFY 未设置）——本次失败将无人知晓，需要人工处理" >&2
  exit 1
fi
"$UNSTABLE_NOTIFY" --stage service --pkg check-lag --error "$msg" || echo "告警链路调用失败（notify-failure 非零退出），告警内容已打印在上文" >&2
fi
exit 0
