#!/usr/bin/env bash
# 两把二进制缓存签名私钥的离线备份包（#108，docs/28）。
#
# 在持有私钥的机器（正常是龙芯笔记本 192.168.50.244）上运行；默认只演练，不复制任何文件。
#   backup-signing-keys.sh --out <目录>          # 演练：打印会复制哪些文件、大小、SHA-256、目标位置
#   backup-signing-keys.sh --out <目录> --apply  # 真做：生成备份包（目录 0700、副本 0600、SHA256SUMS、README）
#
# 备份包生成后，由 Human 把它复制到自己掌握的目录（宿主机上 0700 的私人目录）并建议再放一份到离线介质；
# 复制过去的核对办法：在目标目录里 `sha256sum -c SHA256SUMS`。
#
# 纪律：
# - 不打印密钥内容，只打印校验值与大小；私钥不进仓库、不进对话。
# - 笔记本上的原件不动（只读复制）。
# - 目标目录非空时拒绝执行（要覆盖先手工清空或加 --force）。
#
# 测试/演练时可用环境变量覆盖两把私钥的位置：
#   STABLE_KEY=/tmp/fake-stable.secret UNSTABLE_KEY=/tmp/fake-unstable.secret \
#     bash nixos/cache-node/backup-signing-keys.sh --out /tmp/bk --apply
set -euo pipefail

STABLE_KEY=${STABLE_KEY:-/etc/nix/loongarch64nix.secret}
UNSTABLE_KEY=${UNSTABLE_KEY:-/etc/nix/loongarch64nix-unstable.secret}
OUT=""
APPLY=0
FORCE=0

usage() {
  sed -n '2,18p' "$0" | sed 's/^# \{0,1\}//'
  exit "${1:-0}"
}

while [ $# -gt 0 ]; do
  case "$1" in
    --out) OUT="${2:?--out 需要一个目录}"; shift 2 ;;
    --apply) APPLY=1; shift ;;
    --force) FORCE=1; shift ;;
    -h|--help) usage 0 ;;
    *) echo "未知参数：$1" >&2; usage 2 ;;
  esac
done
[ -n "$OUT" ] || { echo "缺少 --out <目录>" >&2; usage 2; }

KEYS=("$STABLE_KEY" "$UNSTABLE_KEY")
for k in "${KEYS[@]}"; do
  [ -f "$k" ] || { echo "找不到私钥：$k" >&2; exit 1; }
done

echo "== 备份计划（$( [ "$APPLY" = 1 ] && echo 真做 || echo 演练 )）"
echo "目标目录：$OUT"
for k in "${KEYS[@]}"; do
  size=$(stat -c %s "$k")
  perm=$(stat -c %a "$k")
  [ "$perm" = "600" ] || echo "⚠ 警告：$k 权限是 $perm（应为 600）"
  printf '  %s（%s 字节，权限 %s）\n    SHA-256 %s\n' "$k" "$size" "$perm" "$(sha256sum "$k" | cut -d' ' -f1)"
done

if [ "$APPLY" != 1 ]; then
  echo "== 演练结束：没有复制任何文件。确认无误后加 --apply 执行。"
  exit 0
fi

if [ -e "$OUT" ] && [ -n "$(ls -A "$OUT" 2>/dev/null || true)" ]; then
  [ "$FORCE" = 1 ] || { echo "目标目录非空：$OUT（要覆盖先清空或加 --force）" >&2; exit 1; }
fi
umask 077
install -d -m 700 "$OUT"

names=()
for k in "${KEYS[@]}"; do
  name=$(basename "$k")
  names+=("$name")
  cp -a "$k" "$OUT/$name"
  chmod 600 "$OUT/$name"
  src=$(sha256sum "$k" | cut -d' ' -f1)
  dst=$(sha256sum "$OUT/$name" | cut -d' ' -f1)
  [ "$src" = "$dst" ] || { echo "复制后校验不一致：$name" >&2; exit 1; }
done

( cd "$OUT" && sha256sum "${names[@]}" > SHA256SUMS && chmod 600 SHA256SUMS )
cat > "$OUT/README.txt" <<'EOF'
两把二进制缓存签名私钥的离线备份（LoongArch64-NixOS 项目，docs/28）。

这里是什么：
  loongarch64nix.secret          stable 缓存（…/cache）的签名私钥
  loongarch64nix-unstable.secret unstable 缓存（…/cache-unstable）的签名私钥
  SHA256SUMS                     两个文件的校验值

怎么保管：
  - 整个目录只给 Human 本人读写（目录 0700、文件 0600）。
  - 建议把整个目录再复制到移动硬盘或其他离线介质；两份介质分开放。
  - 不要把文件内容贴进聊天、仓库或任何文档。

怎么核对（在本目录执行）：
  sha256sum -c SHA256SUMS        # 以退出码 0 为准（中文环境每行显示「成功」）

复制到宿主机并核对通过后：删除笔记本上的备份包目录（里面是私钥副本），只保留宿主机上 Human 保管的这一份。

怎么找回使用（在龙芯笔记本上）：
  install -o root -g root -m 600 loongarch64nix.secret /etc/nix/loongarch64nix.secret
  install -o root -g root -m 600 loongarch64nix-unstable.secret /etc/nix/loongarch64nix-unstable.secret
  然后用备份副本对同一个已发布产物重签一次、与公钥验签通过（验完删临时结果），再恢复发布。

完整的换钥与找回步骤见仓库 docs/28-signing-keys.md。
EOF
chmod 600 "$OUT/README.txt"

echo "== 备份包已生成：$OUT"
ls -la "$OUT"
echo "== 下一步：把这个目录复制到 Human 掌握的目录，在那边执行 sha256sum -c SHA256SUMS；"
echo "   核对通过后删除笔记本上的备份包目录（里面是私钥副本）：rm -rf $OUT"
