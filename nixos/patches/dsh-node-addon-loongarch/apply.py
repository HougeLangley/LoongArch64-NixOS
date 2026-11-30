#!/usr/bin/env python3
"""把 LoongArch64 移植补丁应用到 dsh-node-addon-require-builtin 的源码树（#43 / #44 PR 素材）。"""
import pathlib, sys, re
root = pathlib.Path(sys.argv[1]); here = pathlib.Path(__file__).parent
def edit(rel, old, new, count=1):
    p = root / rel; s = p.read_text(encoding="utf-8")
    assert old in s, f"anchor missing in {rel}: {old[:60]}"
    p.write_text(s.replace(old, new, count), encoding="utf-8"); print("edited", rel)
# 1) runtime_context
(root/"packages/native/src/runtime_context/linux_loong64.cc").write_text((here/"src/runtime_context/linux_loong64.cc").read_text(), encoding="utf-8")
edit("packages/native/src/runtime_context/helper.h",
     "Result<CurrentContextRead> ReadLinuxX64CurrentV8Context(\n    void* isolate,\n    const CurrentContextSymbols& symbols);\n",
     "Result<CurrentContextRead> ReadLinuxX64CurrentV8Context(\n    void* isolate,\n    const CurrentContextSymbols& symbols);\nResult<CurrentContextRead> ReadLinuxLoong64CurrentV8Context(\n    void* isolate,\n    const CurrentContextSymbols& symbols);\n")
edit("packages/native/src/runtime_context/platform.cc",
     "#elif defined(__linux__) && defined(__x86_64__)\n  return ReadLinuxX64CurrentV8Context(isolate, symbols);\n",
     "#elif defined(__linux__) && defined(__x86_64__)\n  return ReadLinuxX64CurrentV8Context(isolate, symbols);\n#elif defined(__linux__) && defined(__loongarch__)\n  return ReadLinuxLoong64CurrentV8Context(isolate, symbols);\n")
# 2) runtime_probe
(root/"packages/native/src/runtime_probe/linux_loong64.cc").write_text((here/"src/runtime_probe/linux_loong64.cc").read_text(), encoding="utf-8")
edit("packages/native/src/runtime_probe/parser.h",
     "Result<GetterPattern> ParseLinuxX64BuiltinModuleRequireGetterOffset(void* getter);\n",
     "Result<GetterPattern> ParseLinuxX64BuiltinModuleRequireGetterOffset(void* getter);\nResult<GetterPattern> ParseLinuxLoongArchBuiltinModuleRequireGetterOffset(void* getter);\n")
edit("packages/native/src/runtime_probe/platform.cc",
     "#elif defined(__linux__) && defined(__x86_64__)\n  return ParseLinuxX64BuiltinModuleRequireGetterOffset(getter);\n",
     "#elif defined(__linux__) && defined(__x86_64__)\n  return ParseLinuxX64BuiltinModuleRequireGetterOffset(getter);\n#elif defined(__linux__) && defined(__loongarch__)\n  return ParseLinuxLoongArchBuiltinModuleRequireGetterOffset(getter);\n")
edit("packages/native/src/runtime_probe/getter_decoder.h",
     "Result<GetterPattern> MatchArm64AapcsFieldGetter(void* getter,\n",
     "// LoongArch64 LP64D (Linux): `this` in $a0, result in $a0, fixed 4-byte\n// instructions walked one at a time like the AArch64 matcher. Recognizes the\n// frame-recorded `ld.d $a0, $a0, <off>` accessor GCC emits for the getter.\nResult<GetterPattern> MatchLoongArchFieldGetter(void* getter,\n                                                 std::string_view platform_tag,\n                                                 size_t window_bytes);\n// AArch64 AAPCS: `this` in X0, result in X0 — the same getter and ABI as\n// MatchArm64FieldGetter, but walked one instruction at a time in the style of\nResult<GetterPattern> MatchArm64AapcsFieldGetter(void* getter,\n")
# getter_decoder.cc: helpers before MatchArm64AapcsFieldGetter definition, matcher after it
p = root/"packages/native/src/runtime_probe/getter_decoder.cc"; s = p.read_text(encoding="utf-8")
m = re.search(r"^Result<GetterPattern> MatchArm64AapcsFieldGetter\(", s, re.M); assert m
helpers = (here/"getter_decoder_loongarch.inc").read_text(encoding="utf-8")
entry = (here/"getter_decoder_loongarch_entry.inc").read_text(encoding="utf-8")
# helpers must be inside the anonymous namespace: insert right before the closing "}  // namespace" that precedes MatchArm64AapcsFieldGetter
pre = s[:m.start()]
close_idx = pre.rfind("}  // namespace")
assert close_idx != -1, "closing anonymous namespace before arm64 matcher not found"
s = pre[:close_idx] + helpers + "\n" + pre[close_idx:] + s[m.start():]
# entry: insert before the function that follows MatchArm64AapcsFieldGetter — append after its closing brace
m2 = re.search(r"^Result<GetterPattern> MatchArm64AapcsFieldGetter\(", s, re.M)
end = s.find("\n}\n", m2.start()) + 3
s = s[:end] + "\n" + entry + s[end:]
p.write_text(s, encoding="utf-8"); print("edited packages/native/src/runtime_probe/getter_decoder.cc")
# 3) arch name
edit("packages/native/src/native_types.cc",
     "#elif defined(__x86_64__) || defined(_M_X64)\n  return \"x64\";\n",
     "#elif defined(__x86_64__) || defined(_M_X64)\n  return \"x64\";\n#elif defined(__loongarch__)\n  return \"loong64\";\n")
# 4) binding.gyp
edit("packages/native/binding.gyp", '        "src/runtime_context/linux_x64.cc",\n', '        "src/runtime_context/linux_x64.cc",\n        "src/runtime_context/linux_loong64.cc",\n')
edit("packages/native/binding.gyp", '        "src/runtime_probe/linux_x64.cc",\n', '        "src/runtime_probe/linux_x64.cc",\n        "src/runtime_probe/linux_loong64.cc",\n')
# 5) scripts/build.ts: the build stages sources from its own explicit list
edit("scripts/build.ts",
     "  path.join(packageRoot, 'src', 'runtime_context', 'linux_x64.cc'),\n",
     "  path.join(packageRoot, 'src', 'runtime_context', 'linux_x64.cc'),\n  path.join(packageRoot, 'src', 'runtime_context', 'linux_loong64.cc'),\n")
edit("scripts/build.ts",
     "  path.join(packageRoot, 'src', 'runtime_probe', 'linux_x64.cc'),\n",
     "  path.join(packageRoot, 'src', 'runtime_probe', 'linux_x64.cc'),\n  path.join(packageRoot, 'src', 'runtime_probe', 'linux_loong64.cc'),\n")
print("patch applied")
