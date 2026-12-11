# 18. 龙芯 Chromium 158 构建：xnnpack loong64 的根因与修复（#82）

> 读者：第一次接手这个项目、需要复现或继续维护龙芯 Chromium 构建的人。本文所有结论都有命令输出或文件路径作证。
> 状态（2026-12-10 10:05）：**构建成功**，nix 有效包已注册、二进制实测可运行；正在发布到两套二进制缓存。结果见 §18.7。

## 18.1 目标

在龙芯笔记本打包机（LoongArch64，NixOS 27.05）上用 Nix 构建 Chromium 158（`158.0.8127.107`），
产物用于 nixos 与 nixos-unstable 两套二进制缓存，供台式机日常使用（#82 第一项）。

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

## 18.8 Google 账户登录变体（#85，2026-12-11 设计定稿）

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
  再做 `chrome://sync-internals` 级验证（需 Human 真机登录一次），最后 `publish-artifact.sh` 发布（#84）。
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
| 发布 | `publish-artifact.sh --cache both`（#84 通用管线）双缓存签名 + rsync + 公网 narinfo 验证全过 |
| 台式机验证 | 普通用户 `--system-config` 零覆盖：双缓存 narinfo 200 + path-info + daemon store 拉取 + verify 全过（77s），`chromium --version` 实跑正常 |
| 真机登录确认 | 待 Human 在台式机 chromium 登录一次 Google 账户（chrome://sync-internals 可看同步状态） |

沙箱外续跑环境三坑（下轮续跑直接照抄）：① 原构建所用 gn 2026-10-23 若被 GC，从其 drv
`nix-store --realise` 恢复并 `--add-root` 防再清（老 gn 2026-08-14 会被 chromium 158 的 .gn 语法顶回）；
② gn gen 的探测脚本要 python3 在 PATH（目录形式，不是二进制路径）；③ pkg-config 等探测用
`nix develop .#chromiumGoogle --command …` 拿完整一致环境，并 `export NIX_BUILD_TOP=/root/ch82-work`
（env-vars 里部分原始路径随 GC 失效，勿直接 source 后硬用）。
