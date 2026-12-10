#!/usr/bin/env bash
# #83：内核构建一结束就核验产物配置、体积与耗时，写 /root/k83-verify.log（青岚 agent-17，2026-12-10）
set -u
L=/root/k83-kernel.log
while ! grep -q "^K83K_EXIT=" "$L" 2>/dev/null; do sleep 30; done
{
  echo "=== $(date '+%F %T') 内核构建结束标记"
  grep "^K83K_EXIT=" "$L"
  RC=$(grep -oE "^K83K_EXIT=[0-9]+" "$L" | cut -d= -f2)
  if [ "$RC" != "0" ]; then
    echo "构建失败，错误摘要："
    grep -nE "error:|Error [0-9]|undefined|changed binding|FAILED|fatal" "$L" | grep -vE "curl error|-Werror|error\.c|err\.h|_err|error\.o|errno|__error|_error" | tail -20
    exit 0
  fi
  mapfile -t O < <(grep -E '^/nix/store/.*-linux-7\.3\.8(-dev|-modules)?$' "$L" | tail -3)
  echo "=== 输出路径"; printf '%s\n' "${O[@]}"
  DEV=$(printf '%s\n' "${O[@]}" | grep -- "-linux-7.3.8-dev$")
  OUT=$(printf '%s\n' "${O[@]}" | grep -E -- "-linux-7.3.8$")
  MOD=$(printf '%s\n' "${O[@]}" | grep -- "-linux-7.3.8-modules$")
  CFG="$DEV/lib/modules/7.3.8/build/.config"
  echo "=== 产物 .config（$CFG）"
  for opt in CC_IS_CLANG LD_IS_LLD AS_IS_LLVM LTO LTO_CLANG LTO_CLANG_FULL LTO_NONE PREEMPT_RT PREEMPTION PREEMPT_DYNAMIC FUNCTION_TRACER DYNAMIC_FTRACE FTRACE_MCOUNT_USE_RECORDMCOUNT KPROBES KALLSYMS MODULE_COMPRESS MODULE_COMPRESS_XZ MODVERSIONS CC_VERSION_TEXT LOCALVERSION; do
    printf '%-34s %s\n' "CONFIG_$opt" "$(grep -E "^(# )?CONFIG_$opt(=| is)" "$CFG" | head -1 || echo '（没有这一项）')"
  done
  echo "=== 体积"
  du -sh "$OUT" "$DEV" "$MOD" 2>/dev/null
  ls -la "$OUT"/* "$DEV"/* 2>/dev/null | awk '{print $5, $9}' | grep -E "bzImage|vmlinuz|vmlinux|config" | head -8
  echo "=== 模块数"
  find "$MOD/lib/modules/7.3.8" -name "*.ko.xz" | wc -l
  echo "=== 编译器（抽一个内置 ELF 符号表注释段）"
  strings "$DEV/vmlinux" 2>/dev/null | grep -m2 -E "clang version|Linker: LLD"
  echo "=== 日志统计"
  echo "CC 单元: $(grep -c '^linux>   CC ' "$L")  LD[M]: $(grep -c 'LD \[M\]' "$L")  LTO: $(grep -cE '^linux>   LTO ' "$L")"
  grep -nE "^linux>   (LD|LTO|OBJCOPY|MODPOST|BTF|SORTP|SYSMAP|UPD) " "$L" | tail -14
  echo "DONE $(date '+%F %T')"
} > /root/k83-verify.log 2>&1
