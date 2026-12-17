# 18. 龙芯 Chromium 158 构建：xnnpack loong64 的根因与修复

> 读者：第一次接手这个项目、需要复现或继续维护龙芯 Chromium 构建的人。本文所有结论都有命令输出或文件路径作证。
> 状态（2026-12-11）：chromium 158 龙芯构建已发布到两套二进制缓存（§18.7），由笔记本管线继续维护和发布。
> **带 Google 凭证的版本已彻底放弃**（Human 2026-12-11 决定）：先从两套公网缓存撤下（执行记录见 §18.9.3），
> 再于同日从龙芯台式机与笔记本上全部删除（台式机的入口与默认浏览器设置、两台机器上的构建产物、私有备份、
> 凭证文件与含密钥的派生项；台式机上的入口相关路径已于 2026-12-11 重启后全部删除，见 docs/26 §26.4）。
> 常规 chromium（不含凭证）不受影响。
> **2026-12-12 决定**：Human 彻底摒弃「带 Google 凭证的 chromium」（带凭证也达不到 Chrome 的登录体验）；
> §18.8–18.9 中与凭证相关的步骤、以及 `nixos/scripts/chromium/` 下三个旧工具（现已是只打印「已摒弃」的占位脚本）
> 仅为历史记录；纯 Chromium 的构建与分发见 §18.6 的 `chromiumLoong` 部分与 docs/20 §20.6。

## 18.1 目标

在龙芯笔记本打包机（LoongArch64，NixOS 27.05）上用 Nix 构建 Chromium 158（`158.0.8127.107`），
产物用于 nixos 与 nixos-unstable 两套二进制缓存，供台式机日常使用。

- 构建机：笔记本 `192.168.50.244`，龙芯 3A6000（4 核 8 线程），31 GiB 内存。
- nixpkgs：`github:loongson-community/nixpkgs/loong-master`（锁定 rev `6aa9dfb5ba1a3e8fb95f0efe20a7db5674c07792`）。
- 配方目录：`nixos/packages/chromium/`（`flake.nix` + `patches/`，自包含，可直接 `nix build .#chromiumLoong`）。

## 18.2 补丁层次（为什么不是「一个补丁」）

Chromium 在龙芯上要过三关，缺一不可：

| 层 | 内容 | 位置 |
|---|---|---|
| nixpkgs 层 | 给 nixpkgs 打 3 个小补丁：Rosetta Stone 加 loongarch、关 Java、关 SwiftShader | `flake.nix` 里的 `applyPatches`（`patches/rosetta-loongarch.patch` 等） |
| Chromium 上游移植 | AOSC-Dev 的 loongarch64 移植补丁集（sandbox/crashpad/dav1d/ffmpeg/swiftshader/GPU blocklist/杂项） | `patches/abbs/0013–0021`、`lsx-compiler-cpu-abi.patch`、`dawn-cipd-loongarch.patch` |
| 构建配方修补 | LLVM/FFmpeg 配置、**xnnpack loong64 源集** | `patches/llvm10-loong64-emptydeps.patch`、`patches/ffmpeg-config41.patch`、`patches/xnnpack-loong64-riscv-scalar.patch` |

AOSC 的两条补丁在本项目里被**有意丢弃**：

- `0020 xnnpack add-LoongArch-support`：它的源集清单是按旧版 xnnpack 生成物，会引用本机 158 源码里不存在的文件
  （实测：`third_party/xnnpack/src/src/operators/gaussian-grid.c` 缺失，构建在 ninja 起跑线即失败）。
- `0022 v8 loongarch backport`：158 的上游 v8 已包含更新的 loong64 后端修复，实测不需要。

## 18.3 根因：xnnpack 在 loong64 上没有源集

Chromium 的 xnnpack 按 CPU 架构选择要编译的微内核/算子源集（`third_party/xnnpack/BUILD.gn`）。
158 里 x86/arm64/riscv64 各有完整分支，**loong64 落进最后的 `else` 分支：`xnnpack_deps = []`**——
算子、配置、微内核一个都不编译，链接时全部未定义。

典型失败（`v8_context_snapshot_generator` 链接，build30 实测，日志第 83850–83893 行）共 20 个未定义符号，分两类：

1. **算子/subgraph 类 14 个**：`xnn_define_pack_lh`、`xnn_get_fingerprint`、`xnn_fingerprint_convolution2d_nchw/nhwc`、
   `xnn_fingerprint_deconvolution2d_nhwc`、`xnn_fingerprint_fully_connected_nc`、`xnn_set_fingerprint`、
   `xnn_subgraph_alias_fp32_fallback_data`、`xnn_define_unary(_elementwise_lut_in_place)`、
   `xnn_define_static_transpose/reduce_v2`、`xnn_define_fully_connected`、`xnn_define_batch_matrix_multiply`。
2. **微内核/打包类 6 个**：`xnn_f32_qc8w_gemm_minmax_ukernel_1x4/4x4__scalar`、
   `xnn_x8_packw_gemm_gio/goi_ukernel_x4__scalar(_u2)`、`xnn_pack(s)_qb4_weights_and_biases`。

只补算子集（第一类）会修好一部分符号，但第二类仍缺——这正是此前「每次构建都推进到 70–75% 才在链接处失败、
每过一关又倒在新一关」的结构性原因：链接把 xnnpack 依赖按层暴露，而不是补丁写法有错。

## 18.4 修复：复用 riscv64 的标量回退源集

riscv64 在本机 158 源码里维护了一整套**标量回退源集**（xnnpack 为 riscv64 生成、未启用 RVV 的通用 C/C++ 文件）。
loong64 与 riscv64 一样没有可用的 SIMD 微内核移植，需要的正是这同一组标量文件，因此不必手写清单：

`patches/xnnpack-loong64-riscv-scalar.patch`（313 行）只做两处：

1. 在 `current_cpu == "riscv64"` 分支后新增 `current_cpu == "loong64"` 分支，
   把 `xnnpack_deps` / `xnnpack_standalone_deps` 指向 riscv64 的 141 个标量源集（`*_riscv64` / `*_riscv64_standalone`）。
2. 把 riscv64 源集区的守卫从 `current_cpu == "riscv64"` 扩成 `current_cpu == "riscv64" || current_cpu == "loong64"`，
   让这些源集在 loong64 下也被定义。

安全性依据（脚本逐个解析 158 的 `BUILD.gn` 得到）：

- 141 个标量 `source_set` 与 141 个 `_standalone` 变体全部存在；
- 它们的 `sources` 全部是通用 C/C++ 文件（0 个 `rvv`/`.S`/riscv 专有文件）；
- `cflags` 全部为空，不会带入 RVV 编译选项。

代价：xnnpack 在龙芯上只走标量路径（无 SIMD 加速），功能完整、性能一般；这与 Chromium 在其他无 SIMD 平台的做法一致。

## 18.5 验证（符号级，已闭环）

在构建中途失败保留下来的完整构建树（`--keep-failed`）上实测：

```
# 1) 补丁应用 + 生成构建图
gn gen out/Release
# → Done. Made 36600 targets from 5105 files，无 WARNING

# 2) 全量构建图静态检查（是否有源文件缺失）
ninja -C out/Release -n chrome
# → 退出码 0，0 个 "missing and no known rule"

# 3) 关键源文件真实编译（loong64 clang 23.1.5）
#    f32-qc8w-gemm 1x4/4x4 scalar、x8-packw x4 gio/goi scalar、reference/packing.cc
# → 5/5 编译通过

# 4) 20 个失败符号逐个核对（LTO bitcode 必须用 llvm-nm，binutils nm 读不了）
llvm-nm --defined-only --format=posix <上面编出的 .o> <已有算子对象>
# → 20/20 全部为全局定义（T），缺失 0
```

仓库内配方的同一性核对（2026-12-09 16:15 实测）：把 `nixos/packages/chromium/` 复制到构建机后
`nix eval .#chromiumLoong.drvPath --raw` 输出 `/nix/store/xhqqgjidgbqm3li0fdz4bppkcy2ls4zd-chromium-unwrapped-158.0.8127.107.drv`，
与正在续跑构建所用的派生完全一致——即仓库里保存的配方就是实际在构建的那一份。

## 18.6 复现步骤（构建机）

```bash
# 1) 取得配方（本仓库）
cd nixos/packages/chromium

# 2) 构建（8 线程；3A6000 是 4 核 8 线程，约 1–2 天量级）
nix build .#chromiumLoong --cores 8 --print-build-logs

# 3) 验证产物（chromiumLoong 是 unwrapped 输出，可执行文件在 libexec 下）
./result/libexec/chromium/chromium --version
```

说明：

- 首次构建慢是硬件决定的（Chromium 全量约 5.7 万条构建边，其中 4 万多条是 C++ 编译）；
  构建中途失败时 Nix 会保留构建树（`--keep-failed`），可在保留树里应用补丁后用 `ninja` 增量续跑，不必从头再编。
- 该机曾出现 3 个 RUST 构建边偶发失败（rustc-wrapper 报 depfile 缺失），单边重跑即恢复；不是补丁问题，遇到重跑该目标即可。

## 18.7 结果（2026-12-10 实测）

| 项 | 结果 |
|---|---|
| 全量 chrome 构建 | ✅ `BUILD36_RESTART2_EXIT=0`（2026-12-10 09:54）；最终 chrome 二进制 500,813,880 字节；最终 LTO 链接约 39 分钟 |
| nix 有效包（out） | ✅ `/nix/store/k02vl0k5l98iyz42vv8r91s1ywh2zsps-chromium-unwrapped-158.0.8127.107`（narSize 721,180,896 B，deriver `xhqqgjid…-chromium-unwrapped-158.0.8127.107.drv`） |
| nix 有效包（sandbox） | ✅ `/nix/store/ydq4zh0rmw659lr79v1a1c45031qxv4p-chromium-unwrapped-158.0.8127.107-sandbox` |
| 二进制运行验证 | ✅ `.../libexec/chromium/chromium --version` → `Chromium 158.0.8127.107`（exit 0） |
| 发布到 nixos / nixos-unstable 两套缓存 | ✅ stable 与 unstable 均已写入签名缓存并同步到 VPS；台式机实测两套源都能查询命中，stable 源完成下载+校验+运行验证 |

构建时间线（实际）：

- 早期失败阶段：27+ 轮构建都倒在 `v8_context_snapshot_generator` 链接（xnnpack 符号缺失）。
- 2026-12-09 22:48 起为最后一轮（build35）；定位问题后于 12-09 15:35 起用保留构建树续跑，20:44 遇到一次沙箱外续跑的环境问题（`NIX_BUILD_TOP` 不一致导致 impure path reject，已修）；09:54 完成。
- 全量构建（含此前累计的编译）在本机（3A6000 4 核 8 线程）上约 40 小时量级；续跑阶段（约 2.4 万条边）约 18 小时。

客户端验证（台式机，2026-12-10 10:08–10:18）：
- stable 源：`nix path-info --store https://loongarch64nix.homebrewloongarch64.site/cache <路径>` 命中；`nix copy --from …` → PULL_EXIT=0；`nix store verify --no-trust` → VERIFY_RC=0；下载后的二进制直接运行输出 `Chromium 158.0.8127.107`。
- unstable 源：narinfo HTTP 200；`nix path-info --store https://loongarch64nix.homebrewloongarch64.site/cache-unstable <路径>` 命中。
- 说明：两套源的签名密钥不同（stable `loongarch64nix-cache-1`、unstable `loongarch64nix-unstable-cache-1`）；stable 源已在台式机可信公钥里，unstable 源需客户端主动加入（docs/15 §15.5）。

## 18.8 Google 账户登录变体（2026-12-11 设计定稿）

> **本节为历史记录（2026-12-12 Human 决定彻底摒弃带 Google 凭证的 chromium）**：
> chromiumGoogle 输出已退役（求值即得到摒弃说明），scripts/chromium 下的
> google-env-launcher.sh / tighten-google-secrets.sh / apply-local-chromium-google-entry.sh
> 三个工具已退役为占位脚本；只保留纯 Chromium（chromiumLoong，笔记本构建、经二进制
> 分发服务器分发、不带任何个人凭证，做法见 §18.6 与 docs/20 §20.6）。以下原文保留。

> **状态（2026-12-11）**：带凭证版**已撤下**——两套公网缓存只留无凭证版，带凭证版只保留在 Human 自己的台式机
> （台式机装好的那份）与笔记本私有备份里；台式机上的真机登录仍待 Human 确认。执行记录见 §18.9.3；§18.9 仍是处置手册。

目标：chromium 支持「Google 账户登录」（同步书签/扩展等）。无凭证的 stock 构建登录 Google 账户会被拒
（同步禁用）。机制结论（全部 eval 级实测）：

- nixpkgs 的 chromium 表达式（common.nix）已内置 `google_api_key`（标注「NixOS 专用，自己的发行版请自申请」），
  但**没有** `google_default_client_id` / `google_default_client_secret`——缺这两个就过不了 OAuth 登录。
- 注入点：`mkGnFlags` 的最后一步合并 `extraAttrs.gnFlags`；最终派生项的 `gnFlags` 是字符串，
  `overrideAttrs` 追加键值即生效。**drvPath 差检实证**（laptop /root/ch82-test）：
  基线 `xhqqgjid…-chromium-unwrapped-158.0.8127.107.drv`；追加
  `google_default_client_id="TESTID" google_default_client_secret="TESTSECRET"` 后 →
  `1hdbd6v1…-chromium-unwrapped-158.0.8127.107.drv`，且追加内容以正确带引号格式出现在 gnFlags 串里。
- 凭证来源（Human 操作，约 15 分钟，官方流程）：Google 账号订阅 chromium-dev 组（不订阅看不到
  Chrome Sync API）→ Cloud Console 建项目 → 启用 Chrome Sync API → 创建 OAuth 客户端（桌面应用类型）
  + API key。凭证编译进公开发布的二进制即半公开（Google 允许随发行版分发），但**原文不进公开仓库**：
  构建机本地 `/etc/nix/chromium-google-api.json`（0600），配方经 `--impure` + `CHROMIUM_GOOGLE_API_FILE`
  环境变量读取。
- 配方：flake 新增输出 `chromiumGoogle`（在 chromiumLoong 上追加 gnFlags；`api_key` 可选覆盖）。
- 构建：保留树 `/root/ch82-work/src/out/Release` 仍在——gn 参数变化触发增量重建（google_apis/signin
  相关目标 + 最终 LTO 链接），预计数小时而非 40 小时全量。构建后先查 `out/Release/args.gn` 确认三个键生效，
  再做 `chrome://sync-internals` 级验证（需 Human 真机登录一次），最后 `publish-artifact.sh` 发布。
- 免构建退路（如 Human 选择）：Chromium 运行时读 `GOOGLE_API_KEY` / `GOOGLE_DEFAULT_CLIENT_ID` /
  `GOOGLE_DEFAULT_CLIENT_SECRET` 环境变量——给桌面启动器注入即可，当天可用；但交付物以构建变体为准。

### 18.8.1 构建与发布结果（2026-12-11 完成）

凭证到位后实际执行（全部实测）：

| 步骤 | 结果 |
|---|---|
| 凭证落盘 | Human 的 client_secret 文件转为构建格式 `/etc/nix/chromium-google-api.json`（0600，仅构建机，不入库；无 api_key 字段→沿用 nixpkgs 自带的 google_api_key） |
| args.gn | 备份 `args.gn.bak-google` 后追加 `google_default_client_id`/`google_default_client_secret` 两键 |
| gn gen | ✅ GN_RC=0（36600 targets / 5105 files / 9.85s），`gn args --list` 实读 client_id 从 `args.gn:43` 生效 |
| 增量规模 | ninja 干跑仅 **135 边**（google_apis/signin 相关）——增量判断成立 |
| 实编 | ✅ NINJA_RC=0，15 分 16 秒（01:23:00→01:38:16 UTC；thin-LTO 增量链接远快于首版全量 39 分钟） |
| 冒烟 | `Chromium 158.0.8127.107` 可运行；client_id/secret 在二进制中（strings 计数确认，不回显） |
| 注册 | 按 ch82-register 流程（ch85-register.sh）：out `/nix/store/qf3px2hywhi0gdfldvljwpdz1ssby134-chromium-unwrapped-158.0.8127.107` + sandbox `…/rzvfq9fz…-sandbox`，均为 nix 有效路径，deriver 指向 chromiumGoogle 的 drv `v040baw9…` |
| 发布 | `publish-artifact.sh --cache both`双缓存签名 + rsync + 公网 narinfo 验证全过 |
| 台式机验证 | 普通用户 `--system-config` 零覆盖：双缓存 narinfo 200 + path-info + daemon store 拉取 + verify 全过（77s），`chromium --version` 实跑正常 |
| 真机登录确认 | 待 Human 在台式机 chromium 登录一次 Google 账户（chrome://sync-internals 可看同步状态） |

沙箱外续跑环境三坑（下轮续跑直接照抄）：① 原构建所用 gn 2026-10-23 若被 GC，从其 drv
`nix-store --realise` 恢复并 `--add-root` 防再清（老 gn 2026-08-14 会被 chromium 158 的 .gn 语法顶回）；
② gn gen 的探测脚本要 python3 在 PATH（目录形式，不是二进制路径）；③ pkg-config 等探测用
`nix develop .#chromiumGoogle --command …` 拿完整一致环境，并 `export NIX_BUILD_TOP=/root/ch82-work`
（env-vars 里部分原始路径随 GC 失效，勿直接 source 后硬用）。

## 18.9 凭证的轮换、撤回与处置（2026-12-11）

> **本节为历史记录（2026-12-12 Human 决定摒弃带 Google 凭证的 chromium）**：不再有凭证需要轮换；
> 撤销产物的安全闸 `revoke-google-artifacts.sh` 仍保留，纯 Chromium 的做法见 §18.6 与 docs/20 §20.6。

写给第一次接手的人：照着做就行，不用回头翻别处。三个脚本都在 `nixos/scripts/chromium/`，
**默认只演练**（列出将要删、将要改的内容，不动任何东西），真正执行必须显式加参数。
当时只写了手册、收紧了构建机权限，**没有**执行任何撤回或轮换——那两件事等 Human 决定后另派。

### 18.9.1 先弄清楚：凭证在哪里、什么是公开的

| 东西 | 在哪 | 谁能拿到 |
|---|---|---|
| 凭证原件 | 构建机（笔记本）`/etc/nix/chromium-google-api.json`（0600 root；字段 `client_id`、`client_secret`，`api_key` 可选——没有就用构建自带的 nixpkgs 公钥，那把不是 Human 的） | 只有 root |
| 带凭证的二进制 | store 路径 `…/qf3px2hy…-chromium-unwrapped-158.0.8127.107`（client_id/secret 编在 chrome 可执行文件里） | 下载到这个 NAR 的任何人 |
| 它的公网副本 | 两套公网缓存各一份 `<hash>.narinfo` + `nar/<filehash>.nar.zst`：`https://loongarch64nix.homebrewloongarch64.site/cache/`（stable）与 `…/cache-unstable/`（unstable）；本地对应 `/srv/loongarch64nix-cache{,-unstable}`，服务器对应 `/srv/http/cache{,-unstable}` | **任何能上网的人**（匿名取 narinfo 返回 200，实测） |
| 含凭证的派生项（.drv）及其输出 | 构建机 `/nix/store/` 里两个 .drv（本体与 `nix develop` 的环境派生项），明文含 secret；环境派生项的输出（一段环境脚本）曾把 secret 又带了一遍 | 12-11 起 .drv 仅 root、环境输出已删除（§18.9.6）；都没有发布到缓存 |
| 保留构建树里的 `args.gn` | 构建机 `/root/ch82-work/src/out/Release/args.gn` | 只有 root（在 `/root` 0700 之下） |

要点：**重新发布不会让旧产物消失**。缓存是"只增不删"的 rsync，旧 NAR 会一直留在两套缓存里，
直到有人显式删掉——所以轮换和撤回都含"删旧产物"这一步。

### 18.9.2 轮换（换了密钥，让旧二进制里的 secret 作废）

什么时候做：凭证确认或怀疑被别人拿去用；或者决定撤回的同时顺手换一把。顺序是**先换密钥再删旧产物**——
密钥一重置，已经扩散出去的旧 secret 立刻失效，公网上那份旧二进制就只是一段没用的数据了。

| 步 | 在哪台机器 | 做什么 | 怎么确认做完 |
|---|---|---|---|
| 1 | 任何能上网的电脑，用 Human 的 Google 账号 | Google Cloud 控制台 → API 和服务 → 凭据 → 打开这个 OAuth 客户端（桌面应用类型）。有「重置密钥」就重置；没有就新建一个桌面应用客户端，得到新的 client_id 与 secret。API key 不动 | 凭据页显示的创建/重置时间是刚才；旧 secret 已不可见 |
| 2 | 构建机（笔记本），root | 按新值改 `/etc/nix/chromium-google-api.json`（同样的字段），`chmod 0600`。**不要**把新值贴进任何文档、Thread 或终端回显 | `stat -c %a` 输出 `600`；`bash nixos/scripts/chromium/tighten-google-secrets.sh`（演练）能读到字段（只打印命中数） |
| 3 | 构建机，root | 重建：按 §18.6 / §18.8.1 的做法——配方 `nixos/packages/chromium` 的输出 `chromiumGoogle`（`CHROMIUM_GOOGLE_API_FILE=/etc/nix/chromium-google-api.json nix build --impure .#chromiumGoogle`）。全量约 40 小时；若保留树 `/root/ch82-work/src` 还在，gn 参数变化只触发增量（上次 15 分钟），增量结果用构建机上的注册脚本登记成 nix 有效路径（`/root/ch85-register.sh`，未入库，开头三行 OUT/SANDBOX/DRV 要改成新的哈希） | `nix-store -q --outputs <新 .drv>` 能列出新的 out 与 sandbox 路径；新二进制 `--version` 正常 |
| 4 | 构建机，root | 发布新版本：`bash nixos/cache-node/publish-artifact.sh --cache both <新 out 路径> <新 sandbox 路径>` | 脚本末尾每条 `✓ …narinfo HTTP 200，签名 …` |
| 5 | 构建机，root | 删除**旧**产物：`bash nixos/scripts/chromium/revoke-google-artifacts.sh --drv /nix/store/<旧 .drv>`（先演练看清单），确认后 `--apply-local --apply-vps --verify` | 脚本打印「已删(笔记本) …」「已删(服务器) …」，最后「复核通过」 |
| 6 | 构建机，root | 收紧新派生项及其输出：`bash nixos/scripts/chromium/tighten-google-secrets.sh --apply`（含 secret 的一次性 `nix develop` 环境输出会被它直接删掉） | 脚本小结里「输出文件 0 个计划删除、0 个计划改 0600」，.drv 都是 `-rw-------` |
| 7 | 台式机，Human | 用新版本登录一次 Google 账户 | 登录成功，`chrome://sync-internals` 显示同步已开启 |

第 5 步的脚本会先把两套缓存里属于旧产物的文件列出来（narinfo 和它引用的 NAR）。sandbox 那个输出与无凭证版
共用同一个 NAR 文件，脚本发现被别的 narinfo 引用时会保留 NAR、只删 narinfo。只删服务器不删笔记本会被拒绝——
否则下一次 `publish-artifact.sh` 的 rsync 会把它原样传回去。

### 18.9.3 撤回（公网只留无凭证版）

什么时候做：Human 决定不带凭证版对外发行。撤回之后外部用户按 §18.6 的配方自己申请凭证、自己构建。

**分工（Human 2026-12-11 决定）**：带 Google 凭证的 chromium 只在龙芯**台式机**上编译和维护，永不发布到分发服务器；
龙芯**笔记本**只维护并发布不含凭证的 chromium。三处发布脚本带拒绝名单，名单里的带凭证路径一律拒绝发布
（规定、名单与遇到时的处理办法见 docs/13 §13.11）。

**执行记录（2026-12-11，PMO 放行后执行）**：
- 撤前：带凭证版 `qf3px2hy…`/`rzvfq9fz…` 的 narinfo 与主 NAR 在两套缓存均 HTTP 200；无凭证版 `k02vl0k5…` 两套 200。
- 演练与执行：`revoke-google-artifacts.sh --drv v040baw9… --apply-local --apply-vps --verify`，REVOKE_EXIT=0——笔记本缓存源目录 6 个文件、
  服务器 6 个文件（各 403,871,960 B）删除；与无凭证版共用的 sandbox NAR 两侧均保留、只删 narinfo。脚本复核 6 条 narinfo 全部 404。
- 撤后（宿主机匿名复核）：两套缓存带凭证版 narinfo 404、主 NAR 404；无凭证版 narinfo 200（其 sandbox 200）。台式机以日常用户
  `verify-pull.sh --cache both --pull --system-config` 拉无凭证版：两套签名核对、拉取、`nix store verify` 全过（PULL_EXIT=0）。
- 不会重新发布：两套缓存源目录里相关 narinfo/NAR 已移除；三处发布脚本带拒绝名单（docs/13 §13.11），`cache-node/publish.sh` 在签名之后、
  同步之前再查一次；夹具 49/49。台式机的入口配置是部署树里不入库的本地模块，公网 heavy 闭包不引用带凭证包。
- 私有保留：台式机装好的那份仍可运行（日常用户 `chromium --version` = 158.0.8127.107），两个输出各有回收根；笔记本回收根
  `/nix/var/nix/gcroots/chromium-google-158/`，私有备份 `/srv/private-backup/chromium-google-158/`（0700；file:// 缓存格式，107 条 narinfo，
  255 MiB，**全部用 unstable 缓存私钥签名**——Nix 不信任未签名的 file:// 缓存，签名后台式机按 README 的
  `nix copy --from file://…/cache <两个路径>` 直接恢复、不需要额外参数；2026-12-11 已按 README 恢复到一次性商店实测：107 个路径、
  `nix store verify --no-trust` 通过、主程序 `--version` 正常）。备份含凭证，不得放进会同步到公网的目录。

| 步 | 在哪台机器 | 做什么 | 怎么确认做完 |
|---|---|---|---|
| 1 | 构建机，root | `bash nixos/scripts/chromium/revoke-google-artifacts.sh --drv /nix/store/v040baw92l0avvvksy7shlzl40ma0llj-chromium-unwrapped-158.0.8127.107.drv` 看清单（当时实测的清单：笔记本 6 个文件、服务器 6 个文件，各约 404 MB） | 输出里全是「将删除(笔记本)/将删除(服务器)」，没有别的路径 |
| 2 | 构建机，root | 同一条命令加 `--apply-local --apply-vps --verify` | 「复核通过」；两条公网 narinfo 地址返回的不是 200 |
| 3 | 任何机器 | 确认无凭证版还在：`curl -sI https://loongarch64nix.homebrewloongarch64.site/cache/k02vl0k5l98iyz42vv8r91s1ywh2zsps.narinfo`（stable）与把 `cache` 换成 `cache-unstable`（unstable） | 两条都是 200 |
| 4 | 任何机器，几小时后 | 复查一次第 2 步的 `--verify`（服务器和客户端都可能缓存 404/200，隔一会儿再看更可靠） | 仍不是 200 |
| 5 | 构建机，root（可选） | 撤回之后旧 .drv 没有保留价值：`nix-store --delete /nix/store/v040baw92l0avvvksy7shlzl40ma0llj-chromium-unwrapped-158.0.8127.107.drv /nix/store/9m8mbqbg06pj1lpliyn5h5mkwzqfy2cn-chromium-unwrapped-158.0.8127.107-env.drv`；若期间又跑过 `nix develop .#chromiumGoogle`，先用 `bash nixos/scripts/chromium/tighten-google-secrets.sh` 看一眼，它会列出新生成的含 secret 的环境输出并（`--apply` 时）删掉。删 .drv 后输出路径本身不受影响 | `nix derivation show <drv>` 报不在 store 里；脚本演练里「输出文件 0 个」 |

**Human 自己的机器怎么继续用 Google 登录**（两条路，推荐 B）：

- A. 私下保留带凭证版：那个 store 路径还在构建机的 `/nix/store` 里。要装到台式机，走内网而不是公网缓存：
  `nix copy --from ssh://root@<构建机> /nix/store/qf3px2hy…-chromium-unwrapped-158.0.8127.107`，再
  `nix-store --add-root /nix/var/nix/gcroots/chromium-google <路径>` 防垃圾回收。缺点：凭证仍在二进制里，复制到哪台机器就暴露给那台机器的所有账号；
  轮换后这个副本作废，要重来。
- B. 用公网的无凭证版 + 启动时注入（**待实测的前提，不是已验证的退路**）：把凭证放到 `~/.config/chromium/google-api.json`
  （0600，归 Human），用 `nixos/scripts/chromium/google-env-launcher.sh <chromium 可执行文件>` 启动。它把 `client_id`/`client_secret`
  放进 `GOOGLE_DEFAULT_CLIENT_ID`/`GOOGLE_DEFAULT_CLIENT_SECRET` 环境变量（JSON 里有 `api_key` 才设 `GOOGLE_API_KEY`）。
  依据只是上游代码的行为：Chromium（非 Chrome 品牌）在运行时允许环境变量覆盖编译期内置值——Chromium 源码
  `google_apis/api_key_cache.cc` 里 `allow_override_via_environment = !BUILDFLAG(GOOGLE_CHROME_BRANDING)`；§18.8 的"免构建退路"说的就是它。
  **本仓库还没有在无凭证版上真机验证过这条路**。Human 做分发决定前，最值得先花五分钟实测的就是它：拿无凭证版 + 启动器登录一次，
  成功就不需要带凭证的公网包。启动器默认演练只打印会设哪些变量（长度）和最终命令，加 `--run` 才启动。
  另一个前提：台式机得先装上无凭证版（写本节时台式机的系统闭包里还没有任何 chromium 包，把它接进桌面是另一张卡）。

### 18.9.4 日常该看什么（每月一次，或出事时）

| 看什么 | 在哪 | 正常是什么样 | 不正常怎么办 |
|---|---|---|---|
| 同意屏幕的发布状态 | Google Cloud 控制台 → API 和服务 → OAuth 同意屏幕 | 「已发布 / In production」，或明知是「测试 / Testing」且只给自己用 | 处于 Testing 时刷新令牌 7 天过期、最多 100 个测试用户——要么发布为正式，要么把自己加进测试用户 |
| 授权用户 | 同一页面（测试用户列表）；自己账号的 myaccount.google.com/permissions | 只有自己（和自己明确同意过的应用） | 有不认识的应用/账号 → 撤销授权，按 §18.9.2 轮换 |
| 请求量 | API 和服务 → 信息中心 / Chrome Sync API 的配额与用量图 | 平稳，与自己的使用量相符 | 突然成倍上涨 → 很可能是别人在用你的 client_id/密钥，按 §18.9.2 轮换 |
| Google 发来的邮件 | 项目联系邮箱 | 无异常 | 收到"未经验证的应用""滥用"类通知 → 按邮件处理，必要时轮换 |
| 公网上带凭证版还在不在 | 任何机器：`curl -sI <narinfo 地址>`（地址见 §18.9.1）；在构建机上也可 `bash nixos/scripts/chromium/revoke-google-artifacts.sh --drv <drv> --verify` | 撤回后应不是 200；未撤回时是 200（这是已知状态，不是故障） | 与预期不符就按 §18.9.3 处理 |
| 构建机上含 secret 的文件 | 构建机：`bash nixos/scripts/chromium/tighten-google-secrets.sh`（演练） | 含 secret 的 .drv 都是 `-rw-------`；小结里「输出文件 0 个计划删除、0 个计划改 0600」（产物本体只报告） | .drv 变回 0444（`nix store verify --repair` 或重新实例化会这样），或又跑过 `nix develop` 生成了新的含 secret 的环境输出 → 加 `--apply` 重跑 |

### 18.9.5 对照表：用户看到什么、实际是什么、怎么办

| 用户看到什么 | 实际是什么 | 怎么办 |
|---|---|---|
| 登录时提示「此应用已被屏蔽 / app blocked」「管理员尚未批准此应用」 | Google 停用了这个 OAuth 客户端（被滥用、违反政策或长期处于测试状态） | §18.9.2 轮换（新建客户端），并在同意屏幕把应用发布为正式 |
| 授权页上的应用名/图标不是自己的，或出现「Google 尚未验证此应用」 | 别人拿同一对 client_id/secret 做了自己的应用；或自己的应用处于 Testing 且未验证 | §18.9.3 撤回 + §18.9.2 轮换；应用名不对的那条授权立即在 myaccount.google.com/permissions 撤销 |
| 每隔约 7 天就要重新登录一次 | 同意屏幕处于 Testing：刷新令牌 7 天过期 | 同意屏幕发布为正式，或把自己加入测试用户 |
| 登录直接失败，提示 invalid_client | 二进制里的 secret 已失效（轮换后旧版本仍在用），或 client_id 与 secret 不配 | 用新版本；旧版本按 §18.9.2 第 5 步删除 |
| 能登录，但书签/扩展不同步，或提示同步被管理员停用 | API key 无效、Chrome Sync API 未启用，或账号没订阅 chromium-dev 组 | Cloud 控制台检查 Chrome Sync API 与 API key；按 §18.8 的凭证来源一节重做 |
| 用了撤回后的"无凭证版 + 启动器"却登录不了 | 环境变量没传进去：启动器没加 `--run`、凭证文件路径/权限不对（应 0600 归当前用户）、或用了 Chrome 品牌的二进制（品牌构建不允许环境变量覆盖） | 先跑启动器的演练模式看"将设置"那行；确认用的是本仓库的 Chromium |

### 18.9.6 构建机权限收紧（2026-12-11，含验收退回后的补做）

构建机上含 client_secret 的地方一共三类，处置不同：

| 东西 | 处置 | 为什么 |
|---|---|---|
| `/etc/nix/chromium-google-api.json` | 原本就是 0600，未改 | — |
| 两个明文含 secret 的 .drv（`v040baw9…-chromium-unwrapped-158.0.8127.107.drv` 本体、`9m8mbqbg…-…-env.drv` 即 `nix develop` 的环境派生项） | 0444 → 0600 | 以后还要用它们增量重建；改权限后非 root 读不到，root/守护进程照常 |
| 环境派生项的**输出** `v51rgm5s…-chromium-unwrapped-158.0.8127.107-env`（362,337 B 的环境脚本，明文含 secret，原 0444） | **直接删除**（`nix-store --delete`） | 它是一次性 `nix develop` 环境，没有任何回收根、没有别的引用者（`nix-store -q --referrers` 只有它自己），随时可再生；删掉比改权限更干净也更耐久。这是验收退回时由验收方指出的漏项（第一版脚本只扫 .drv） |
| 带凭证产物本体 `qf3px2hy…/libexec/chromium/chromium`（555） | 只报告，不改 | 它就是产物本身，怎么处理见 §18.9.2 / §18.9.3 |

`/nix/store/.links/` 下的硬链接与上面的文件是同一个 inode，chmod 对它们一并生效，不用单独处理。

```
改动前
-rw------- 1 root root   146 /etc/nix/chromium-google-api.json
-r--r--r-- 1 root root 75576 /nix/store/9m8mbqbg06pj1lpliyn5h5mkwzqfy2cn-chromium-unwrapped-158.0.8127.107-env.drv
-r--r--r-- 1 root root 75575 /nix/store/v040baw92l0avvvksy7shlzl40ma0llj-chromium-unwrapped-158.0.8127.107.drv
-r--r--r-- 2 root root 362337 /nix/store/v51rgm5szwcbn4q15vx8b6a4pspfx71h-chromium-unwrapped-158.0.8127.107-env
改动后
-rw------- 1 root root   146 /etc/nix/chromium-google-api.json
-rw------- 1 root root 75576 /nix/store/9m8mbqbg06pj1lpliyn5h5mkwzqfy2cn-chromium-unwrapped-158.0.8127.107-env.drv
-rw------- 1 root root 75575 /nix/store/v040baw92l0avvvksy7shlzl40ma0llj-chromium-unwrapped-158.0.8127.107.drv
（v51rgm5s…-env 已删除：nix-store --delete → 1 store paths deleted, 353.8 KiB freed）
```

- 做法：`nixos/scripts/chromium/tighten-google-secrets.sh --apply`。它会找出所有含 secret 的 .drv，再逐个检查这些 .drv 的输出：
  产物本体只报告；其余含 secret 的普通文件没有别的引用者就删、有引用者就改 0600。NixOS 把 `/nix/store` 挂成只读，
  只有 nix 守护进程的挂载名字空间里可写，所以 chmod 在直接失败后自动 `nsenter` 进 nix-daemon 改（同一个 inode），删除走 `nix-store`（经守护进程）。
- 验证（非 root 账号 `user`，uid 1001）：`head` 两个 .drv 和那个环境输出都是「无法以读模式打开」；`nix derivation show <drv>` 同样
  `Permission denied`——这版 Nix 命令行在本机读 .drv 文件，不经过守护进程取内容，所以 chmod 就够了。root 与守护进程的
  `nix-store -q --outputs/--deriver` 照常（2 个输出、deriver 正确）；不带 secret 的 `-env-sandbox` 输出未动。
- 对构建没有影响：构建由守护进程以 root 身份读写 .drv，nixbld 用户不直接读 .drv 文件。
- 仍然要注意的三件事（都不在本卡处理）：
  ① `nix store verify --repair` 或同一路径被重新实例化会把 .drv 权限改回 0444——重跑一次脚本即可；
  ② 再跑一次 `nix develop .#chromiumGoogle` 会重新生成 0444 的环境输出——脚本现在会把它列出来，`--apply` 即删；
  ③ 耐久解是轮换或撤回之后用 `nix-store --delete` 删掉旧 .drv（§18.9.3 第 5 步）——在那之前，文件还在，只是非 root 读不到。

## 18.9 包装层与日常使用（2026-12-13，第一阶段）

- 第二阶段开关（2026-12-13 预置，默认关闭）：`desktop.chromiumLoong.enable`（nixos/modules/desktop/chromium-loong.nix）。开启后把 chromiumLoongWrapped 加进台式机系统包（入口/图标），并由 security.wrappers 提供 setuid 沙箱助手（/run/wrappers/bin/__chromium-suid-sandbox，入口经二级包装把 CHROME_DEVEL_SANDBOX 指向该路径）。默认关闭时台式机与笔记本系统闭包哈希与未加模块完全一致（构建机对照求值证实）。**由主理人在重编窗口验证通过后打开**（开启要等重编完成；2026-12-17 重编验证已通过并打开，见 §18.10.1）。
- 求值/取回：`nix build nixos/packages/chromium#chromiumLoongWrapped`——包装层只引用已发布的 out
  （k02vl0k5…，libexec 下真身）与 sandbox 输出（ydq4zh0r…，当前为空），构建只需替代取回 sandbox
  （7.1 KiB）加一次秒级小派生，**零 Chromium 构建**。
- 入口：`chromium-loong-wrapped/bin/chromium`（makeWrapper 包装）；`.desktop`（Exec 已指向包装）与
  hicolor 图标随包提供，装进配置即出现在应用菜单。
- 沙箱验证（构建机，非 root nixbld1，headless dump-dom，2026-12-13）：
  - **不带 `--no-sandbox`：启动即非法指令崩溃（核心已转储）**——沙箱初始化路径在龙芯 158 上不可用；
  - 带 `--no-sandbox`：正常运行（exit 0）。
  - 内核设置两台机器相同且无碍：user.max_user_namespaces 已启用（台式机 259930、构建机 129622），
    无 unprivileged_userns_clone 限制；失败原因不在内核开关，疑在 loongarch 移植的沙箱/崩溃处理代码
    （abbs 0013 沙箱补丁覆盖面），待另查。
- **结论：沙箱验证不过 → 不启用（第二阶段暂缓）**（后续修复与 2026-12-17 启用见 §18.10.1）；台式机默认浏览器仍为 Firefox。临时使用请自知
  `--no-sandbox` 风险，不建议日常如此。

## 18.10 沙箱「非法指令」崩溃调查（2026-12-13，含修复进展）

- 复现：非 root（nixbld1）不带 `--no-sandbox` 运行包装层 → SIGILL rc=132；带 `--no-sandbox` 正常。
- 两道坎与现状：① nixpkgs 补丁使 Chromium 强制要求 `CHROME_DEVEL_SANDBOX` 指定 setuid 沙箱助手
  （common.nix 对 setuid_sandbox_host.cc 的 substituteInPlace 实证），而 sandbox 输出为空 → 未设即崩
  （CHECK 陷阱 0x38600400+break，121,592 处同形态，由 getenv 后的 beqz 跳入）。**已修**：包装层接线
  改指 sandbox 输出真实路径 bin/__chromium-suid-sandbox，非 root 实测带助手后越过第一道坎（无 SIGILL）。
  助手在 nix store 内无 setuid 位，实测用临时副本 chmod 4755；正式部署需 security.wrappers 设 setuid。
- 第二道坎（真正原因，源码实证）：seccomp-BPF 拒绝 mmap(222)（len≈8MB、prot=读|写、
  flags=MAP_PRIVATE|MAP_ANONYMOUS|MAP_STACK，即线程栈分配）。原因：**syscall_sets.cc 的 IsMmap
  的 arch 条件缺 `__loongarch__`**——龙芯上 IsMmap(222)=false，mmap 被当未知调用直接 SIGSYS，
  根本进不了 flags 白名单检查。旁证：0014 loongarch 补丁给 syscall_sets.cc 加了 28 处 __loongarch__（30 行）
  （含 IsAllowedAddressSpaceAccess 的 mseal 守卫），唯独漏了 IsMmap。
- 补丁草案：syscall_sets.cc 的 IsMmap 条件加 `|| defined(__loongarch__)`（1 行）。
- 上游提交说明（现象/根因/最小补丁/验证/各上游提交方式）已整理在
  [`nixos/packages/chromium/patches/abbs/README-0023-upstream.md`](../nixos/packages/chromium/patches/abbs/README-0023-upstream.md)（只准备、不提交；AOSC 不提交，Chromium 完整移植不提交、单点修复待 Human 决定）；Chromium 上游态度与门槛调查见 [`UPSTREAM-LOONGARCH.md`](../nixos/packages/chromium/UPSTREAM-LOONGARCH.md)。

- 验证计划：重编 sandbox 库并重新链接 chromium——**构建树未保留，需要约 40 小时全量重编**，
  由主理人转 Human 决定构建窗口；重编后在构建机以非 root 复跑 headless 验证。
- 现状（2026-12-13 调查阶段）：Chromium 不装进台式机（不启用）；包装层已落地不受影响。
  2026-12-17 已重编验证并在第二阶段启用（见 §18.10.1）。

### 18.10.1 构建窗口手册（2026-12-13 起优先用脚本；手工命令为兜底）

- 脚本：`nixos/unstable-build/build-window.sh`（全部子命令支持 --dry-run，只打印不改状态）。
- open：`build-window.sh open --dest /srv/chromium-build --commit <含 0023 提交>`
  （--repo 默认 /srv/loongarch64nix-src——周更对齐的是发布树，部署树 /root/nixos 不被对齐、可能缺补丁提交；
  兜底默认=开窗+44h，本次窗口请加 --fallback-at "2026-12-17 18:00" 作上限）。自动做：前置核对（无段/发布在跑、
  锁空闲、5 支定时器在位，不满足拒绝并列原因）→ 克隆检出并核对该提交在树中可解析（不可解析拒绝并提示
  换 --repo 或先 fetch+checkout）→ 暂停 5 支定时器 → 写 /run 恢复脚本与 oneshot 单元（幂等 start 5 支 +
  logger；**创建后不 start**）→ daemon-reload → 建兜底 timer → 核对 `systemctl cat chromium-restore-timers.service`。
- start：`build-window.sh start --dest /srv/chromium-build`（起构建单元：工作目录为 flake 子目录、
  OnSuccess/OnFailure 自动收窗、日志 append、--keep-failed；解释器写本机绝对路径
  （如 /run/current-system/sw/bin/bash——这台机器没有 /bin/bash）。开窗标记写在 /run
  （window-opened），status 从同一处读已用时长，收窗时清理。start 后用 status 确认
  5 支定时器仍是 stopped；若显示 active，说明 start 失败触发了自动收窗（需修正后重新 open）。
- status：`build-window.sh status`（只读：5 支定时器/构建单元/直跑的构建进程/编译进度/恢复单元/兜底/日志末 20 行/已用时长；判断窗口是否仍在，以 `status` 的「直跑的构建进程」行为准——构建单元 inactive 不代表构建没在跑）。
- **2026-12-16 16:38 链接失败（Argument list too long，exit 126）**：最后一步 `LINK ./chrome` 用
  `@chrome.rsp`，cc-wrapper 先把响应文件展开成参数；普通 `clang-wrapper` 的 `bin/clang++` 第 274 行
  默认 `NIX_CC_USE_RESPONSE_FILE:-1`，会再写回新响应文件；`ccache-links-wrapper` 默认 `:-0`，于是直接
  exec 展开后的全部参数，超过本机 ARG_MAX（2,097,152）→ E2BIG/exit 126。27 小时编译产物随失败的
  沙箱构建树丢失（手工启动的命令没带 `--keep-failed`）。修法：`chromiumLoong` 派生 env 设
  `NIX_CC_USE_RESPONSE_FILE = "1"`，让 ccache 包装与普通 wrapper 一样走响应文件；不撤销缓存接线。
  已用同一条 wrapper 链、链接参数来自超过 ARG_MAX 响应文件的微型派生验证（不设 → 126；设了 → 链接
  成功、产物可执行）。重跑必须走 `build-window.sh start`（带 `--keep-failed`、`--print-build-logs`，
  以真实退出码为准），不要手工 `nohup … | tee`——`tee` 会把失败退出码变成 0，且漏 `--keep-failed`
  会丢失构建树。
- close：`build-window.sh close`（幂等恢复 5 支定时器 + 清理 /run 单元 + daemon-reload）。

- 手工兜底（脚本不可用时照旧手敲；5 支=unstable-build/cont1/cont2/heavy/publish 四段定时器+publish）：
  1. 暂停：`systemctl stop` 上述 5 支 timer；核对 `systemctl list-timers --all | grep -E "unstable-build|publish"` 无 NEXT。
     rev-check/check-updates/check-lag/update/gc/weekly-readiness 不动（轻量或不在窗口内触发）。
  2. 写 /run/systemd/system/chromium-restore-timers.sh（幂等 start 5 支 + logger chromium-window）与同名
     .service（Type=oneshot）→ daemon-reload；**创建后不要 start 它**。瞬态与 /run 单元重启即丢，窗口内不要重启。
  3. 兜底：`systemd-run --unit=chromium-restore-fallback --on-calendar="2026-12-17 18:00:00" systemctl start chromium-restore-timers.service`。
  4. 构建：`systemd-run --collect --unit=chromium-build -p WorkingDirectory=/srv/chromium-build/nixos/packages/chromium -p StandardOutput=append:/srv/chromium-build/build.log -p OnSuccess=chromium-restore-timers.service -p OnFailure=chromium-restore-timers.service bash -c "export NIX_CONFIG='experimental-features = nix-command flakes'; mkdir -p /nix/var/nix/gcroots/chromium-window && nix build --print-build-logs --keep-failed --out-link /nix/var/nix/gcroots/chromium-window/chromium-window-build-$(date +%Y%m%d%H%M%S) .#chromiumLoong"`。构建成功的产物自动登记为 GC 根（发布到缓存前由它保住）；close 不删根，收窗输出里会给发布完成后的清理命令。
  5. 恢复（手动）：`systemctl start` 5 支定时器 + 清理 /run 单元 + daemon-reload。
- 验证：非 root headless **不带 --no-sandbox** 运行（预期不再有 seccomp 拒绝、dump-dom 正常）；通过后按
  docs/18 既有即时发布流程签名发布到缓存。
- 第二阶段启用清单（2026-12-17）：① 窗口验证通过后，Chromium 包装层闭包 108 个路径经
  `check-published.sh` 全在稳定缓存；② 台式机主机配置已设 `desktop.chromiumLoong.enable = true`
  （默认浏览器相关配置不动）；③ 开关前后对台式机系统各做 `nix build --dry-run` 对比（临时 flake
  副本）：按名字新增待建 5 个台式机侧小派生（security-wrapper-__chromium-suid-sandbox、
  suid-sgid-wrappers 单元脚本/服务、chromium-loong-desktop-entry 及其 fish 补全），另有 22 个系统
  顶层/装配件派生因开关换哈希（均为系统装配件，不含其它软件包），新增待取 15 个路径（3 个 Chromium
  产物 + 12 个包装/安全助手的直接依赖）；无 chromium-unwrapped/chromium-loong-wrapped/ccache 待建；
  ④ GNOME 可见性只读核对：包内 `.desktop` 的 `Categories` 含 `WebBrowser`，`MimeType` 含
  `x-scheme-handler/http` 与 `x-scheme-handler/https`；⑤ 已知问题 21.10（Chromium 沙箱）与 21.13 已同步。

## 18.11 编译缓存（ccache，2026-12-13）

- **接在哪**：nixpkgs 的 chromium 在 `common.nix` 用 `overrideCC llvmPackages.stdenv (...)` 自建
  `buildPlatformLlvmStdenv`（lld），其中 `llvmPackages` 来自 chromium 那个包集的 `pkgsBuildBuild`。
  子 flake 用 `pkgs.extend` 只改这个包集的 `pkgsBuildBuild.rustc.llvmPackages.stdenv`
  （换成 `ccacheStdenv.override { stdenv = 原 stdenv; extraConfig = "source ccache-guard.sh"; }`），
  并给 chromiumLoong 设 `CCACHE_DIR=/srv/chromium-ccache`、`CCACHE_MAXSIZE=50G`、
  `CCACHE_IGNOREOPTIONS="-frandom-seed=*"`。已核对 chromium 派生输入里出现
  `ccache-links-wrapper-4.14.3`；未用 `replaceStdenv`，包集 stdenv 不动。
- **周一窗口（默认沙箱）必须成功**：默认沙箱里 `/srv/chromium-ccache` 不可写，ccache 4.x 会以
  `ccache: error: Permission denied` **让编译失败**（实测 rc=1）——这会让 40 小时窗口在第一处编译中断。
  `ccache-guard.sh` 经 **setup hook** 注入（`ccache-guard-hook` 派生写 `nix-support/setup-hook`，
  加入 chromium 的 `nativeBuildInputs`；不依赖 buildPhase，因此 Chromium 这种自定义 buildPhase 的
  派生也会执行）：缓存目录建不出或不可写就 `export CCACHE_DISABLE=1`，整个构建里 ccache 退化为
  普通编译器、照常成功，产物与不接 ccache 时逐字节相同（实测默认沙箱 rc=0、DISABLED=1、sha256 一致；
  无守卫时 rc=1、日志 `ccache: error: Permission denied`）。
  守卫有测试：目录可写 → 保持启用；不可写/建不出 → 自动禁用。
- **范围**：原配方 dry-run 28 个待建；接缓存后仍 28 个，drv 清单只差 chromium 自身
  （gnrt 同哈希仅顺序不同）——依赖全部命中二进制缓存。
- **命中**：`CCACHE_IGNOREOPTIONS=-frandom-seed=*` 中和 Nix stdenv 按派生变化的随机种子；
  同一套 ccache 包装 stdenv 的两个小 C 派生连编两次：h5 miss、h6 hit（Hits 4→5）。
- **关沙箱跑（只允许有人值守）**：只有 `nix build --option sandbox false` 能让缓存真正落盘
  （默认 sandbox 与 relaxed 都写不进 /srv；`__sandboxMode="disabled"` 在当前 Nix 不生效）。
  今天实际发生过一次关沙箱实验构建把宿主机 `/dev/null` 变成普通文件的事故；因此关沙箱构建
  只允许有人值守，跑前跑后必须核对核心设备节点（预检「J. 核心设备节点」一段），发现不符立即
  按该段修法重建。**周一 40 小时窗口用默认沙箱，不关沙箱**，缓存自动关闭、构建不受影响。
- **替代**：坚持沙箱开启时没有跨次缓存；要缓存就得接受上述关沙箱的安全让步。
- **怎么用**：默认沙箱直接 `nix build .#chromiumLoong`（缓存自动关闭、必须成功）；
  想利用缓存才在有人值守下 `nix build --option sandbox false .#chromiumLoong`，跑前跑后核对设备节点。
