# 上游 PR 素材：LoongArch64（loong64）运行时探测

目标仓库：https://github.com/deepseek-ai/dsh-node-addon-require-builtin（MIT；issues 关闭，PR 是唯一渠道）。
补丁：同目录 `0001-native-add-LoongArch64-loong64-runtime-probing.patch`（`git format-patch` 产物，基于 a58d359 "release: 0.1.9"，
13 文件 +233/−2）。`install.sh` 用 `git apply` 打的就是这一份——仓库里发的、龙芯上跑的、PR 里提的是同一个补丁。

## 上游要求核对（AGENTS.md / CONTRIBUTING.md，2026-12-01 实读）

| 要求 | 本 PR |
|---|---|
| 必须	fail closed，不猜偏移 | 解码器只识别帧记录、`ld.d`/`ldptr.d` 字段加载、零化 move、`ret`；其余指令、缺加载、双加载、不合理偏移一律拒绝（含自测用例） |
| 不含 Node 私有头文件 | 只用 `dlsym` + 机器码解码，与现有 x64/arm64 实现同一机制 |
| 公共 N-API 层保持小；兼容逻辑放在后端/共享探测层 | 新增两个 `runtime_*` 源文件与一个匹配函数，API 层无改动 |
| **运行时路径未经 CI 验证前不扩大可选平台包矩阵** | **没有**加 `packages/require-builtin/linux-loong64-gnu` 到发布矩阵；PR 正文说明待 loong64 CI 后再加 |
| pre-1.0：用正确的公共形状，不加兼容别名 | 命名跟随 Node 的 `process.arch`（`loong64`），与 `ReadLinuxArm64…` / `"linux-arm64"` 对齐 |
| PR 前：`pnpm typecheck` `pnpm test` `pnpm test:optional`；改了运行时探测还要 `pnpm test:backends` | 四项全部通过（linux-arm64 宿主，Node 24.18.0 头文件；见下） |

## 本地验证记录

- `pnpm typecheck` ✓；`pnpm test` ✓（libc.test.js passed）；`pnpm test:optional` ✓；解码器自测全过，新增
  fixture `loong64/nixpkgs-node-24.22.3 real binary (gcc-16 -O2)` 在宽窗口阶段（stage=2）解析出 offset 0x200，
  三条 fail-closed 用例按预期拒绝；`pnpm test:backends` ✓（官方 Node 24.18.0 运行时下；宿主自带的 Node 26 会因 nodeabi
  构建目标 24 而 ABI 不匹配，属环境限制）。
- 目标机（龙芯 3A6000，NixOS，nixpkgs nodejs 24.22.3 / GCC 16.2 / glibc）：`install.sh` 干净缓存一次跑通，require-builtin 与
  internal-loader 两变体 rc=0，`dsh web` 原生启动（docs/07 §14、docs/08 §14）。

## 提交步骤（待 #56 认领后执行）

```sh
# 1) fork（用 token 临时 URL，token 不落盘）
H=https://x-access-token:${GH_TOKEN}@github.com
curl -s -H "Authorization: token $GH_TOKEN" -X POST https://api.github.com/repos/deepseek-ai/dsh-node-addon-require-builtin/forks
# 2) 推分支（在 /tmp/pr56 的提交 2357e22 基础上）
git remote add fork $H/<fork-owner>/dsh-node-addon-require-builtin.git
git push -q fork loongarch64-runtime-probe
# 3) 开 PR（标题/正文见下），链接回填 docs/09 §10
```

## PR 标题

```
native: add LoongArch64 (loong64) runtime probing
```

## PR 正文（简短人话，不堆模板）

```
Node reports `process.arch === "loong64"` on LoongArch64. The native side already builds there
(binding.gyp / build.ts handle the target), but the runtime probe only knew x64, arm64 and x86,
so loading the addon failed closed with "unsupported linux architecture current-context reader".

This adds the two missing runtime pieces, mirroring the AArch64 design:

- `runtime_context/linux_loong64.cc`: LP64D returns a pointer-sized `v8::Local<Context>` in `$a0`,
  so it uses the same direct reader as x86-64 / AArch64.
- `runtime_probe/linux_loong64.cc` + `MatchLoong64FieldGetter`: LoongArch has fixed 4-byte
  instructions, so the getter is walked one instruction at a time like the AAPCS64 matcher. It
  recognizes frame-record setup/restore, the field load (`ld.d` / `ldptr.d` from `$a0` into `$a0`),
  register-zeroing moves and `ret`, and rejects everything else (no load before `ret`, a second
  load, an unrecognized instruction, an implausible offset). GCC builds the accessor with a frame
  record (32 bytes on nixpkgs nodejs 24.22.3 / GCC 16), so it resolves in the wide-window retry,
  exactly like hardened x86-64 bodies.

Tests: the real nixpkgs getter is added as a decoder fixture (resolved at stage 2, offset 512) along
with the fail-closed cases above; existing arm64/x64 fixtures are unchanged.

Validation (linux-arm64 host): `pnpm typecheck`, `pnpm test`, `pnpm test:optional`, `pnpm test:backends`
(node 24.18.0 headers) all pass. On loongarch64 (nixpkgs nodejs 24.22.3, GCC 16.2, glibc) both
products build and load, and DSH starts natively with them.

Per AGENTS.md I did not widen the optional package matrix in this PR — that can follow once a
loong64 CI path exists. Thanks!
```

## 沟通纪律

上游 tuigreet 的教训（docs/09 §9）：短话、人话、不堆模板化长段；维护者若有异议只回一次、不争辩。
