#!/usr/bin/env bash
# test-module-generation.sh —— 夜间管线模块「生成结果」的回归测试（一键、宿主机触发）。
#
# 沿用 test-deployed-form.sh（部署形态测试）的骨架：闸 → 同步工作区副本到台式机 →
# 以构建机（loongarch64-laptop）为 host 求值并按模块真实生成方式产出四实例的
# 包装脚本文本与定时器配置 → 逐项断言 → 反例（故意改坏一份副本，断言检查会失败）。
# 本测试不改模块、不改 test-deployed-form.sh；台式机只写自建工作目录 /root/dsh214-tmp 与 Nix 商店。
# 工作目录说明：台式机的 /tmp 由 systemd-tmpfiles-clean 每日 08:41 按龄清理（NixOS 默认，
# 实测文件不会数分钟内消失——早前的误判是调试脚本自身的变量转义缺陷）；本测试仍使用
# 独立工作目录 /root/dsh214-tmp（测试结束自清），为的是与台式机 /tmp 的其它使用者隔离。
#
# 断言对象（四个实例）：
#   a. 三个常规段：状态目录 /srv/unstable-build、队列副本来自常规队列、预算 270/240/240、
#      硬超时 5h、定时器 01:00/07:30/13:00 与 Persistent 语义；
#   b. 重包实例：状态目录 /srv/unstable-build-heavy、队列副本来自重包队列、预算 280、
#      硬超时 5h、定时器周日 19:00 且不补跑；跳过公网发布/状态页同步、保留用自己的台账；
#   c. 四个实例都有告警接线（UNSTABLE_NOTIFY/trap）且 run.py 为商店路径。
#
# 运行条件：本机能 ssh 到台式机（DESKTOP 环境变量覆盖）、台式机上有 nix。
set -u
DESKTOP="${DESKTOP:-root@192.168.50.14}"
# c4b 的小派生构建必须在构建机（不在台式机构建）；台式机那条线只做求值。
BUILD_HOST="${BUILD_HOST:-root@192.168.50.244}"
SSHOPTS="-o BatchMode=yes -o ConnectTimeout=10"
SCRATCH="/root/dsh214-tmp-$$"
BUILD_SCRATCH="/root/dsh338-tmp-$$"

PASS=0; FAIL=0
ok()  { PASS=$((PASS+1)); echo "ok $PASS - $1"; }
bad() { FAIL=$((FAIL+1)); echo "FAIL $FAIL - $1"; }
cleanup() {
  ssh -o BatchMode=yes "$DESKTOP" "rm -rf $SCRATCH" 2>/dev/null
  ssh -o BatchMode=yes "$BUILD_HOST" "rm -rf $BUILD_SCRATCH" 2>/dev/null
}
trap cleanup EXIT

# 本测试只面向台式机（root@192.168.50.14）。构建机（loongarch64-laptop）是夜间管线
# 所在的生产机，测试会在目标机上求值——明确拒绝以构建机为目标（双层校验，与部署形态测试同一写法）。
case "$DESKTOP" in
  *192.168.50.244*|*loongarch64-laptop*)
    echo "拒绝运行：目标含构建机标识（loongarch64-laptop / 192.168.50.244）。本测试只面向台式机。" >&2
    exit 1 ;;
esac
HOSTNAME_CHK=$(ssh -o BatchMode=yes "$DESKTOP" 'hostname' 2>/dev/null || echo unreachable)
case "$HOSTNAME_CHK" in
  loongarch64-laptop*)
    echo "拒绝运行：目标机主机名为 loongarch64-laptop（构建机）。本测试只面向台式机。" >&2
    exit 1 ;;
esac

echo "== 闸. 目标机 webhook 配置检查（有配置即拒绝运行）=="
if ssh -o BatchMode=yes "$DESKTOP" 'test -n "${UNSTABLE_ALERT_WEBHOOK:-}" -o -f /etc/nix/loongarch64nix-unstable-webhook' 2>/dev/null; then
  echo "闸：目标机存在 webhook 配置——测试期间可能真发告警，拒绝运行"
  exit 1
fi
ok "闸：目标机无 webhook 配置（测试期间不会真发告警）"

echo "== a. 同步工作区副本到台式机稳定工作目录 =="
ssh -o BatchMode=yes "$DESKTOP" "rm -rf $SCRATCH && mkdir -p $SCRATCH/workspace" || { echo "建目录失败"; exit 1; }
tar -C . -cf - --exclude=.git nixos | ssh -o BatchMode=yes "$DESKTOP" "tar -xf - -C $SCRATCH/workspace" || { echo "同步失败"; exit 1; }
ok "工作区副本已同步到 $SCRATCH/workspace/nixos"

echo "== b. 以构建机为 host 求值，按模块真实生成方式产出四实例的包装脚本文本与定时器 =="
cat > /tmp/dsh214-eval.sh <<'REMOTE'
#!/usr/bin/env bash
set -u
export NIX_CONFIG="experimental-features = nix-command flakes"
cd ${SCRATCH:-/root/dsh214-tmp}/workspace/nixos
for inst in build build-cont1 build-cont2 build-heavy; do
  nix eval --raw ".#nixosConfigurations.loongarch64-laptop.config.systemd.services.\"loongarch64nix-unstable-$inst\".script" > ${SCRATCH:-/root/dsh214-tmp}/dsh214-script-$inst.txt
done
nix eval --json ".#nixosConfigurations.loongarch64-laptop.config.systemd.timers" --apply "t: builtins.mapAttrs (_: v: { cal = v.timerConfig.OnCalendar or \"\"; pers = v.timerConfig.Persistent or null; }) t" > ${SCRATCH:-/root/dsh214-tmp}/dsh214-timers.json
echo EVALDONE
head -c 300 ${SCRATCH:-/root/dsh214-tmp}/dsh214-timers.json 2>&1
echo
ls ${SCRATCH:-/root/dsh214-tmp}/ 2>&1
REMOTE
scp -q /tmp/dsh214-eval.sh "$DESKTOP:$SCRATCH/dsh214-eval.sh"
EVAL_OUT=$(ssh -o BatchMode=yes "$DESKTOP" "SCRATCH=$SCRATCH bash $SCRATCH/dsh214-eval.sh" 2>&1)
grep -q EVALDONE <<< "$EVAL_OUT" || { echo "远端求值失败"; printf '%s\n' "$(echo "$EVAL_OUT" | head -8)"; exit 1; }
declare -A SCRIPT
for inst in build build-cont1 build-cont2 build-heavy; do
  SCRIPT[$inst]="$SCRATCH/dsh214-script-$inst.txt"
  ssh -o BatchMode=yes "$DESKTOP" "test -s ${SCRIPT[$inst]}" 2>/dev/null || { echo "生成 $inst 的包装脚本文本失败"; exit 1; }
done
ok "四个实例的包装脚本文本生成完成（真实生成方式，纯求值）"
TIMER_JSON=$(ssh -o BatchMode=yes "$DESKTOP" "cat $SCRATCH/dsh214-timers.json")
echo "（诊断）TIMER_JSON 长度: ${#TIMER_JSON}"
echo "（诊断）heavy 键存在性: $(printf '%s' "$TIMER_JSON" | python3 -c "import json,sys; d=json.load(sys.stdin); print('loongarch64nix-unstable-build-heavy' in d)" 2>&1 | tail -1)"
echo "（诊断）全部键: $(printf '%s' "$TIMER_JSON" | python3 -c "import json,sys; print(sorted(json.load(sys.stdin).keys()))" 2>&1 | tail -1)"

echo "== c1. 三个常规段逐项断言 =="
expect_in_wrapper() { # $1=实例 $2=实例文件 $3=期望子串 $4=说明
  ssh -o BatchMode=yes "$DESKTOP" "grep -qF -e '$3' '$2'" 2>/dev/null && ok "$4" || bad "$4（未找到：$3）"
}
for pair in "build:270" "build-cont1:240" "build-cont2:240"; do
  inst="${pair%%:*}"; budget="${pair##*:}"
  f="${SCRIPT[$inst]}"
  expect_in_wrapper "$inst" "$f" "UNSTABLE_BASE=/srv/unstable-build" "$inst 状态目录=/srv/unstable-build"
  expect_in_wrapper "$inst" "$f" "--budget-minutes $budget" "$inst 预算=$budget 分钟"
ts_val=$(ssh -o BatchMode=yes "$DESKTOP" "cd ${SCRATCH}/workspace/nixos && NIX_CONFIG='experimental-features = nix-command flakes' nix eval --raw '.#nixosConfigurations.loongarch64-laptop.config.systemd.services.\"loongarch64nix-unstable-$inst\".serviceConfig.TimeoutStartSec'" 2>/dev/null)
[ "$ts_val" = "5h" ] && ok "$inst 硬超时=5h" || bad "$inst 硬超时=5h：异常 $ts_val"
  expect_in_wrapper "$inst" "$f" "UNSTABLE_NOTIFY=" "$inst 告警接线（UNSTABLE_NOTIFY）"
  expect_in_wrapper "$inst" "$f" "rc=\$?" "$inst 告警接线（trap ERR）"
  RP_PY=$(ssh -o BatchMode=yes "$DESKTOP" "grep -oE '/nix/store/[a-z0-9]+-loongarch64nix-unstable-run.py' '$f' | head -1")
  [ -n "$RP_PY" ] && ok "$inst run.py 为商店路径" || bad "$inst run.py 路径缺失"
done

echo "== c2. 定时器逐项断言（OnCalendar/Persistent）=="
tm_get() { printf '%s' "$TIMER_JSON" | python3 -c "import json,sys; v=json.load(sys.stdin).get('loongarch64nix-unstable-$1',{}); print(v.get('cal','缺失'), v.get('pers','缺失'))" ; }
for spec in "build:*-*-* 01:00:00:True" "build-cont1:*-*-* 07:30:00:False" "build-cont2:*-*-* 13:00:00:False" "build-heavy:Sun *-*-* 19:00:00:False"; do
  inst="${spec%%:*}"; rest="${spec#*:}"; want_cal="${rest%%:*}"; want_pers="${rest##*:}"
  got=$(tm_get "$inst")
  echo "$got" | grep -qF "$want_cal" && ok "$inst 定时器=$want_cal" || bad "$inst 定时器异常：$got"
  echo "$got" | grep -qF "$want_pers" && ok "$inst Persistent=$want_pers" || bad "$inst Persistent 异常：$got"
done

echo "== c3. 重包实例逐项断言 =="
HF="${SCRIPT[build-heavy]}"
expect_in_wrapper "heavy" "$HF" "UNSTABLE_BASE=/srv/unstable-build-heavy" "heavy 状态目录=/srv/unstable-build-heavy"
expect_in_wrapper "heavy" "$HF" "--budget-minutes 280" "heavy 预算=280 分钟"
expect_in_wrapper "heavy" "$HF" "UNSTABLE_NOTIFY=" "heavy 告警接线（UNSTABLE_NOTIFY）"
expect_in_wrapper "heavy" "$HF" "rc=\$?" "heavy 告警接线（trap ERR）"
RP_PY=$(ssh -o BatchMode=yes "$DESKTOP" "grep -oE '/nix/store/[a-z0-9]+-loongarch64nix-unstable-run.py' '$HF' | head -1")
[ -n "$RP_PY" ] && ok "heavy run.py 为商店路径" || bad "heavy run.py 路径缺失"
QH_REF=$(ssh -o BatchMode=yes "$DESKTOP" "grep -oE '/nix/store/[a-z0-9]+-loongarch64nix-unstable-queue-heavy[^ ]*' '$HF' | head -1")
[ -n "$QH_REF" ] && ok "heavy 队列副本来自重包队列（商店路径含 queue-heavy）" || bad "heavy 队列副本来源未找到"
HTS=$(ssh -o BatchMode=yes "$DESKTOP" "cd ${SCRATCH}/workspace/nixos && NIX_CONFIG='experimental-features = nix-command flakes' nix eval --raw '.#nixosConfigurations.loongarch64-laptop.config.systemd.services.\"loongarch64nix-unstable-build-heavy\".serviceConfig.TimeoutStartSec'" 2>/dev/null)
[ "$HTS" = "5h" ] && ok "heavy 硬超时=5h（300 分钟）" || bad "heavy 硬超时异常：$HTS"
# 跳过发布：包装脚本不得含发布步骤；保留用自己的台账
if ssh -o BatchMode=yes "$DESKTOP" "grep -qF -e 'STEP=publish' $HF"; then
  bad "heavy 包装脚本含发布步骤（应跳过）"
else
  ok "heavy 跳过发布（无 STEP=publish）"
fi
if ssh -o BatchMode=yes "$DESKTOP" "grep -qF -e '--state /srv/unstable-build-heavy/state.jsonl' $HF"; then
  ok "heavy 保留用自己的台账"
else
  bad "heavy 保留台账不是自己的"
fi

echo "== c3.4 周更单元切换期间不被重启断言（2026-12-13 加）=="
for want in "restartIfChanged" "stopIfChanged"; do
  v=$(ssh -o BatchMode=yes "$DESKTOP" "cd ${SCRATCH}/workspace/nixos && NIX_CONFIG='experimental-features = nix-command flakes' nix eval '.#nixosConfigurations.loongarch64-laptop.config.systemd.services.\"loongarch64nix-update\".$want'" 2>&1 | tail -1)
  [ "$v" = "false" ] && ok "周更单元 $want=false（切换不再重启/停止）" || bad "周更单元 $want 异常：$v"
done

echo "== c3.5 段末发布独立单元断言（2026-12-13 加）=="
# 生成 publish-segment 的脚本文本到远端工作目录（与其他实例同一求值方式）
ssh -o BatchMode=yes "$DESKTOP" "cd ${SCRATCH}/workspace/nixos && NIX_CONFIG='experimental-features = nix-command flakes' nix eval --raw '.#nixosConfigurations.loongarch64-laptop.config.systemd.services.\"loongarch64nix-unstable-publish-segment\".script' > $SCRATCH/dsh214-script-publish-segment.txt" || { echo "生成 publish-segment 脚本失败"; exit 1; }
ssh -o BatchMode=yes "$DESKTOP" "test -s $SCRATCH/dsh214-script-publish-segment.txt" || { echo "publish-segment 脚本文本为空"; exit 1; }
ok "publish-segment 单元脚本生成完成"
# 三个常规段：不再内联发布，改为 --no-block 触发独立单元
for inst in build build-cont1 build-cont2; do
  f="${SCRIPT[$inst]}"
  if ssh -o BatchMode=yes "$DESKTOP" "grep -qF -e 'systemctl start --no-block loongarch64nix-unstable-publish-segment.service' '$f'"; then
    ok "$inst 段脚本以 --no-block 触发独立发布单元"
  else
    bad "$inst 段脚本未触发独立发布单元"
  fi
  if ssh -o BatchMode=yes "$DESKTOP" "grep -qF -e 'STEP=publish' '$f'"; then
    bad "$inst 段脚本仍内联发布（应已移出）"
  else
    ok "$inst 段脚本不再内联发布"
  fi
done
# 独立单元内容：标记门、队列完结复核、发布、保留同步都在
PSF="$SCRATCH/dsh214-script-publish-segment.txt"
for want in "publish-request.flag" "--queue-complete" "STEP=publish" "--rsync --vps"; do
  expect_in_wrapper "publish-segment" "$PSF" "$want" "publish-segment 含 $want"
done
# 上界 6h（依据：50GiB ÷ 4MB/s ≈ 3.6h + 重试余量）
PTS=$(ssh -o BatchMode=yes "$DESKTOP" "cd ${SCRATCH}/workspace/nixos && NIX_CONFIG='experimental-features = nix-command flakes' nix eval --raw '.#nixosConfigurations.loongarch64-laptop.config.systemd.services.\"loongarch64nix-unstable-publish-segment\".serviceConfig.TimeoutStartSec'" 2>/dev/null)
[ "$PTS" = "6h" ] && ok "publish-segment 超时上界=6h" || bad "publish-segment 超时异常：$PTS"
# 无定时器：服务单元由段脚本触发，不新增定时器（timers.expected 不变）
if printf '%s' "$TIMER_JSON" | grep -qF 'publish-segment'; then
  bad "publish-segment 不应有定时器"
else
  ok "publish-segment 无定时器（由段脚本触发）"
fi

echo "== c4. Chromium 第二阶段开关（2026-12-15 加）=="
# 用临时副本里的台式机配置求值：关闭时无助手/入口；打开时助手与入口出现且字段正确。
# 不改模块、不切换任何机器；只做 nix eval（不构建系统闭包）。
cat > /tmp/dsh214-chrome-eval.sh <<'REMOTE'
#!/usr/bin/env bash
set -u
export NIX_CONFIG="experimental-features = nix-command flakes"
cd ${SCRATCH:-/root/dsh214-tmp}/workspace/nixos
nix eval --json --impure --expr '
let
  f = builtins.getFlake (toString ./.);
  lib = f.inputs.nixpkgs.lib;
  c = f.nixosConfigurations.loongarch64;
  # 台式机配置现在已打开开关；关闭态必须显式压回，不能拿「原样」当关闭态。
  c_off = c.extendModules { modules = [ { desktop.chromiumLoong.enable = lib.mkForce false; } ]; };
  c2 = c.extendModules { modules = [ { desktop.chromiumLoong.enable = true; } ]; };
  names = cfg: map (p: p.name or "") cfg.config.environment.systemPackages;
  w = c2.config.security.wrappers."__chromium-suid-sandbox";
in {
  offW = c_off.config.security.wrappers ? "__chromium-suid-sandbox";
  offEntry = builtins.any (n: n == "chromium-loong-desktop-entry") (names c_off);
  onW = c2.config.security.wrappers ? "__chromium-suid-sandbox";
  onEntry = builtins.any (n: n == "chromium-loong-desktop-entry") (names c2);
  source = w.source;
  setuid = w.setuid;
  owner = w.owner;
  group = w.group;
}' > ${SCRATCH:-/root/dsh214-tmp}/dsh214-chrome.json
echo CHROMEEVALDONE
REMOTE
scp -q /tmp/dsh214-chrome-eval.sh "$DESKTOP:$SCRATCH/dsh214-chrome-eval.sh"
CHROME_OUT=$(ssh -o BatchMode=yes "$DESKTOP" "SCRATCH=$SCRATCH bash $SCRATCH/dsh214-chrome-eval.sh" 2>&1)
grep -q CHROMEEVALDONE <<< "$CHROME_OUT" || { echo "Chromium 开关求值失败"; printf '%s\n' "$(echo "$CHROME_OUT" | tail -8)"; exit 1; }
CHROME_JSON=$(ssh -o BatchMode=yes "$DESKTOP" "cat $SCRATCH/dsh214-chrome.json")
chrome_bool() { printf '%s' "$CHROME_JSON" | python3 -c "import json,sys; print(str(json.load(sys.stdin).get('$1')).lower())"; }
chrome_str() { printf '%s' "$CHROME_JSON" | python3 -c "import json,sys; print(json.load(sys.stdin).get('$1',''))"; }
[ "$(chrome_bool offW)" = false ] && ok "Chromium 关闭：无 __chromium-suid-sandbox 助手" || bad "Chromium 关闭：不应有助手"
[ "$(chrome_bool offEntry)" = false ] && ok "Chromium 关闭：无 chromium-loong-desktop-entry" || bad "Chromium 关闭：不应有入口"
[ "$(chrome_bool onW)" = true ] && ok "Chromium 打开：security.wrappers 有 __chromium-suid-sandbox" || bad "Chromium 打开：缺助手"
[ "$(chrome_bool onEntry)" = true ] && ok "Chromium 打开：系统包含 chromium-loong-desktop-entry" || bad "Chromium 打开：缺入口"
[ "$(chrome_bool setuid)" = true ] && ok "Chromium 打开：setuid=true" || bad "Chromium 打开：setuid 异常"
[ "$(chrome_str owner)" = root ] && ok "Chromium 打开：owner=root" || bad "Chromium 打开：owner 异常"
[ "$(chrome_str group)" = root ] && ok "Chromium 打开：group=root" || bad "Chromium 打开：group 异常"
SRC="$(chrome_str source)"
if [[ "$SRC" == *"/bin/__chromium-suid-sandbox" && "$SRC" == *"-sandbox/bin/__chromium-suid-sandbox" ]]; then
  ok "Chromium 打开：助手 source 指向 chromiumLoongWrapped.sandbox 的 __chromium-suid-sandbox"
else
  bad "Chromium 打开：助手 source 异常（$SRC）"
fi

echo "== c4b. Chromium 打开：desktop-entry 的 .desktop Exec 指向入口自己的脚本（2026-12-15 加）=="
# 用替身 wrapped 产物（含带旧 Exec 的 .desktop）在构建机构建模块真实产生的 desktop-entry；
# 只构建 fake-wrapped/fake-sandbox/entry（秒级，nice -n 19），不触发 Chromium 构建，不在台式机构建。
cat > /tmp/dsh214-chrome-build.sh <<'REMOTE'
#!/usr/bin/env bash
set -u
export NIX_CONFIG="experimental-features = nix-command flakes"
cd ${SCRATCH:-/root/dsh214-tmp}/workspace/nixos
cat > ${SCRATCH:-/root/dsh214-tmp}/dsh214-chrome-build.nix <<'NIX'
let
  f = builtins.getFlake (toString ./.);
  pkgs = f.inputs.nixpkgs.legacyPackages.loongarch64-linux;
  fakeBase = pkgs.runCommand "fake-wrapped" { } ''
    mkdir -p $out/bin $out/share/applications
    printf '#!/bin/sh\nexport CHROME_DEVEL_SANDBOX=/old/sandbox\nexit 0\n' > $out/bin/chromium
    chmod +x $out/bin/chromium
    cat > $out/share/applications/fake.desktop <<EOF
[Desktop Entry]
Type=Application
Name=Fake
Exec=$out/bin/chromium %U
Categories=Network;WebBrowser;
MimeType=x-scheme-handler/http;x-scheme-handler/https;
EOF
  '';
  fakeSandbox = pkgs.runCommand "fake-sandbox" { } ''
    mkdir -p $out/bin
    touch $out/bin/__chromium-suid-sandbox
  '';
  fake = fakeBase // { sandbox = fakeSandbox; };
  c = f.nixosConfigurations.loongarch64;
  c2 = c.extendModules { specialArgs = { chromiumLoongWrapped = fake; }; modules = [ { desktop.chromiumLoong.enable = true; } ]; };
  entry = builtins.head (builtins.filter (p: (p.name or "") == "chromium-loong-desktop-entry") c2.config.environment.systemPackages);
in entry
NIX
nice -n 19 nix build --impure --no-link --print-out-paths --expr "$(cat ${SCRATCH}/dsh214-chrome-build.nix)" > ${SCRATCH}/dsh214-entry-path.txt
echo CHROMEBUILDDONE
REMOTE
# 小派生只在构建机构建：先把当前工作区副本同步到构建机，再构建。
ssh -o BatchMode=yes "$BUILD_HOST" "rm -rf $BUILD_SCRATCH && mkdir -p $BUILD_SCRATCH/workspace" || { echo "构建机工作目录创建失败"; exit 1; }
tar -C . -cf - --exclude=.git nixos | ssh -o BatchMode=yes "$BUILD_HOST" "tar -xf - -C $BUILD_SCRATCH/workspace" || { echo "同步工作区副本到构建机失败"; exit 1; }
scp -q /tmp/dsh214-chrome-build.sh "$BUILD_HOST:$BUILD_SCRATCH/dsh214-chrome-build.sh"
BUILD_OUT=$(ssh -o BatchMode=yes "$BUILD_HOST" "SCRATCH=$BUILD_SCRATCH bash $BUILD_SCRATCH/dsh214-chrome-build.sh" 2>&1)
grep -q CHROMEBUILDDONE <<< "$BUILD_OUT" || { echo "Chromium desktop-entry 小派生构建失败"; printf '%s\n' "$(echo "$BUILD_OUT" | tail -8)"; exit 1; }
ENTRY_PATH=$(ssh -o BatchMode=yes "$BUILD_HOST" "cat $BUILD_SCRATCH/dsh214-entry-path.txt" 2>/dev/null | tail -1)
EXEC_LINES=$(ssh -o BatchMode=yes "$BUILD_HOST" "grep -rh '^Exec=' '$ENTRY_PATH/share' 2>/dev/null || true")
EXEC_BAD=$(ssh -o BatchMode=yes "$BUILD_HOST" "grep -rh '^Exec=' '$ENTRY_PATH/share' 2>/dev/null | grep -vF 'Exec=$ENTRY_PATH/bin/chromium' || true")
if [ -n "$ENTRY_PATH" ] && [ -n "$EXEC_LINES" ] && [ -z "$EXEC_BAD" ]; then
  ok "Chromium 打开：desktop-entry 的 .desktop 的 Exec 全部指向入口自己的 /bin/chromium"
else
  bad "Chromium 打开：desktop-entry 的 .desktop Exec 未指向入口自己的脚本（$EXEC_BAD）"
fi

echo "== d. 反例：故意改坏重包副本（恢复发布步骤），断言检查会失败 =="
ssh -o BatchMode=yes "$DESKTOP" "cp '$HF' $SCRATCH/broken-heavy && sed -i 's|STEP=retention|STEP=publish|' $SCRATCH/broken-heavy"
neg_found=0
ssh -o BatchMode=yes "$DESKTOP" "grep -qF -e 'STEP=publish' $SCRATCH/broken-heavy" && neg_found=1
if [ "$neg_found" = "1" ]; then
  ok "反例：改坏的副本（恢复发布步骤）被检查发现（断言如期失败）"
else
  bad "反例失败：改坏的副本未被检查发现"
fi

echo
echo "通过 $PASS 项，失败 $FAIL 项"
[ "$FAIL" -eq 0 ]
