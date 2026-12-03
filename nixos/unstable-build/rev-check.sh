#!/usr/bin/env bash
# R10（#78）：查 loong-master head 并更新 rev 文件（观澜方案 A）。
# 规则：
#   * 只接受 40 位小写十六进制 sha；否则视为非法，保持旧值 + 告警（绝不写空）；
#   * 与文件内容相同 → 不动；不同 → 原子写入（0600）+ status 记录 rev bump；
#   * API 失败/限流/超时 → 保持旧值 + 告警，退出码 0（不阻断构建）。
# 可测试性：UNSTABLE_REV_FILE / UNSTABLE_GITHUB_API / UNSTABLE_BASE 可覆盖。
# 注意（不可检测的边界）：只认完整 sha；上游 rebase 强推「同 sha 不同内容」检测不到（见 docs/15 §15.17）。
set -uo pipefail

REV_FILE=${UNSTABLE_REV_FILE:-/etc/nix/loongarch64nix-unstable-rev}
API=${UNSTABLE_GITHUB_API:-https://api.github.com/repos/loongson-community/nixpkgs/commits/loong-master}
BASE=${UNSTABLE_BASE:-/srv/unstable-build}
STATUS="$BASE/rev.json"
TS=$(date -u +%Y-%m-%dT%H:%M:%SZ)

warn() {
  echo "WARN $*" >&2
  printf '{"ts":"%s","result":"warn","message":"%s","rev_file":"%s"}\n' \
    "$TS" "$(printf '%s' "$*" | sed 's/"/\\"/g')" "$REV_FILE" > "$STATUS" 2>/dev/null || true
}

cur=""
[ -f "$REV_FILE" ] && cur=$(tr -d '[:space:]' < "$REV_FILE" 2>/dev/null || true)

# 拉 head（curl 失败 = API 不可达；超时 20s，不无限等）
if ! resp=$(curl -fsSL --max-time 20 -H 'Accept: application/vnd.github+json' "$API" 2>/dev/null); then
  warn "GitHub API 不可达，保持旧值 '${cur:-<empty>}'"
  exit 0
fi

sha=$(printf '%s' "$resp" | python3 -c 'import sys,json;print(json.load(sys.stdin)["sha"])' 2>/dev/null || true)
if ! printf '%s' "$sha" | grep -qE '^[0-9a-f]{40}$'; then
  warn "API 返回非法 sha '${sha:-<empty>}'，保持旧值 '${cur:-<empty>}'"
  exit 0
fi

if [ "$sha" = "$cur" ]; then
  printf '{"ts":"%s","result":"same","rev":"%s"}\n' "$TS" "$sha" > "$STATUS"
  echo "rev 未变：$sha"
  exit 0
fi

# 原子写入（同目录 mktemp → chmod 600 → mv），确保不会留下空/半截文件
dir=$(dirname "$REV_FILE")
mkdir -p "$dir"
tmp=$(mktemp "$dir/.rev.XXXXXX") || { warn "无法创建临时文件（$dir），保持旧值"; exit 0; }
printf '%s\n' "$sha" > "$tmp"
chmod 600 "$tmp"
mv -f "$tmp" "$REV_FILE"
chmod 600 "$REV_FILE"
printf '{"ts":"%s","result":"bump","old":"%s","new":"%s"}\n' "$TS" "$cur" "$sha" > "$STATUS"
echo "rev bump：${cur:-<none>} -> $sha"
