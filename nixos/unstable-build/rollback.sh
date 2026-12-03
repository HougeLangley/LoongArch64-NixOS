#!/usr/bin/env bash
# 回退预案（#77）：按批次撤销一次坏发布的产物（本地独立缓存 + 可选 VPS）。
#
# 用法：
#   ./rollback.sh --batch p4-curated1 [--dry-run] [--yes] [--sync]
# 规则：
#   * 只处理 state.jsonl 里 batch 匹配且 status=ok 的记录；
#   * 引用保护：若某目标路径仍被「批次外」的 narinfo 引用（作为其他包的依赖），不删；
#   * --dry-run 只列清单（含字节数），--yes 跳过交互确认；
#   * --sync 在本地删除后对 VPS 做一次 rsync --delete（带本地 narinfo >= 50 的安全门槛）。
set -uo pipefail

BASE=${UNSTABLE_BASE:-/srv/unstable-build}
STATE=${UNSTABLE_STATE:-$BASE/state.jsonl}
CACHE=${UNSTABLE_CACHE:-/srv/loongarch64nix-cache-unstable}
VPS=${UNSTABLE_VPS:-root@43.132.149.98}
VPS_CACHE=${UNSTABLE_VPS_CACHE:-/srv/http/cache-unstable}
BATCH=""
DRY=0
YES=0
SYNC=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --batch) BATCH="${2:-}"; shift 2 ;;
    --dry-run) DRY=1; shift ;;
    --yes) YES=1; shift ;;
    --sync) SYNC=1; shift ;;
    -h|--help) sed -n '2,14p' "$0"; exit 0 ;;
    *) echo "未知参数：$1"; exit 2 ;;
  esac
done
[[ -n "$BATCH" ]] || { echo "缺少 --batch <名称>"; exit 2; }
[[ -f "$STATE" ]] || { echo "state 不存在：$STATE"; exit 2; }

mapfile -t LINES < <(python3 - "$STATE" "$CACHE" "$BATCH" <<'PY'
import json, os, sys
state, cache, batch = sys.argv[1], sys.argv[2], sys.argv[3]
recs = []
with open(state) as f:
    for line in f:
        line = line.strip()
        if line:
            try: recs.append(json.loads(line))
            except json.JSONDecodeError: pass
targets = set()
for r in recs:
    if r.get("batch") == batch and r.get("status") == "ok":
        for p in (r.get("out") or []):
            targets.add(os.path.basename(p).split("-")[0])
# 批外 narinfo 的引用集合（用于引用保护）
protected_by = {}
for name in os.listdir(cache):
    if not name.endswith(".narinfo"): continue
    h = name[: -len(".narinfo")]
    if h in targets: continue
    try:
        with open(os.path.join(cache, name), errors="ignore") as f:
            for line in f:
                if line.startswith("References:"):
                    for ref in line.split(":", 1)[1].split():
                        # References 是完整 store 名（哈希-名字-版本），targets 是裸哈希，统一归一到裸哈希
                        protected_by.setdefault(ref.split("-")[0], set()).add(name)
    except OSError:
        pass
protected = sorted(h for h in targets if h in protected_by)
deletable = sorted(h for h in targets if h not in protected_by)
print("targets", len(targets), "deletable", len(deletable), "protected", len(protected))
for h in protected:
    print("PROTECTED " + h + " " + ",".join(sorted(protected_by[h])))
for h in deletable:
    nf = os.path.join(cache, h + ".narinfo")
    url = ""
    size = 0
    if os.path.exists(nf):
        with open(nf, errors="ignore") as f:
            for line in f:
                if line.startswith("URL:"): url = line.split(":", 1)[1].strip()
                elif line.startswith("NarSize:"):
                    try: size = int(line.split(":", 1)[1].strip())
                    except ValueError: size = 0
    print("DELETE " + h + " " + url + " " + str(size))
PY
)

TARGETS=0; DELETABLE=0; BYTES=0
for line in "${LINES[@]}"; do
  case "$line" in
    targets*) TARGETS=$(echo "$line" | awk '{print $2}'); DELETABLE=$(echo "$line" | awk '{print $4}') ;;
    "PROTECTED "*) echo "  引用保护（不删）：${line#PROTECTED }" ;;
    DELETE*) h=$(echo "$line" | awk '{print $2}'); url=$(echo "$line" | awk '{print $3}'); sz=$(echo "$line" | awk '{print $4}'); BYTES=$((BYTES+sz)); echo "  删除 $h ($url)"; echo "$h|$url" >> /tmp/rollback-list.$$ ;;
  esac
done
echo "批次 $BATCH：目标 $TARGETS 个，可删 $DELETABLE 个，约 $((BYTES/1024/1024)) MiB"
[[ "$DELETABLE" -gt 0 ]] || { echo "无可删除项"; rm -f /tmp/rollback-list.$$; exit 0; }
if [[ "$DRY" == 1 ]]; then echo "(dry-run，未删除)"; rm -f /tmp/rollback-list.$$; exit 0; fi
if [[ "$YES" != 1 ]]; then
  read -r -p "确认从本地缓存删除以上 $DELETABLE 个路径？输入 YES 继续：" ans
  [[ "$ans" == "YES" ]] || { echo "已取消"; rm -f /tmp/rollback-list.$$; exit 1; }
fi
while IFS='|' read -r h url; do
  rm -f "$CACHE/$h.narinfo"
  [[ -n "$url" ]] && rm -f "$CACHE/$url"
done < /tmp/rollback-list.$$
rm -f /tmp/rollback-list.$$
echo "本地删除完成；剩余 narinfo：$(ls "$CACHE"/*.narinfo 2>/dev/null | wc -l)"

if [[ "$SYNC" == 1 ]]; then
  n=$(ls "$CACHE"/*.narinfo 2>/dev/null | wc -l)
  if [[ "$n" -lt 50 ]]; then echo "本地 narinfo 只有 $n 条（<50），拒绝对 VPS 做 --delete"; exit 1; fi
  rsync -aW --partial --delete "$CACHE/" "$VPS:$VPS_CACHE/"
  echo "VPS 同步完成（--delete）"
fi
