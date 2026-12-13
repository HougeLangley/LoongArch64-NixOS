#!/usr/bin/env bash
# weekly-update.sh 的部署形态测试：接线断言（模块/脚本源码与求值）+ 行为断言（替身注入，不连真实机器）。
# 用法：./test-weekly-update.sh   （全绿退出 0）
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
SCRIPT="$HERE/weekly-update.sh"
MODULE="$HERE/../modules/desktop-weekly-update.nix"
pass=0; fail=0
check() { local name="$1" want="$2" got="$3"
  if [ "$want" = "$got" ]; then pass=$((pass+1)); echo "  ✓ $name"; else fail=$((fail+1)); echo "  ✗ $name（期望 $want，实际 $got）"; fi
}
okk() { pass=$((pass+1)); echo "  ✓ $1"; }
badd() { fail=$((fail+1)); echo "  ✗ $1"; }
has() { local out="$1" pat="$2" name="$3"
  if printf '%s' "$out" | grep -qF "$pat"; then okk "$name"; else badd "$name（未找到：$pat）"; fi; }
lacks() { local out="$1" pat="$2" name="$3"
  if printf '%s' "$out" | grep -qF "$pat"; then badd "$name（不应出现：$pat）"; else okk "$name"; fi; }

T="$(mktemp -d)"; mkdir -p "$T/bin" "$T/deploy" "$T/repo/nixos"
SWITCH_ARGS="$T/switch-args"; SWITCH_CALLED="$T/switch-called"

echo "== E0 接线断言（模块与脚本源码）=="
grep -qF 'path = with pkgs; [' "$MODULE" && okk "单元显式提供 path（工具集）" || badd "单元未提供 path"
for tool in nixos-rebuild git curl coreutils util-linux; do
  grep -qF "$tool" "$MODULE" && okk "path 含 $tool" || badd "path 缺 $tool"
done
grep -qF 'ALIGN_LIB = "${alignLib}"' "$MODULE" && okk "对齐库随模块下发（商店路径）" || badd "对齐库未随模块下发"
grep -qF 'APPLY_IDENTITY = "${applyIdentity}"' "$MODULE" && okk "身份回填脚本随模块下发" || badd "身份回填脚本未下发"
grep -qF 'CHECK_IDENTITY = "${checkIdentity}"' "$MODULE" && okk "身份检查脚本随模块下发" || badd "身份检查脚本未下发"
grep -qF 'align_src' "$SCRIPT" && okk "对齐复用 align_src（不写第二份）" || badd "对齐未复用 align_src"
grep -qF -e '--max-jobs 0' "$SCRIPT" && okk "切换带 --max-jobs 0 硬闸" || badd "切换未带 --max-jobs 0"
grep -qE 'flock .*lock' "$SCRIPT" && badd "脚本仍用 flock 取运行器锁" || okk "脚本不取运行器锁（只读引用合法）"

# ===== 替身生成器 =====
set_session() {  # $1=id $2=Type $3=Active $4=Remote $5=IdleHint $6=已空闲秒数（真实量级；按真实 date +%s 换算微秒写入夹具）
  local ago="${6:-0}" now usecs
  now=$(date +%s); usecs=$(( (now - ago) * 1000000 ))
  printf '%s\n' "$1" > "$T/sessions.txt"
  printf '%s Type %s\n%s Active %s\n%s Remote %s\n%s IdleHint %s\n%s IdleSinceUSec %s\n' \
    "$1" "$2" "$1" "$3" "$1" "$4" "$1" "$5" "$1" "$usecs" > "$T/sessions-props.txt"
  cat > "$T/bin/loginctl" <<LCSH
#!/usr/bin/env bash
if echo "\$*" | grep -q list-sessions; then cat "$T/sessions.txt"; exit 0; fi
sid=\$(echo "\$*" | sed -nE 's/.*show-session ([^ ]+).*/\1/p')
key=\$(echo "\$*" | sed -nE 's/.*-p (Type|Active|Remote|IdleHint|IdleSinceUSec).*/\1/p')
case "\$key" in
  IdleSinceUSec) grep -E "^\$sid IdleSinceUSec " "$T/sessions-props.txt" 2>/dev/null | awk '{print \$3}';;
  *) grep -E "^\$sid \$key " "$T/sessions-props.txt" 2>/dev/null | awk '{print \$3}';;
esac
exit 0
LCSH
  chmod +x "$T/bin/loginctl"
}
# date 序列替身：$1=星期；其余参数 = 每次读取的值序列（+%H 依次取用，取完停在最后一个）
write_date_seq() {
  local dow="$1"; local unum="$2"; shift 2
  : > "$T/date-seq.txt"
  for v in "$@"; do printf '%s\n' "$v" >> "$T/date-seq.txt"; done
  cat > "$T/bin/date" <<DSH
#!/usr/bin/env bash
seqf="$T/date-seq.txt"
for a in "\$@"; do
  case "\$a" in
    +%a) echo "$dow"; exit 0;;
    +%u) echo "$unum"; exit 0;;   # %u：周日=7、周一=1（与语言环境无关）
    +%H)
      n=\$(head -1 "\$seqf" 2>/dev/null); [ -z "\$n" ] && n=0
      rest=\$(tail -n +2 "\$seqf" 2>/dev/null)
      printf '%s\\n' \$rest > "\$seqf" 2>/dev/null || true
      echo "\$n"; exit 0;;
  esac
done
exec /usr/bin/date "\$@"
DSH
  chmod +x "$T/bin/date"
}
write_align() {
  if [ "$1" = 0 ]; then printf 'align_src() { echo aligned; return 0; }\n' > "$T/align-lib"
  else printf 'align_src() { echo "fetch origin main 失败（网络或远端不可用），中止对齐"; return 1; }\n' > "$T/align-lib"; fi
  if [ "$1" = 0 ]; then
    cat >> "$T/align-lib" <<ALSRC
align_src() { printf '%s\n' "\$1" > "$T/align-arg.txt"; echo aligned; }
ALSRC
  fi
}
# nixos-rebuild 序列替身：$1=每次 dry-build 的缺失数序列（空格分隔）；$2=switch 时是否落标记
write_nixos_rebuild_seq() {
  printf '%s\n' $1 > "$T/nrb-seq.txt"
  cat > "$T/bin/nixos-rebuild" <<NRSH
#!/usr/bin/env bash
seqf="$T/nrb-seq.txt"
mode=""
for a in "\$@"; do case "\$a" in dry-build|dry-run|switch) mode="\$a";; esac; done
if [ "\$mode" = "dry-build" ] || [ "\$mode" = "dry-run" ]; then
  n=\$(head -1 "\$seqf" 2>/dev/null); [ -z "\$n" ] && n=\$(tail -1 "\$seqf")
  [ -z "\$n" ] && n=0
  rest=\$(tail -n +2 "\$seqf" 2>/dev/null)
  printf '%s\\n' \$rest > "\$seqf" 2>/dev/null || true
  echo "these \$n derivations will be built:"
  i=0
  while [ \$i -lt \$n ]; do echo "  /nix/store/missing-\$i.drv"; i=\$((i+1)); done
  echo "these 12 paths will be fetched (12.3 MiB download, 30.1 MiB unpacked):"
  i=0
  while [ \$i -lt 12 ]; do echo "  /nix/store/fetched-\$i"; i=\$((i+1)); done
  exit 0
fi
if [ "\$mode" = "switch" ]; then
  printf '%s\n' "\$@" >> "$SWITCH_ARGS"
  [ "${2:-0}" = 1 ] && touch "$SWITCH_CALLED"
  echo "switch ok"
  exit 0
fi
echo unknown-mode
exit 1
NRSH
  chmod +x "$T/bin/nixos-rebuild"
}
assert_state() {  # $1=期望 state $2=用例名；可带额外 grep 词 $3
  local want="$1" name="$2" extra="${3:-}"
  if [ ! -f "$T/status" ]; then badd "$name 状态记录缺失"; return; fi
  if grep -q "^state=$want$" "$T/status"; then okk "$name 状态=$want"; else badd "$name 状态应为 $want（实际：$(grep '^state=' "$T/status")）"; fi
  [ -n "$extra" ] && { grep -q "$extra" "$T/status" && okk "$name 含 $extra" || badd "$name 缺 $extra"; }
  return 0
}

write_systemctl() {  # $1=ok|fail：ok=系统 running+显示管理器在+无失败单元；fail=健康检查不过
  if [ "$1" = "fail" ]; then
    cat > "$T/bin/systemctl" <<SCSH
#!/usr/bin/env bash
case "\$1" in
  is-system-running) echo starting; exit 1;;
  is-active) exit 1;;
  list-units) echo "failed-unit-a.service loaded failed"; exit 0;;
esac
exit 0
SCSH
  else
    cat > "$T/bin/systemctl" <<SCSH
#!/usr/bin/env bash
case "\$1" in
  is-system-running) echo running; exit 0;;
  is-active) exit 0;;
  list-units) exit 0;;
esac
exit 0
SCSH
  fi
  chmod +x "$T/bin/systemctl"
}
write_nix_stub() {  # 路径级判据的 nix 替身：eval 给闭包路径；build --dry-run 按 NIXBUILD_MODE 输出
  # complete=只有待取（判齐全）；missing=含 don't know how to build these paths + MISSING_N 条路径；queryfail=查询失败（rc1 无该句）
  cat > "$T/bin/nix" <<NXSH
#!/usr/bin/env bash
if [ "\$1" = "eval" ]; then
  [ "\${NIX_EVAL_FAIL:-0}" = "1" ] && { echo "nix eval failed" >&2; exit 1; }
  echo "/nix/store/rehearse-closure-nixos-system-test"
  exit 0
fi
if [ "\$1" = "build" ]; then
  case "\${NIXBUILD_MODE:-complete}" in
    missing)
      echo "warning: …"
      echo "error: some paths would require local builds; these paths don't know how to build these paths:"
      i=0
      while [ "\$i" -lt "\${MISSING_N:-1}" ]; do echo "  /nix/store/missing-\$i"; i=\$((i+1)); done
      exit 0;;
    queryfail)
      echo "error: unable to download 'https://…': HTTP error 503" >&2
      exit 1;;
    *)
      echo "these 12 paths will be fetched (12.3 MiB download, 30.1 MiB unpacked):"
      i=0
      while [ "\$i" -lt 12 ]; do echo "  /nix/store/fetched-\$i"; i=\$((i+1)); done
      exit 0;;
  esac
fi
echo "fake nix: 未知调用 \$*"; exit 2
NXSH
  chmod +x "$T/bin/nix"
}
write_nixos_rebuild_evalfail() {  # dry-build 求值失败替身（分发服务器不可达等）
  cat > "$T/bin/nixos-rebuild" <<NRSH
#!/usr/bin/env bash
echo "error: cannot evaluate flake" >&2
exit 1
NRSH
  chmod +x "$T/bin/nixos-rebuild"
}
run_weekly() {
  rm -f "$SWITCH_CALLED" "$SWITCH_ARGS"
  printf '0\n' > "$T/probe-count"
  ( cd "$T" && PATH="$T/bin:$PATH" LOG_FILE="$T/weekly.log" \
      ALIGN_LIB="$T/align-lib" APPLY_IDENTITY="$HERE/../scripts/apply-local-identity.sh" \
      CHECK_IDENTITY="$HERE/../scripts/check-identity-before-switch.sh" \
      IDENTITY_JSON="$T/identity.json" DEPLOY_TREE="$T/repo/nixos" FLAKE_ATTR="loongarch64" DRY_LIST="" \
      PROBE_RETRY_SEC=1 STATUS_FILE="$T/status" WEEKLY_AUDIT_LOG="$T/audit.log" \
      NIXBUILD_MODE="${NIXBUILD_MODE:-complete}" MISSING_N="${MISSING_N:-1}" NIX_EVAL_FAIL="${NIX_EVAL_FAIL:-0}" \
      bash "$SCRIPT" 2>&1 )
}

printf '{ "userName": "human", "authorizedKeys": ["ssh-ed25519 AAAA test@x"], "passwordHash": "" }\n' > "$T/identity.json"
mkdir -p "$T/repo/nixos/modules"
cat > "$T/repo/nixos/modules/users.nix" <<'UN'
userName = "human";
adminKeys = [
  "ssh-ed25519 AAAA test@x"
];
users.users.human = {
  isNormalUser = true;
  extraGroups = [ "wheel" ];
  openssh.authorizedKeys.keys = [ "ssh-ed25519 AAAA test@x" ];
};
UN
cat > "$T/repo/nixos/configuration.nix" <<'CN'
{ config, pkgs, ... }: {
  home-manager.users.human = {
    home.stateVersion = "24.05";
  };
}
CN
cat > "$T/repo/nixos/modules/home.nix" <<'HN'
{ config, pkgs, ... }: {
  home-manager.users.human = {
    home.username = "human";
    home.homeDirectory = "/home/human";
    home.stateVersion = "24.05";
  };
}
HN

echo "== W1 窗口外（周一）：不触发 =="
write_date_seq Mon 6 1; set_session c1 wayland no no no 0; write_align 0
out="$(run_weekly)"; rc=$?
check "W1 窗口外退出 0" 0 "$rc"
[ -f "$SWITCH_CALLED" ] && badd "W1 窗口外却切换了" || okk "W1 窗口外未切换"
has "$out" "窗口外" "W1 说明窗口外"
assert_state skipped_window "W1"

echo "== W2 有人在用（活跃非空闲图形会话）：跳过 =="
write_date_seq Sun 7 1; set_session c1 wayland yes no no 0
out="$(run_weekly)"; rc=$?
check "W2 会话活跃退出 0" 0 "$rc"
printf '%s\n' "$out" > /tmp/nx247-w2.txt
has "$out" "本周因 Human 在用" "W2 说明因人在用跳过"
assert_state skipped_in_use "W2"
[ -f "$SWITCH_CALLED" ] && badd "W2 却切换了" || okk "W2 未切换"

echo "== W3 空闲超宽限（IdleSince 很久以前）：不算在用 =="
set_session c1 wayland yes no yes 1200
out="$(run_weekly)"; rc=$?
lacks "$out" "本周因 Human 在用" "W3 空闲超宽限不算在用"

echo "== W4 缺产物持续到窗口截止：跳过并报告（定案 2 反例） =="
write_date_seq Sun 7 0 7 8 8 8 8
set_session c1 wayland yes no yes 3600
write_nix_stub; NIXBUILD_MODE=missing MISSING_N=3
out="$(run_weekly)"; rc=$?
check "W4 缺产物且截止退出 0" 0 "$rc"
has "$out" "本周因缺产物未更新" "W4 报告缺产物未更新"
assert_state skipped_missing "W4" "missing_count=3"
[ -f "$SWITCH_CALLED" ] && badd "W4 却切换了" || okk "W4 未切换"

echo "== W5 对齐失败：跳过 =="
write_date_seq Sun 7 0 7; set_session c1 wayland yes no yes 3600; write_align 1
out="$(run_weekly)"; rc=$?
has "$out" "对齐主线失败" "W5 对齐失败如实说明"
assert_state failed "W5"

echo "== W6 身份检查未通过：中止不切换（反例） =="
write_date_seq Sun 7 0 7; set_session c1 wayland yes no yes 3600; write_align 0
# 树换成「公开默认身份」（user/空键）——检查应拒绝
cat > "$T/repo/nixos/modules/users.nix" <<'UND'
userName = "user";
adminKeys = [
];
UND
rm -f "$T/identity.json"
out="$(run_weekly)"; rc=$?
check "W6 身份检查未通过退出 0" 0 "$rc"
has "$out" "身份检查未通过" "W6 身份检查拒绝说明"
assert_state failed "W6"
[ -f "$SWITCH_CALLED" ] && badd "W6 身份未过却切换了" || okk "W6 身份未过未切换"

set_identified_tree() {  # 恢复已回填身份的树与身份文件（W6 反例会改掉它们）
  cat > "$T/repo/nixos/modules/users.nix" <<'UN'
userName = "human";
adminKeys = [
  "ssh-ed25519 AAAA test@x"
];
UN
  printf '{ "userName": "human", "authorizedKeys": ["ssh-ed25519 AAAA test@x"], "passwordHash": "" }\n' > "$T/identity.json"
}
set_identified_tree
echo "== W7 发布作业未成功（持续缺产物）→ 不更新并报告（定案 2 反例） =="
write_date_seq Sun 7 0 7 8 8
set_session c1 wayland yes no yes 3600
write_nix_stub; NIXBUILD_MODE=missing MISSING_N=2
out="$(run_weekly)"; rc=$?
has "$out" "本周因缺产物未更新" "W7 按定案不更新并报告"
assert_state skipped_missing "W7" "missing_count=2"

set_identified_tree() {  # 恢复已回填身份的树与身份文件（W6 反例会改掉它们）
  cat > "$T/repo/nixos/modules/users.nix" <<'UN'
userName = "human";
adminKeys = [
  "ssh-ed25519 AAAA test@x"
];
UN
  printf '{ "userName": "human", "authorizedKeys": ["ssh-ed25519 AAAA test@x"], "passwordHash": "" }\n' > "$T/identity.json"
}
set_identified_tree
echo "== W8 全部就绪：走到切换且命令带 --max-jobs 0 =="
write_date_seq Sun 7 0 7
set_session c1 wayland yes no yes 3600; write_align 0
write_nixos_rebuild_seq "0" 1
write_nix_stub; NIXBUILD_MODE=complete
write_systemctl ok
out="$(run_weekly)"; rc=$?
check "W8 全部就绪退出 0" 0 "$rc"
[ -f "$SWITCH_CALLED" ] && okk "W8 走到切换" || badd "W8 未走到切换"
if [ -f "$SWITCH_ARGS" ] && tr '\n' ' ' < "$SWITCH_ARGS" | grep -qF -e '--max-jobs 0'; then okk "切换命令带 --max-jobs 0 硬闸"
else badd "切换命令未带 --max-jobs 0（会本地编译，违反规定）"; fi
has "$out" "周更完成" "W8 发完成通知"
assert_state updated "W8" "generation="

# W8 审计留痕：自动切换也要在放行审计里有一行（谁/何时/闭包/结果）
if [ -f "$T/audit.log" ] && grep -q 'action=weekly-switch' "$T/audit.log" && grep -q 'result=OK' "$T/audit.log"; then okk "W8 放行审计留痕（weekly-switch OK）"
else badd "W8 缺放行审计留痕"; fi
# 对齐对象必须是仓库根（.git 所在层），不是 flake 子目录——传错会让 align_src 判「不是仓库」每周失败
[ "$(cat "$T/align-arg.txt" 2>/dev/null)" = "$T/repo" ] && okk "W8 对齐传的是仓库根" || badd "W8 对齐传参非仓库根：$(cat "$T/align-arg.txt" 2>/dev/null)"

echo "== W3b 空闲不足 15 分钟（真实微秒量级）：算有人在用（反例） =="
write_date_seq Sun 7 0
set_session c1 wayland yes no yes 300; write_align 0
out="$(run_weekly)"; rc=$?
check "W3b 空闲 5 分钟退出 0" 0 "$rc"
has "$out" "Human 在用" "W3b 空闲 5 分钟判为在用"
[ -f "$SWITCH_CALLED" ] && badd "W3b 在用却切换了" || okk "W3b 在用未切换"
assert_state skipped_in_use "W3b"

echo "== W9 发布齐全常态（0 待建 + 12 待取）：必须判齐全并切换（反例：待取不算缺失） =="
write_date_seq Sun 7 0 7
set_session c1 wayland yes no yes 3600; write_align 0
write_nixos_rebuild_seq "0" 1
write_nix_stub; NIXBUILD_MODE=complete   # 路径级：只有待取 = 齐全
write_systemctl ok
out="$(run_weekly)"; rc=$?
check "W9 仅待取退出 0" 0 "$rc"
has "$out" "目标闭包完整" "W9 待取不算缺失判齐全"
[ -f "$SWITCH_CALLED" ] && okk "W9 走到切换" || badd "W9 未走到切换"
has "$out" "周更完成" "W9 完成通知"
assert_state updated "W9" "generation="

echo "== W10 dry-build 求值失败：无法判断 → 跳过不切（反例） =="
write_date_seq Sun 7 0 7
set_session c1 wayland yes no yes 3600; write_align 0
write_nix_stub; NIX_EVAL_FAIL=1
out="$(run_weekly)"; rc=$?
check "W10 求值失败退出 0" 0 "$rc"
has "$out" "无法判断" "W10 求值失败如实说明"
[ -f "$SWITCH_CALLED" ] && badd "W10 求值失败却切换了" || okk "W10 求值失败未切换"
assert_state skipped_missing "W10" "missing_count=0"
grep -q 'detail=dry-build 求值失败' "$T/status" && okk "W10 状态含无法判断 detail" || badd "W10 状态缺无法判断 detail"

echo "== W11 切换后健康检查失败：自动回滚（反例） =="
write_date_seq Sun 7 0 7
set_session c1 wayland yes no yes 3600; write_align 0
write_nixos_rebuild_seq "0" 1
write_nix_stub; NIXBUILD_MODE=complete NIX_EVAL_FAIL=0
write_systemctl fail
out="$(run_weekly)"; rc=$?
check "W11 健康失败退出 0" 0 "$rc"
has "$out" "已自动回滚" "W11 健康检查失败说明"
if [ -f "$SWITCH_ARGS" ] && grep -q -- '--rollback' "$SWITCH_ARGS"; then okk "W11 执行了回滚切换"
else badd "W11 未执行回滚切换"; fi
assert_state failed "W11"
grep -q '已回滚' "$T/status" && okk "W11 状态含已回滚 detail" || badd "W11 状态缺已回滚 detail"
grep -q 'result=ROLLBACK' "$T/audit.log" && okk "W11 审计含 ROLLBACK" || badd "W11 审计缺 ROLLBACK"

mv "$T" /tmp/nx286-keep-$$ 2>/dev/null
echo
echo "通过 $pass 项，失败 $fail 项"
[ "$fail" -eq 0 ]
