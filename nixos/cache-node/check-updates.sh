#!/usr/bin/env bash
# 上游版本巡检（docs/14）：nvchecker 对比上次记录 → 写出 updates.json（有变化的包）与 status.json（给落地页/告警看）。
# 只检出、只告警：高风险包类（risk=manual）不自动构建；nixpkgs 分支变化（risk=auto）由每日发布任务自然跟随。
#
# 2026-12-11（#96）加了三样：
#   1) 内核线检查（只告警）：kernel.org 有没有比配方新的稳定版；台式机上微信、QQ 依赖的内核模块 la_ow_syscall
#      有没有加载。结果写 kernel-update.json、desktop-state.json 到状态目录（随 status/ 一起同步到分发服务器）。
#   2) 「取不到」要明说：nvchecker 一条都没查到、或个别条目没查到，都记成告警，不再当成「没有变化」。
#      （2026-12-11 02:30 那次就是这样：kernel-stable 因域名解析超时没有结果，巡检却显示成功。）
#   3) 修正记录文件的读法：nvchecker 2.x 写的是 {"version": 2, "data": {…}}，要取 data 里面的内容再比。
#
# 告警怎么发：有情况就往系统日志写一条错误级别记录（journalctl -t loongarch64nix-check-updates -p err 能查到）。
#   如果环境里有 UNSTABLE_NOTIFY（告警脚本路径，和夜间构建共用），再调用它一次。
#
# 演练或排错时可用环境变量换位置，不改生产路径：
#   内核线检查的逻辑在 nixos/scripts/kernel/kernel-line-checks.sh，运行时从源码副本加载（源码副本更新后即生效）；
#   UPDATE_CHECK_SRC / UPDATE_CHECK_STATE / UPDATE_CHECK_OUT（默认值见下）；
#   UPDATE_CHECK_SKIP_MOUNT=1 跳过「缓存盘已挂载」的检查、UPDATE_CHECK_NO_LOGGER=1 不往系统日志写（都只给演练用，
#     这样演练时产生的「告警」不会混进真实的系统日志）；
#   KERNEL_WATCH_DESKTOP（默认 root@192.168.50.14）：台式机的 ssh 目标——巡检经 ssh 只读地取一行状态
#     （ssh 台式机 'bash -s -- --once' < 看守脚本），不往台式机装任何东西；
#   KERNEL_UPDATE_PROXY：查 kernel.org 直连失败后才走的代理，留空就不走代理。
set -euo pipefail
# #67: 缓存盘改为手动挂载后，盘未挂载时跳过（不报失败、不阻塞启动）
if [ "${UPDATE_CHECK_SKIP_MOUNT:-}" != 1 ] && ! mountpoint -q /srv/loongarch64nix-cache; then echo "SKIP: cache disk not mounted (/srv/loongarch64nix-cache)"; exit 0; fi
SRC="${UPDATE_CHECK_SRC:-/srv/loongarch64nix-src/nixos/cache-node}"
STATE="${UPDATE_CHECK_STATE:-/srv/loongarch64nix-cache-state}"
OUT="${UPDATE_CHECK_OUT:-/srv/loongarch64nix-cache/status}"
mkdir -p "$STATE" "$OUT"
# 三个小函数（log / json_str / alert）和「内核线检查」kernel_line 都在 nixos/scripts/kernel/kernel-line-checks.sh 里，
# 运行时从源码副本加载：巡检脚本本身被内联进系统闭包，改它要重新切换；那份文件随源码副本更新就生效。
KS="$SRC/../scripts/kernel"
if [ -f "$KS/kernel-line-checks.sh" ]; then
  . "$KS/kernel-line-checks.sh"
else
  # 源码副本还没更新到含 #96 的版本：先用最简版顶上，并把「内核线没人看」明说出来
  log() { echo "[$(date -u +%FT%TZ)] $*"; }
  alert() {
    log "!! 告警 [$1] $2"
    [ "${UPDATE_CHECK_NO_LOGGER:-}" = 1 ] || logger -t loongarch64nix-check-updates -p user.err -- "[$1] $2" || true
  }
  MISSING_KERNEL_LINE=1
fi

log "nvchecker run"
# nvchecker 2.x：oldver/newver 由配置文件的 [__config__] 指定（1.x 的 -p/--new-version 已移除）
EFF="$STATE/nvchecker-effective.toml"
{
  printf '[__config__]\noldver = "%s"\nnewver = "%s"\n\n' "$STATE/nvchecker-old.json" "$STATE/nvchecker-new.json"
  cat "$SRC/nvchecker.toml"
} > "$EFF"
nvchecker -c "$EFF" > "$STATE/nvchecker.log" 2>&1 || true

# 更新记录：只保留成功检出的。
# nvchecker 2.x 的记录文件是 {"version": 2, "data": {各条目}}——要取 data 里面的内容（#96 修正：之前把外层当成条目表，
# 于是「有变化的包」永远算不出来）。一条都没查到时不算成功：不覆盖上次的记录，退出码 3 让下面发告警。
prc=0
python3 - "$STATE" "$OUT" "$SRC/nvchecker.toml" <<'PYEOF' || prc=$?
import json, sys, pathlib, datetime
state, out = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
def load(name):
    p = state/name
    if not p.exists(): return {}
    try: d = json.loads(p.read_text())
    except ValueError: return {}
    return d.get("data", d) if isinstance(d, dict) else {}
old, new = load("nvchecker-old.json"), load("nvchecker-new.json")
cfg = pathlib.Path(sys.argv[3]).read_text()
risk, cur = {}, None
for line in cfg.splitlines():
    s = line.split("#", 1)[0].strip()          # 先去掉行尾注释：小节标题后面几乎都带着一句说明
    if s.startswith("[") and s.endswith("]") and s != "[__config__":
        cur = s[1:-1].strip(); risk.setdefault(cur, "info")
    elif cur and s.startswith("risk"): risk[cur] = s.split('"')[1]
sections = list(risk)
failed = [k for k in sections if k not in new]
def tail(n):
    p = state/"nvchecker.log"
    return p.read_text().splitlines()[-n:] if p.exists() else []
if not new:
    status = {
      "checked_at": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
      "upstream": "unknown",
      "versions": {}, "risk": risk, "changes": {}, "failed": sections,
      "note": "这次一条上游版本都没查到（多半是网络或域名解析问题），不是「没有变化」；last_known 是上次成功的结果。",
      "last_known": old,
      "log_tail": tail(8),
    }
    (out/"status.json").write_text(json.dumps(status, indent=2, ensure_ascii=False) + "\n")
    print("NO-DATA: 上游版本一条都没查到")
    sys.exit(3)
changes = {k: {"old": old.get(k, "?"), "new": v, "risk": risk.get(k, "info")} for k, v in new.items() if old.get(k) != v}
(out/"updates.json").write_text(json.dumps(changes, indent=2) + "\n")
status = {
  "checked_at": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
  "upstream": "partial" if failed else "ok",
  "versions": new,
  "risk": risk,
  "changes": changes,
  "failed": failed,
  "log_tail": tail(5),
}
(out/"status.json").write_text(json.dumps(status, indent=2, ensure_ascii=False) + "\n")
(state/"nvchecker-old.json").write_text(json.dumps(new, indent=2) + "\n")
print(json.dumps(changes, ensure_ascii=False) if changes else "no changes")
if failed: print("FAILED: " + " ".join(failed))
PYEOF
if [ "$prc" = 3 ]; then
  alert upstream-versions "取不到上游版本：nvchecker 一条都没查到（多半是网络或域名解析问题，不是「没有变化」）。日志：$STATE/nvchecker.log"
elif [ "$prc" != 0 ]; then
  alert upstream-versions "整理上游版本结果时出错（退出码 $prc）"
else
  failed="$(python3 -c 'import json,sys; print(" ".join(json.load(open(sys.argv[1])).get("failed", [])))' "$OUT/status.json" 2>/dev/null || true)"
  [ -z "$failed" ] || alert upstream-versions "这些上游版本没查到（不是没有新版）：$failed。日志：$STATE/nvchecker.log"
fi

# ---- 内核线两项检查（#96）：只告警，不改构建与发布。逻辑在 nixos/scripts/kernel/kernel-line-checks.sh ----
if [ "${MISSING_KERNEL_LINE:-}" = 1 ]; then
  alert kernel-line "找不到 $KS/kernel-line-checks.sh：源码副本还没更新到含 #96 的版本，kernel.org 新版本和台式机模块加载都没人看"
else
  kernel_line
fi

log "status written: $(ls "$OUT")"
