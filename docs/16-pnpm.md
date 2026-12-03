# 16. pnpm 的 LoongArch64 支持：调研、构建、上游与维护（#69，2026-12-02）

> 读者：第一次接触 pnpm 与 NixOS 打包的人。本文所有结论都有命令输出作证，输出摘录在 #69 Thread。
> 配方与脚本：`nixos/patches/pnpm/`（`package.nix`、`flake.nix`、`update.sh`、`README.md`）。

## 16.1 问题是什么

Human 的原话：「我们的 dsh 在台式机上是没有 pnpm 的，这个应用程序在 dsh 安装插件方面有重要作用，我推测 pnpm 并没有龙架构版本……」。

先把"DSH 到底怎么用 pnpm"查清楚，再谈 pnpm 本身：

- `dsh plugin --profile <name> add <pkg>` 的实现（`@deepseek-ai/dsh-plugin-manager/lib/index.js`）是用 `execa(options.command ?? "pnpm", …)`
  **直接跑 PATH 上的 `pnpm`**，`cwd` 是 profile 目录；不走 corepack，也不检查 pnpm 版本（Human 的 web profile
  `package.json` 里没有 `packageManager` 字段）。找不到时打印 `dsh: pnpm was not found; install pnpm and make it available on PATH.`。
- 台式机现状：系统闭包里没有 `pnpm`（`which pnpm` 空），只有 node 24.22.3 自带的 `corepack`。

所以要解决的就是一件事：**让 PATH 上有一个能在龙芯 NixOS 上跑的 `pnpm`**。

## 16.2 调研：pnpm 是什么形态、龙芯支持到哪一步（实证）

### 16.2.1 pnpm 的发布形态按大版本分三段

| 大版本 | 形态 | 龙芯能否直接用 | 证据 |
|---|---|---|---|
| ≤ 10 | 纯 JS（CJS），用系统 Node 跑 | 能 | #43 在台式机 `npx -y pnpm@9.15.9` 构建过 require-builtin；nixpkgs `pnpm_10`（10.34.7）龙芯 9 秒建成 |
| 11 | 纯 JS（ESM，`dist/pnpm.mjs`），用系统 Node 跑 | 能 | nixpkgs `pnpm_11`（11.27.0）在台式机 store 里现成，`pnpm --version` = 11.27.0；registry 上 `pnpm@11.28.5` 的 optionalDependencies 为空（n=0） |
| ≥ 12 | **只有原生单文件可执行**：npm 包 `pnpm` 只是壳，`package.json#bin` 指向 `@pnpm/exe.<os>-<arch>[-musl]`（Node SEA：Node 运行时 + pnpm JS 打成一个二进制，由 pnpm 的 Rust 启动器承载）；`dist/` 里没有 JS 入口 | **12.23.0 起能**（见下） | 解包 `pnpm-12.25.1.tgz`：`dist/` 只有 `node-gyp-bin/` 与 `node_modules/`（get-pnpm、node-gyp），`native-binary.mjs` 的 `PLATFORMS` 表决定用哪个 exe |

也就是说，"pnpm 本体是 JS 还是含原生二进制依赖"的答案是：**12 起是原生二进制，没有"用系统 Node 跑 JS"的回退**；
`bin/pnpm.mjs` 的注释原话："The `pnpm` package runs a native binary … An ordinary `npm install -g pnpm` never pays for a Node.js startup: `package.json#bin` points at the native binary."

### 16.2.2 上游已经官方支持龙芯（推翻"没有龙架构版本"的推测）

- `@pnpm/exe.linux-loong64` 在 npm 上**每个 12.x 版本都有真二进制**（`cpu: ["loong64"]`，`os: ["linux"]`，`libc: ["glibc"]`）：
  12.23.0（2026-11-22，64.8 MB）、12.24.0（11-26）、12.25.0 / 12.25.1（11-29，54.97 MB）、12.26.0（12-02，next-12 预发布道）。
  包名 2026-11-22 先用 `0.0.0` 占位（386 B），`latest` 标签至今指在占位版上——不影响安装，因为 pnpm 按精确版本号引用它。
- `pnpm@12.24.0+` 的 optionalDependencies 列出 `@pnpm/exe.linux-loong64`（12.0.0 时只有 8 个平台，12.24.0 起 16 个，同期还加了 riscv64）；
  `pnpm-12.25.1.tgz` 里 `native-binary.mjs` 的 `PLATFORMS.linux.loong64 = { glibc: '@pnpm/exe.linux-loong64/pnpm' }`。
- 来源：**pnpm/pnpm PR #14683 "feat: add linux-loong64 build"**（作者 SkyBird233，2026-11-19 合并，merge commit `f9194200c2…`），
  用 cross 镜像交叉编译 `loongarch64-unknown-linux-gnu` 的 Rust CLI；12.23.0 发布说明原话：
  "pnpm now provides a prebuilt binary for Linux on LoongArch (loong64) with glibc."
- 仍缺的：PR 说明里写明 "The `@pnpm/napi` addon is not built or published for this target"（可选的原生加速件，没有它 pnpm 回退 JS——本文实测全部通过）。
- 社区尝试：registry 上 riscv64 自 12.4.0（2026-09-08）起就有，说明上游在做"更多平台"的持续工作；GitHub 搜索 `repo:pnpm/pnpm loong64` 共 12 条，核心就是 #14683。

### 16.2.3 真正的阻断点在 NixOS 这一侧

`npm install -g --prefix /tmp/pnpm69/prefix pnpm@12.25.1` 在台式机 5.3 秒装完，npm 正确选到了 `@pnpm/exe.linux-loong64@12.25.1`
（嵌套在 `pnpm/node_modules/@pnpm/` 下，`install.js` 把占位 bin 换成了 54967712 B 的 ELF），但一跑就：

```
env: "/tmp/pnpm69/prefix/bin/pnpm": 没有那个文件或目录   (exit 127)
```

`readelf -l` 看 PT_INTERP 是 `/lib64/ld-linux-loongarch-lp64d.so.1`，NEEDED 只有 `libgcc_s.so.1`、`libm.so.6`、`libc.so.6`，符号要求 GLIBC_2.36。
NixOS 没有 `/lib64`、没有全局 lib 目录，所以 exec 不到。NixOS 跑外来二进制的标准解 `programs.nix-ld` 在龙芯**编不过**：
`nix build nixpkgs#nix-ld` 在 cc-rs 编 nolibc 时报错（nix-ld 2.0.7，无二进制缓存）。

## 16.3 可行路径实测矩阵

| 路径 | 结果 | 耗时 | 证据 |
|---|---|---|---|
| `npx -y pnpm@9.15.9`（纯 JS） | ✅ | 秒级 | #43 |
| nixpkgs `pnpm_10`（10.34.7） | ✅ 建成 | 9.1 s | store `m7lhq4q6…-pnpm-10.34.7` |
| nixpkgs `pnpm_11`（11.27.0） | ✅（store 已有） | 1.9 s | `qf9bxhjif…-pnpm-11.27.0`，`--version` = 11.27.0 |
| `npm i -g pnpm@12.25.1`（官方 loong64 exe） | ❌ exec 127（无 /lib64） | 5.3 s 装完 | 16.2.3 |
| nix-ld（NixOS 外来二进制方案） | ❌ 龙芯编不过 | — | cc-rs/nolibc 报错 |
| nixpkgs `pnpm`（12.9.0，Rust 源码构建） | ⚠️ 放弃 | 4 分钟仍在编早期 crate（`tower-http`、`block-buffer`…），`--cores 4` 超时 124 | 无缓存、aws-lc 风险 |
| **本卡：`nixos/patches/pnpm`（官方 12.25.1 loong64 exe 重打包 + patchelf）** | ✅ | 18.6 s | store `4cyg53bkagmbidk2hnzj9ddlkh3s4f3l-pnpm-12.25.1` |

## 16.4 修复：`nixos/patches/pnpm/package.nix`

- 输入只有两个 npm tarball（`fetchurl`，SRI 哈希固定）：
  `pnpm-12.25.1.tgz`（`sha256-r74cj8OcgN9m1q6S+3RU70hJtROW29wNIf2cCWgNY2k=`，解包 4917573 B）与
  `exe.linux-loong64-12.25.1.tgz`（`sha256-Y3tFMYGlrqKKk3GFxtUz0NrDGyRtKa8b7HR9a8fslPo=`，解包 54971057 B）。
- `installPhase` 按 `npm install -g` 的布局组装：`$out/lib/node_modules/pnpm/`（壳包原样，含 `dist/` 负载）、
  `$out/lib/node_modules/pnpm/node_modules/@pnpm/exe.linux-loong64/pnpm`，然后 `patchelf --set-interpreter $(cat $NIX_CC/nix-support/dynamic-linker) --set-rpath <glibc>/lib:<libgcc>/lib`
  （nixpkgs glibc 的 loader 恰好也叫 `ld-linux-loongarch-lp64d.so.1`，与上游二进制期望的名字一致），再把二进制硬链到
  `pnpm`/`pn`/`pnpx`/`pnx`（和 pnpm 自己的 `install.js` 做的事一样），`$out/bin/` 四个符号链接。
- `dontStrip = true`：除了 ELF 头的 interpreter/RUNPATH，二进制与上游逐字节一致。
- `doInstallCheck`：在构建沙箱里跑 `pnpm --version` 必须等于配方版本（证明 interpreter/RUNPATH 完整）。
- `meta`：`platforms = [ "loongarch64-linux" ]`，`sourceProvenance = [ lib.sourceTypes.binaryNativeCode ]`（如实声明是二进制件）。
- `nix flake check` → all checks passed；`nix eval .#pnpm.meta` 正常；两次独立构建得到同一 store path（可复现）。
- 踩坑记录：① 第一次 `ln` 失败 "File exists"——壳包自带同名的无 shebang 占位脚本，要 `ln -f`；② 我先写成 `lib.sourceProvenance`，
  构建不报错（meta 是惰性的）但 `nix eval .#pnpm.meta` 才炸——这个 nixpkgs 里叫 `lib.sourceTypes.binaryNativeCode`（全仓 158 处用法）。
  教训：meta 必须单独 eval 一次。

## 16.5 验证

- 构建产物：`readelf -d` → RUNPATH `…-glibc-2.44-57/lib:…-gcc-16.2.0-libgcc/lib`，NEEDED `libgcc_s.so.1`/`libm.so.6`/`libc.so.6`；`pnpm --version` = 12.25.1。
- 真实安装：隔离 store（`XDG_DATA_HOME`/`HOME` 指到 /tmp）下 `pnpm add is-odd@3.0.1` → "Done in 2.9s using pnpm v12.25.1"，`pnpm-lock.yaml`（lockfileVersion 9.0）落盘，`require("is-odd")(3)` = true。
- **DSH 端到端（Human 场景等效）**：隔离 `DSH_HOME`，PATH 带上这个 pnpm，`dsh plugin --profile pnpm69 add @deepseek-ai/dsh-experimental-session-search`
  → DSH 初始化 profile、调 pnpm 下载 7 包、写入 lockfile、插件落进 `node_modules/@deepseek-ai/`，**PLUGIN_EXIT=0，4.2 s**。
  同法 `add is-odd@3.0.1` 也成功（DSH 提示"is-odd declares no dsh.bundle — installed as a plain dependency"，属正常）。
- 装进台式机后用 **Human 会话的真实 PATH**（取自 `dsh web` 进程的 `/proc/<pid>/environ`）复测：`which pnpm` → `~/.nix-profile/bin/pnpm`，`dsh plugin … add is-odd` → PLUGIN_EXIT=0。

## 16.6 部署到台式机（已做，可回退）

- 以 DSH 的安装用户执行 `nix profile add /nix/store/4cyg53bk…-pnpm-12.25.1`（`nix profile list` 可见）。NixOS 会话 PATH 里有
  `~/.local/state/nix/profile/bin`（`~/.nix-profile/bin` 是同一处），所以 `dsh plugin` 直接找得到；profile 本身是 GC 根，#63 的每日 GC 不会回收它。
- 回退：`nix profile remove pnpm`。
- 声明式接线（推荐长期做法，不在本卡写域）：主 flake 加 `pnpm = pkgs.callPackage ./patches/pnpm/package.nix {}`，`environment.systemPackages = [ pnpm ]`；
  或者直接采用 16.7 的 nixpkgs 补丁后用 `pkgs.pnpm`。
- `~/.local/bin` 不在会话 PATH 里（`dsh` 本身也不在，启动器用的是绝对路径），所以没有把 pnpm 放到那里。

## 16.7 上游决策

| 对象 | 结论 | 理由 |
|---|---|---|
| pnpm 上游（pnpm/pnpm） | **不需要 PR** | 龙芯支持已由 #14683 合并（2026-11-19），12.23.0 起每个版本发布 `@pnpm/exe.linux-loong64`。唯一剩余缺口 `@pnpm/napi` 的 loong64 构建（可选加速件，缺它回退 JS）——可作为后续独立贡献，不影响本卡 |
| loongson-community/nixpkgs | **补丁已备好，提交需 Human 拍板** | 现状 `pnpm`（12.9.0）在龙芯只能 Rust 源码构建（无缓存、极慢、aws-lc 风险）；提案在 loongarch64 上改走官方 loong64 原生包：新增 `pkgs/development/tools/pnpm/generic-exe.nix`，`default.nix` 的 `callPnpm` 在 `isLoongArch64` 时选它（+102/−1，对 loong-master `0ff1aae`）。已验证：`nix-instantiate --parse` 通过、`pnpm_10`/`pnpm_11` 的 outPath 与 nixpkgs 原值相同、`pnpm_12` eval 为 12.25.1/binaryNativeCode/loongarch64-linux、构建 installCheck 通过、diff 在干净副本上 `patch -p1 --dry-run` 无冲突。渠道实测：该仓库 PR 开着（外部贡献者 PR #15 在列），搜索 `pnpm` 相关 PR 为 0（无重复）。**这是以 Human 的 GitHub 账号对外发言，本卡不代发**；文件在 `nixos/patches/pnpm/nixpkgs/` 与 `nixpkgs-pnpm-loong64.patch`，提 PR 时去掉文件头部的 "Proposal" 注释即可 |
| NixOS `nix-ld` | 不提 | 龙芯编不过是上游 cc-rs/nolibc 的问题，没有稳定复现环境分析，按 #61 的教训（无稳定复现不发帖）暂不报 |

## 16.8 自维护方案与版本跟随

- 配方自包含在 `nixos/patches/pnpm/`，不依赖 nixpkgs 的 pnpm 派生；升级只需 `bash update.sh [版本]`：
  它会先确认上游该版本的 optionalDependencies 仍含 `@pnpm/exe.linux-loong64`（否则拒绝——12.23.0 之前的 12.x 没有龙芯件），
  再取两个 tarball 的 SRI 哈希写回 `package.nix` 并构建验证。已实测：同版本重跑 → 配方逐字节不变、同 store path。
- 版本策略：跟随 registry `latest`（当前 12.25.1；`next-12` 预发布道不用）。pnpm 每个版本与 `@pnpm/exe.*` 同步发布，所以不会出现"有壳没二进制"的半版本。
- 巡检：建议在 #62 的 `nixos/cache-node/nvchecker.toml` 加一条 pnpm 的 github 源（不在本卡写域，已提请该文件负责人），检出新版本后人工跑 `update.sh`。
- DSH 升级（`npm update -g @deepseek-ai/dsh`）不影响 pnpm；反之亦然。DSH 仓库自己开发用的 `packageManager` 钉在 pnpm 11.x（纯 JS），与运行时插件安装无关。
- 若上游将来停止发布 loong64 exe（`update.sh` 会第一时间报出来）：退路是 nixpkgs `pnpm_11`（纯 JS，龙芯可用），代价是停在 11 大版本。

## 16.9 边界与未覆盖

- 只支持 glibc 龙芯（上游只发 glibc 版；musl 没有）；二进制要求 GLIBC ≥ 2.36，nixpkgs 当前 2.44。
- patchelf 后的二进制与上游 npm 包不逐字节相同（ELF 头的 interpreter/RUNPATH 改了），这是所有 NixOS 外来二进制包的共性。
- 没有在笔记本（192.168.50.244）上复验；配方本身与机器无关，但 `nix profile add` 的部署只做了台式机。
- 没有 Human 肉眼确认项：`dsh plugin` 是命令行操作，已用 Human 的真实 PATH 等效验证；Human 下次在终端跑 `pnpm --version` 即可看到 12.25.1。
- `@pnpm/napi` 的 loong64 构建、nix-ld 龙芯编译失败，都是上游缺口，不在本卡范围。
