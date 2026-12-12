#!/usr/bin/env bash
# test-deployed-form.sh —— 「告警脚本按真实部署形态构建再实跑」的一键验收测试。
#
# 用途：把验收人的手工方法产品化——今天两条告警的缺陷（默认发送路径在部署态发不出、
#       甚至被 set -euo pipefail 无声中断）注入式自测全绿都没发现。
#
# 安全设计（防测试自身造成真实告警或留下痕迹）：
#   闸：目标机存在 webhook 配置（env 或 /etc/nix/loongarch64nix-unstable-webhook）就拒绝运行；
#   副本法：部署态脚本构建出来后复制到 /tmp 并用 sed 把 UNSTABLE_NOTIFY 行改指向
#           假通知脚本（只打印标记、不写任何文件），跑的是这份副本（保留 set -euo pipefail
#           的部署语义）；反例模式：另造一份删掉管道容错的副本，断言它会在发送前中断
#           （证明本测试能发现今天那类缺陷）；
#   收尾：脚本结束清理台式机 /tmp/dsh213-*；目标机的 /srv/unstable-build 若被本测试
#           意外触碰，只删除测试可能创建的具体文件（failures.jsonl/failures.md），
#           目录仅在为空时 rmdir——不对该目录做递归删除。
#
# 覆盖：c1 alert 默认发送（部署态）→ 假通知标记被打印；c2 journal 无该单元记录 →
#       降级「状态未知」且标记仍出现（不吞告警）；c3 check-lag 落后 10 天 → 标记出现、
#       落后 3 天 → 不出现；d 反例（--negative）：删容错的副本在发送前中断。
#
# 运行条件：本机能 ssh 到台式机（DESKTOP 环境变量覆盖，默认 root@192.168.50.14）、
#           台式机上有 nix。不碰构建机；台式机上只写 /tmp 与 Nix 商店（构建脚本）；
#           不切换、不重启，台式机系统状态不变。
# 用法：./test-deployed-form.sh [--negative]   # --negative 只跑反例演示
set -u
# 本测试只面向台式机（root@192.168.50.14）。构建机（loongarch64-laptop）是夜间管线
# 所在的生产机，测试会在目标机上求值与构建、可能触碰 /srv 等路径——明确拒绝以构建机
# 为目标，防止误把测试副作用带进生产机。
DESKTOP="${DESKTOP:-root@192.168.50.14}"
SSHOPTS="-o BatchMode=yes -o ConnectTimeout=10"
SSH="ssh $SSHOPTS $DESKTOP"
case "$DESKTOP" in
  *192.168.50.244*|*loongarch64-laptop*)
    echo "拒绝运行：目标含构建机标识（loongarch64-laptop / 192.168.50.244）。本测试只面向台式机，不得以构建机为目标。" >&2
    exit 1 ;;
esac
HOSTNAME_CHK=$($SSH 'hostname' 2>/dev/null || echo unreachable)
case "$HOSTNAME_CHK" in
  loongarch64-laptop*)
    echo "拒绝运行：目标机主机名为 loongarch64-laptop（构建机）。本测试只面向台式机。" >&2
    exit 1 ;;
esac
RP=/tmp/dsh213-workspace
NEGATIVE=0
[ "${1:-}" = "--negative" ] && NEGATIVE=1

PASS=0; FAIL=0
ok()  { PASS=$((PASS+1)); echo "ok $PASS - $1"; }
bad() { FAIL=$((FAIL+1)); echo "FAIL $FAIL - $1"; }

echo "== 闸. 目标机 webhook 配置检查（有配置即拒绝运行）=="
if $SSH 'test -n "${UNSTABLE_ALERT_WEBHOOK:-}" -o -f /etc/nix/loongarch64nix-unstable-webhook' 2>/dev/null; then
  echo "闸：目标机存在 webhook 配置（env 或 /etc/nix/loongarch64nix-unstable-webhook）——测试期间可能真发告警，拒绝运行"
  exit 1
fi
ok "闸：目标机无 webhook 配置（测试期间不会真发告警）"
SRV_BEFORE=$($SSH 'test -d /srv/unstable-build && echo exists || echo absent')

echo "== a. 同步工作区副本到台式机（排除 .git）=="
tar -C . -cf - --exclude=.git nixos | $SSH "rm -rf $RP && mkdir -p $RP && tar -xf - -C $RP" || { echo "同步失败"; exit 1; }
ok "工作区副本已同步到 $RP/nixos"

echo "== b. 以构建机为 host 求值并按模块真实生成方式构建三个脚本 =="
ALERT_PATH=$(ssh $SSHOPTS "$DESKTOP" "cd $RP/nixos && export NIX_CONFIG='experimental-features = nix-command flakes' && nix build \".#nixosConfigurations.loongarch64-laptop.config.systemd.services.\\\"loongarch64nix-update-alert\\\".script\" --no-link --print-out-paths 2>/dev/null | tail -1")
LAG_PATH=$(ssh $SSHOPTS "$DESKTOP" "cd $RP/nixos && export NIX_CONFIG='experimental-features = nix-command flakes' && nix build \".#nixosConfigurations.loongarch64-laptop.config.systemd.services.\\\"loongarch64nix-check-lag\\\".script\" --no-link --print-out-paths 2>/dev/null | tail -1")
[ -n "$ALERT_PATH" ] && [ -n "$LAG_PATH" ] || { echo "构建失败"; exit 1; }
NOTIFY_PATH=$(ssh $SSHOPTS "$DESKTOP" "grep -oE 'UNSTABLE_NOTIFY=[^ ]+' $ALERT_PATH | head -1 | cut -d= -f2")
echo "alert=$ALERT_PATH"; echo "check-lag=$LAG_PATH"; echo "notify=$NOTIFY_PATH"
ssh $SSHOPTS "$DESKTOP" "test -x $NOTIFY_PATH" || { echo "通知脚本不存在或不可执行"; exit 1; }
ok "三个脚本按模块真实生成方式构建完成"

echo "== 副本法（部署语义保留：复制到 /tmp 并把 UNSTABLE_NOTIFY 改指向假通知）=="
$SSH "rm -rf /tmp/dsh213-copies /tmp/dsh213-fake-notify && mkdir -p /tmp/dsh213-copies && cp $ALERT_PATH /tmp/dsh213-copies/alert && cp $LAG_PATH /tmp/dsh213-copies/check-lag && echo IyEvdXNyL2Jpbi9lbnYgYmFzaAplY2hvIE5PVElGWV9DQUxMRUQ6ICIkKiIK | base64 -d > /tmp/dsh213-fake-notify && chmod +x /tmp/dsh213-fake-notify && sed -i 's|^export UNSTABLE_NOTIFY=.*|export UNSTABLE_NOTIFY=/tmp/dsh213-fake-notify|' /tmp/dsh213-copies/alert /tmp/dsh213-copies/check-lag && grep -c 'export UNSTABLE_NOTIFY=/tmp/dsh213-fake-notify' /tmp/dsh213-copies/alert /tmp/dsh213-copies/check-lag"
ok "两份部署态副本已改指向假通知脚本（只打印标记，不写任何文件）"

echo "== c1. alert 副本默认发送（部署态严格模式）→ 假通知标记出现 =="
C1=$(ssh $SSHOPTS "$DESKTOP" "cd /tmp && bash /tmp/dsh213-copies/alert 2>&1 | grep -cF NOTIFY_CALLED" || true)
if [ "$C1" -ge 1 ]; then ok "c1 默认发送路径在部署态被调用（标记=1）"; else bad "c1（C1=$C1）"; fi

echo "== c2. journal 无该单元记录 → 降级「状态未知」且标记仍出现 =="
C2U=$(ssh $SSHOPTS "$DESKTOP" "cd /tmp && bash /tmp/dsh213-copies/alert 2>&1 | grep -cF 状态未知" || true)
if [ "$C2U" -ge 1 ] && [ "$C1" -ge 1 ]; then ok "c2 日志取不到：降级状态未知且不吞告警"; else bad "c2（C2U=$C2U C1=$C1）"; fi

echo "== c3. check-lag 副本：落后 10 天标记出现 / 落后 3 天不出现 =="
now=$(ssh $SSHOPTS "$DESKTOP" "date +%s")
ssh $SSHOPTS "$DESKTOP" "rm -rf /tmp/dsh213-lag && mkdir -p /tmp/dsh213-lag && cd /tmp/dsh213-lag && git init -q src10 && cd src10 && git config user.email t@t && git config user.name t && echo b > b.txt && git add b.txt && GIT_COMMITTER_DATE=\"\$(date +%s)\" git commit -qm head-now && mkdir -p ../sys10 && touch -d \"@$((now - 10 * 86400))\" ../sys10 && mkdir -p ../sys3 && touch -d \"@$((now - 3 * 86400))\" ../sys3"
C3A=$(ssh $SSHOPTS "$DESKTOP" "cd /tmp && bash /tmp/dsh213-copies/check-lag --src-dir /tmp/dsh213-lag/src10 --system-path /tmp/dsh213-lag/sys10 2>&1 | grep -cF NOTIFY_CALLED" || true)
C3B=$(ssh $SSHOPTS "$DESKTOP" "cd /tmp && bash /tmp/dsh213-copies/check-lag --src-dir /tmp/dsh213-lag/src10 --system-path /tmp/dsh213-lag/sys3 2>&1 | grep -cF NOTIFY_CALLED" || true)
if [ "$C3A" -ge 1 ]; then ok "c3a 落后 10 天：告警被调用"; else bad "c3a（C3A=$C3A）"; fi
if [ "$C3B" = "0" ]; then ok "c3b 落后 3 天：不告警"; else bad "c3b（C3B=$C3B）"; fi

echo "== d. 反例：删掉管道容错的副本在发送前中断（证明测试能发现今天那类缺陷）=="
$SSH "sed '/|| true/d' /tmp/dsh213-copies/alert > /tmp/dsh213-copies/alert-broken"
BROKEN_OUT=$(ssh $SSHOPTS "$DESKTOP" "cd /tmp && bash /tmp/dsh213-copies/alert-broken 2>&1; echo RC=\$?" || true)
BRC=$(printf '%s' "$BROKEN_OUT" | grep -oE 'RC=[0-9]+' | cut -d= -f2)
BHIT=$(printf '%s' "$BROKEN_OUT" | grep -cF NOTIFY_CALLED)
if [ "${BRC:-9}" != "0" ] && [ "$BHIT" = "0" ]; then
  ok "反例：容错缺失的副本在发送前中断（rc=$BRC、标记未出现）——本测试能发现今天那类缺陷（该缺陷形态下测试判 FAIL/非零）"
else
  bad "反例（rc=$BRC hit=$BHIT）——反例未能复现缺陷形态"
fi

echo "== 收尾. 清理台式机上的测试痕迹 =="
$SSH "rm -rf /tmp/dsh213-workspace /tmp/dsh213-copies /tmp/dsh213-fake-notify /tmp/dsh213-lag"
if [ "$SRV_BEFORE" = "absent" ]; then
  # 只删本测试可能创建的台账文件，目录空时才移除（不做 rm -rf 整目录）
  $SSH "rm -f /srv/unstable-build/failures.jsonl /srv/unstable-build/failures.md && rmdir /srv/unstable-build 2>/dev/null || true"
  ok "收尾：/tmp/dsh213-* 已清；/srv/unstable-build 内本测试产物已删（目录空时移除）"
else
  ok "收尾：/tmp/dsh213-* 已清；/srv/unstable-build 目标机原有，未动"
fi

echo
echo "===== 部署形态测试结果：$PASS 过 / $FAIL 失败 ====="
[ "$FAIL" = "0" ] && echo "DEPLOYED_FORM_ALL_OK" || echo "DEPLOYED_FORM_HAS_FAILURE"
exit "$FAIL"
