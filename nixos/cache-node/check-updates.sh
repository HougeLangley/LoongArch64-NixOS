#!/usr/bin/env bash
# 上游版本巡检（docs/14）：nvchecker 对比上次记录 → 写出 updates.json（有变化的包）与 status.json（给落地页/告警看）。
# 只检出、只告警：高风险包类（risk=manual）不自动构建；nixpkgs 分支变化（risk=auto）由每日发布任务自然跟随。
set -euo pipefail
# #67: 缓存盘改为手动挂载后，盘未挂载时跳过（不报失败、不阻塞启动）
if ! mountpoint -q /srv/loongarch64nix-cache; then echo "SKIP: cache disk not mounted (/srv/loongarch64nix-cache)"; exit 0; fi
SRC=/srv/loongarch64nix-src/nixos/cache-node
STATE=/srv/loongarch64nix-cache-state
OUT=/srv/loongarch64nix-cache/status
mkdir -p "$STATE" "$OUT"
log() { echo "[$(date -u +%FT%TZ)] $*"; }

log "nvchecker run"
# nvchecker 2.x：oldver/newver 由配置文件的 [__config__] 指定（1.x 的 -p/--new-version 已移除）
EFF="$STATE/nvchecker-effective.toml"
{
  printf '[__config__]\noldver = "%s"\nnewver = "%s"\n\n' "$STATE/nvchecker-old.json" "$STATE/nvchecker-new.json"
  cat "$SRC/nvchecker.toml"
} > "$EFF"
nvchecker -c "$EFF" > "$STATE/nvchecker.log" 2>&1 || true

# 更新记录：只保留成功检出的
python3 - "$STATE" "$OUT" <<'PY'
import json, sys, pathlib, datetime
state, out = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
old = json.loads((state/"nvchecker-old.json").read_text()) if (state/"nvchecker-old.json").exists() else {}
new = json.loads((state/"nvchecker-new.json").read_text()) if (state/"nvchecker-new.json").exists() else {}
cfg = (pathlib.Path("/srv/loongarch64nix-src/nixos/cache-node")/"nvchecker.toml").read_text()
risk = {}
cur = None
for line in cfg.splitlines():
    s = line.strip()
    if s.startswith("[") and s.endswith("]"): cur = s[1:-1]
    elif cur and s.startswith("risk"): risk[cur] = s.split('"')[1]
changes = {k: {"old": old.get(k, "?"), "new": v, "risk": risk.get(k, "info")} for k, v in new.items() if old.get(k) != v}
(out/"updates.json").write_text(json.dumps(changes, indent=2) + "\n")
status = {
  "checked_at": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
  "versions": new,
  "risk": risk,
  "changes": changes,
  "log_tail": (state/"nvchecker.log").read_text().splitlines()[-5:],
}
(out/"status.json").write_text(json.dumps(status, indent=2, ensure_ascii=False) + "\n")
(state/"nvchecker-old.json").write_text(json.dumps(new, indent=2) + "\n")
print(json.dumps(changes)) if changes else print("no changes")
PY
log "status written: $(ls "$OUT")"
