# 14. 上游版本自动巡检与自动更新管线（#62，2026-12-02）

> 目标（Human）：建立「上游版本自动巡检 → 自动更新 → 自动发布」管线——用 nvchecker 检查每个软件包的上游版本
> （包括 Nix4Loong / nixpkgs 龙芯分支、kernel.org、AOSC 等），实现下载、补丁测试、更新、二进制编译、推送、分发的自动化。
> Human 纠正（已采纳）：「内核跑通 = 所有包跑通」不成立——编译器 / 工具链 / glibc 的龙芯补丁最多最深，补丁适配风险是独立维度。

## 14.1 工具：nvchecker 2.22 在龙芯可用

- 实测（笔记本 192.168.50.244）：`nixpkgs.legacyPackages.loongarch64-linux.nvchecker` 从 flake 锁定的 loong-master 几分钟构建成功
  （`python3.14-nvchecker-2.22`，只补了 dulwich 等少数依赖），`nvchecker --version` = v2.22；对 GitHub release、GitHub 分支 HEAD、
  kernel.org JSON、文档基金会下载目录等源实测检出。
- 没有叫 "nvcheck" 的可用工具；nvchecker 就是 Human 说的那个"检查每个软件上游版本"的工具（lilydjwg/nvchecker）。
- GitHub 源选**不需要 token** 的类型（`use_latest_release` / `branch`）：匿名额度 60 次/小时，夜间一跑 7 个源绰绰有余；
  不把任何 token 写进文件（仓库纪律）。`use_latest_tag` 需 token，实测报 "token not given"，所以不用。
- 不用 nixpkgs-update：它面向 x86_64 的 nixpkgs 主线，不做龙芯分支对照，也不带我们的分层与发布。

## 14.2 分层（按 Human 要求如实写，不声称全包覆盖）

| 层 | 包类 | 巡检 | 更新动作 |
|---|---|---|---|
| **高风险（risk=manual）** | 内核、内核模块（la_ow_syscall）、旧世界兼容层（liblol）、编译器/工具链/glibc（后两者目前直接用 nixpkgs 的，若我们自建也归此类） | 照常检出，**发现新版即告警**（status.json + 落地页） | **不自动构建**。半自动：检出 → 补丁适配人工审核 → 笔记本 Canary 隔离构建 → 验证（启动/回归）→ 人工放行改版本号与哈希 → 走发布脚本 |
| **跟随 nixpkgs（risk=auto）** | LibreOffice、telegram、rust/gcc/clang 等工具链、系统装配——版本由 loong-master 分支决定 | 检出分支 HEAD 变化 | 每日发布任务跟随分支 HEAD 构建，变更自然进缓存（无需改配方） |
| **对照（risk=info）** | LibreOffice 上游稳定版、telegram 上游 release、caelestia-dots | 只记录 | 供决定"要不要催 nixpkgs 分支 / 重建" |

"自动更新"的真实含义：对 nixpkgs 提供的包是**全自动**（每日跟随分支）；对我们自己钉版本的包是**检出 + 告警 + 半自动放行**。
这样写是因为工具链类包的龙芯补丁适配需要人判断，自动构建成功不代表能用（Human 的纠正）。

## 14.3 配置与脚本（nixos/cache-node/）

- `nvchecker.toml`：源清单，每项带 `risk = "manual" | "auto" | "info"`。7 个源：liblol、la_ow_syscall、kernel-stable
  （kernel.org `releases.json` 正则）、nixpkgs-loong（loongson-community/nixpkgs `loong-master`）、libreoffice-stable、telegram-desktop、caelestia-dots。
- `check-updates.sh`：`nvchecker -c nvchecker.toml -p nvchecker-old.json --new-version nvchecker-new.json` → 用 python 汇总成
  `/srv/loongarch64nix-cache/status/updates.json`（有变化的包）与 `status.json`（checked_at / versions / risk / changes / 日志尾），
  然后把记录文件推进到新版本。
- `modules/cache-node.nix`：`loongarch64nix-check-updates.service` + `.timer`（每日 02:30，Persistent），脚本里把 status/ rsync 到
  分发服务器 `/srv/http/status/`（告警路径：落地页读 status.json；失败看 `journalctl -u loongarch64nix-check-updates`）。
  `loongarch64nix-publish.service` 排在它之后（`after`）。
- `publish-kernel-demo.sh`：半自动放行后的发布脚本（构建 → 签名入缓存 → rsync）。

## 14.4 端到端用例：内核 7.3.6 → 7.3.7（2026-12-02）

1. **检出**：kernel.org `releases.json` stable = 7.3.7；loong-master 的 nixpkgs 仍钉 7.3.6（来自自动生成的 `kernels-org.json`，有滞后）。
2. **配方更新**（`nixos/packages/linux-kernel-org/default.nix`）：用 `argsOverride` 把 mainline.nix 的 `version` / `modDirVersion` / `src`
   换成 7.3.7，源码哈希取自 kernel.org 的 GPG 签名清单 `sha256sums.asc`（并与 `nix-prefetch-url` 下载结果交叉核对一致）。
3. **补丁适用性**：`nix eval .#linux-kernel-org.patches` = 3 个（bridge-stp-helper / request-key-helper / randstruct-seed），
   与 nixpkgs 7.3.6 完全相同——我们的补丁集来自 nixpkgs 的 7.3 分支表达式，`argsOverride` 只换版本与源码；"适配测试"就是构建本身。
   注意：属性名不能带点（`linux-7.3` 会被 nix 当成嵌套路径），所以输出叫 `linux-kernel-org` / `linuxPackages-kernel-org`。
4. **构建**（笔记本，tmux `kbuild`，`--cores 4`）：见 14.6 的结果记录。
5. **签名 → 推送 → 分发**：`publish-kernel-demo.sh`（与 docs/13 §13.2 同一条管线）。
6. **客户端命中**：台式机用 substituter 把内核包拉进一次性 store（见 14.6）。

一个坑（记录）：第一次把 tar 解到仓库根而不是 `nixos/`，eval 报"不提供属性"——改文件前先核对落点。

## 14.5 运行手册

```sh
# 笔记本：手动巡检一次
systemctl start loongarch64nix-check-updates; cat /srv/loongarch64nix-cache/status/updates.json
# 放行一个 manual 包（以内核为例）：改 packages/linux-kernel-org/default.nix 的 version 与 sha256 →
nix build .#linux-kernel-org --cores 4 && bash cache-node/publish-kernel-demo.sh
# 台式机验证命中
nix copy --from https://loongarch64nix.homebrewloongarch64.site/cache --to 'local?root=/tmp/kt' --option trusted-public-keys loongarch64nix-cache-1:… /nix/store/<hash>-linux-7.3.7
```

## 14.6 结果记录（2026-12-02）

| 环节 | 结果 |
|---|---|
| 检出 | kernel.org stable = 7.3.7（nixpkgs 钉 7.3.6） |
| 配方更新 | `packages/linux-kernel-org/default.nix`：argsOverride 换 version/modDirVersion/src；哈希与 kernel.org `sha256sums.asc` 交叉核对一致 |
| 补丁适用性 | 3 个 nixpkgs 补丁（bridge-stp-helper / request-key-helper / randstruct-seed）与 7.3.6 完全相同，构建通过即适用 |
| 构建（笔记本，--cores 4） | **BUILD_EXIT=0，3 小时 07 分**（00:01–03:08 UTC）；`/nix/store/srl69xwi…-linux-7.3.7`（out 33M：vmlinuz.efi/dtbs/System.map）、`jk2js8xj…-modules`（139M，6150 个 .ko.xz，含 rtw89）、`nbz1n4hd…-dev`、`hnir2vvy…-linux-config-7.3.7` |
| 签名 | `nix copy --to file://…?secret-key=…` SIGN_EXIT=0（out 的 NAR 25M；modules NAR 122M；narinfo 带 `loongarch64nix-cache-1` 签名）。**教训**：内核是多输出派生，只 copy `out` 不会带上 modules/dev，必须显式列出（脚本已改） |
| 推送 / 分发 | rsync 到 VPS SYNC_EXIT=0（modules 2 分钟，入站约 1 MB/s）；HTTPS：narinfo 200、NAR 200（content-length 25 635 656） |
| **客户端命中** | 台式机 `nix copy --from https://loongarch64nix.homebrewloongarch64.site/cache --to 'local?root=/tmp/kt' --option trusted-public-keys loongarch64nix-cache-1:… <out> <modules>` → **COPY_EXIT=0**，一次性 store 里落 2 条路径 180M：vmlinuz.efi 1 个、.ko.xz 6150 个（含 rtw89 24 个），签名校验通过 |

说明：这是"分发命中"验证——台式机**没有**切换到 7.3.7（系统仍用 nixpkgs 的 7.3.6）。要把 7.3.7 装进系统，需在 NixOS 配置里
`boot.kernelPackages = pkgs.linuxPackagesFor (pkgs.callPackage ./packages/linux-kernel-org { })` 并重启验证——属高风险包类的人工放行，
留给 nixpkgs 分支跟上 7.3.7（首选）或 Human 指定需要时再做。

**首批全量同步也在本轮完成**：#58 的 6.5 GB（1883 narinfo）于 11:10 同步到 VPS（rsync 98%→100%，xfr#1826），VPS 现有 1884 narinfo / 1862 NAR，盘用 17%。

### 14.7 定时与告警

- `loongarch64nix-check-updates.timer` 每日 02:30（Persistent）→ nvchecker → status.json → rsync 到 VPS `/srv/http/status/`；
  `loongarch64nix-publish.timer` 每日（排在巡检之后）跟随 nixpkgs 分支构建发布；失败告警：`journalctl -u loongarch64nix-check-updates`、
  落地页读取 `status.json` 的 `changes` 与 `log_tail`。
- 本卡的上游决策：管线是内部工具，不涉及上游 issue/PR；内核 7.3.7 配方等 nixpkgs loong-master 跟进后即可删除 `linux-kernel-org`
  （它只在分支滞后时才有价值）。
