# 20. 即时更新管线：自定义产物自动发布 + 台式机零本地编译

> 读者：要把一个刚构建好的自定义产物（chromium、内核、electron/DSH 等）发布出去、让台式机直接拉二进制的人。
> 状态（2026-12-10 14:25，白砚返工后修订）：**工具与流程已落地并全链路实测**——publish-artifact.sh 在
> 笔记本真机上对 chromium 双输出完成幂等发布（双腿 + 公网 narinfo 验证全过，23 秒）；verify-pull.sh 改为
> 双模式（默认带钥进隔离 store，任何用户可用；`--system-config` 进 daemon store 验收机器配置），
> 日常普通用户双侧实测通过；台式机 nix.conf 双源固化已入库，待随台式机内核 switch 一起部署
> （原因见 §20.4）。

## 20.1 目标与范围

Human 指令（2026-12-10）：「我们的成果以后要即时更新、编译构建二进制打包发送到分发服务器。
这样以后我的台式机就尽可能不本地编译了，更新速度也能快。」

本卡把**自定义产物**（不走 unstable 队列的仓库/专项构建：chromium、内核 7.3.8 变体、electron、
deepseek-harness-desktop 等）纳入「构建 → 签名 → 发布 → 客户端拉取」链路：

| 管线 | 管什么 | 入口 |
|---|---|---|
| stable 每日发布（docs/13） | 台式机 heavy + 笔记本两套**系统闭包** | `nixos/cache-node/publish.sh`（定时器） |
| unstable 队列（docs/15） | nixpkgs loong-master 的**普通包**（queue.jsonl 驱动） | `nixos/unstable-build/run.py`（定时器） |
| **自定义产物发布（本文）** | chromium / 内核变体 / electron / DSH 等**专项构建产物** | `nixos/cache-node/publish-artifact.sh`（手动/专项卡收尾调用） |

为什么自定义产物不进 queue.jsonl：队列项按 `pkgs.<名>` 或单条 `expr` 求值，而自定义产物是独立 flake /
专项配方（`nixos/packages/chromium/`、`packages/linux-kernel-org` 等）构建出的 store 路径，
构建入口各不相同（数小时～两天的长构建，由专项卡驱动）。统一收敛在**发布**这一步：产物一旦进了
nix store，发布与客户端验证是同一套动作。

目前夜间队列里只有 nixpkgs 普通包（2026-12-11 实测 78 个，以 `queue.jsonl` 为准），**DSH 桌面包不在
其中**——它每次改动后要按本节管线手工构建并发布，操作做法见 `nixos/scripts/dsh-desktop/README.md`。

## 20.2 工具

### publish-artifact.sh（构建机上运行，通用发布）

```sh
# 一条命令：签名 → 写缓存 → rsync VPS → 公网 narinfo 逐路径验证
nixos/cache-node/publish-artifact.sh --cache both /nix/store/<hash>-<产物名> [更多路径...]
# 或从文件读清单（一行一路径）
publish-artifact.sh --cache both --paths-file /root/paths.txt
# 演练（不签名不同步，只校验与打印计划）
publish-artifact.sh --cache both --dry-run <路径...>
```

- `--cache stable|unstable|both`（默认 both，先 stable 后 unstable——chromium 先例，线程 seq 296–300）：
  stable 腿 → `/srv/loongarch64nix-cache`（密钥 `loongarch64nix-cache-1`）→ VPS `/srv/http/cache/`；
  unstable 腿 → `/srv/loongarch64nix-cache-unstable`（密钥 `loongarch64nix-unstable-cache-1`）→ VPS `/srv/http/cache-unstable/`。
- **签名即闭包**：`nix copy --to file://…?compression=zstd&compression-level=5&secret-key=…` 把给定路径的
  完整运行时闭包一起签名写入（客户端不会缺依赖）。
- **多输出防呆**：`nix copy` 只带给定路径的运行时引用；内核这类包的 `modules`/`dev` 等非运行时输出
  **必须显式逐个列出**（`publish-kernel-demo.sh` 的教训），脚本头部注释与本文 §20.6 都写明。
- **配额闸门**：unstable 腿签名后、同步前检查缓存总量，超 20 GiB 拒绝发布（`UNSTABLE_FORCE=1` 可越过，
  与 unstable-build/publish.sh 同一纪律）。
- **公网验证**：同步后对每个顶层路径 `curl <缓存URL>/<hash>.narinfo`，必须 HTTP 200 且 `Sig:` 行的
  密钥名等于该缓存的密钥名（narinfo 签名格式是 `Sig: <密钥名>:<base64>`，冒号分隔——本卡初版脚本
  曾把冒号当成点号导致验证全挂，夹具抓到后修正）。
- **失败告警**：任一脚失败时自动调用 `unstable-build/notify-failure.sh --stage publish`（存在才调；
  台账进 `/srv/unstable-build/failures.jsonl` 并随状态页发布，链路复用）。
- `--bw` 默认 450 KB/s（VPS 入站实测 ~0.4–0.5 MB/s，docs/13 §13.4）；chromium 级产物（192 MB nar）
  上传约 7–10 分钟，属正常。
- 路径/密钥/URL/配额全部可用环境变量覆盖（`STABLE_CACHE`/`UNSTABLE_KEY`/…），夹具测试与未来的
  多机构建都靠它；`STORE_PREFIX` 仅为夹具存在，真实运行勿改。

### verify-pull.sh（客户端上运行，验证「发布 → 命中 → 可拉取」）

```sh
# 查询级验证（narinfo 200 + 签名行 + nix path-info 命中，双缓存各查一遍）
nixos/cache-node/verify-pull.sh --cache both /nix/store/<hash>-<产物名>
# 拉取级验证（默认模式：显式带两套项目公钥，拉进隔离 store /tmp/verify-pull-store，不装进系统）
verify-pull.sh --cache both --pull <路径>
# 固化验收模式：不传任何额外选项、拉进 daemon store——验证「这台机器的 nix.conf 本身就够用」
verify-pull.sh --cache both --pull --system-config <路径>
```

两种 `--pull` 模式的差别（白砚验收时纠正的重要事实，2026-12-10）：

- **默认（显式带钥）模式拉进隔离 store**（`local?root=$VERIFY_PULL_ROOT`，默认 `/tmp/verify-pull-store`），
  不经 nix-daemon，**任何用户都能跑**（含非 trusted user 的日常账号）；它验证的是「产物可拉取 + 签名正确 +
  内容完整」，不装进系统——隔离 store 可整目录删除。
- **`--system-config` 拉进 daemon store**，用的就是机器当前 nix.conf（不传额外选项）。注意台式机
  `trusted-users = root`：daemon 会**忽略**非 trusted user 在命令行传的 `--option trusted-public-keys`，
  所以在 §20.3 的固化部署完成前，普通用户（日常账号，uid=1000）用 `--system-config` 拉 unstable 产物会被拒
  （`lacks a signature by a trusted key`）——这是预期信号，脚本会给出明确提示；固化部署后普通用户
  在 daemon store 也能直接拉（系统配置里的 substituter/公钥对所有用户生效）。

## 20.3 台式机 nix.conf 双源固化（本卡第 4 项）

改动在 `nixos/modules/nix.nix`（台式机与笔记本共用模块），`extra-substituters` 与
`extra-trusted-public-keys` 各追加 unstable 源一项：

```nix
"https://loongarch64nix.homebrewloongarch64.site/cache-unstable"   # substituter
"loongarch64nix-unstable-cache-1:wzKt23uxvFjCmuJZ+6FiH35iMsEd5BCZOGUYybheX2U="  # 公钥
```

安全性：客户端 `require-sigs = true`，substitution 只按 store 路径哈希命中；unstable 缓存里是
loong-master rev 的构建（与台式机锁定的 nixpkgs rev 不同 → 路径不同 → 不会意外替换 stable 内容），
多一个 substituter 只会减少本地编译。unstable 密钥独立于 stable，可单独吊销（docs/15 §15.5 的隔离设计）。

## 20.4 部署时机（为什么不立即 switch）

- 台式机的 `nix-daemon.service` 带 `X-Restart-Triggers`（实测），nix.conf 一变，`nixos-rebuild switch`
  会重启 nix-daemon。
- 2026-12-10 当天台式机正在跑内核 full-LTO 构建与 dsh cargo 构建（且 12:52 已被桌面会话重启杀过一次，
  docs/19 §19.4）；本卡**不在构建中途抢跑**。
- 落地路径：本卡改动随仓库提交进入 GitHub → 台式机部署源 `/root/nixos-git` 拉新 → 搭计划内的
  `nixos-rebuild boot`（docs/19 §19.5）一起生效。
- 部署后验收（在台式机上，**以日常普通用户身份**跑——trusted-users 只有 root，普通用户通过
  才是固化真正生效）：`verify-pull.sh --cache both --pull --system-config <任一不在本地的 unstable 路径>`
  必须全过（固化前的失败对照见 §20.5）。

## 20.5 实测记录（2026-12-10，台式机 192.168.50.14）

夹具测试（Orion-O6 宿主，stub nix/rsync/curl，不触网；含用**真实** notify-failure.sh 的告警钩子集成）：
**26/26 通过**——参数校验 4 项、dry-run 不触副作用、双腿的缓存目录/密钥/rsync 目标/narinfo URL/hash 提取、
签名行核对、20G 配额闸门（拒绝 rc=13 + 告警台账写入 + `UNSTABLE_FORCE=1` 越过）、签名行错误拒绝 rc=14、
verify-pull 双模式（默认带钥进隔离 store / `--system-config` 进 daemon store 且不带选项）/ 双 404 拒绝。

chromium（`k02vl0k5…-chromium-unwrapped-158.0.8127.107`，台式机实测，root 身份 2026-12-10；2026-12-13 补普通用户实测：不带 `--no-sandbox` 启动即非法指令崩溃，带 `--no-sandbox` 可运行（headless dump-dom exit 0）——沙箱问题待解、未启用，详见 docs/18 §18.9）：

```
[stable]   narinfo HTTP 200，签名 loongarch64nix-cache-1 ✓ / path-info 命中 ✓ / 拉取 + verify ✓
[unstable] narinfo HTTP 200，签名 loongarch64nix-unstable-cache-1 ✓ / path-info 命中 ✓ / 拉取 + verify ✓
VERIFY-PULL OK（1 个路径，目标=both，pull=1）
```

telegram-desktop 7.4.7（`y64ji56v…`，只发布了 unstable 源；本地事先确认**不在**台式机 store；**root 身份**）：

```
# --system-config（= 台式机当前 nix.conf，固化前）：
[unstable] narinfo HTTP 200 ✓ / path-info 命中 ✓ / nix copy --from 失败（unstable 公钥未授信）→ FAIL
# 显式带 unstable 公钥（当时为 daemon store 直拉）：
[unstable] 拉取 + nix store verify ✓ —— 41.7 秒拉完（安装体积 393M），VERIFY-PULL OK
```

普通用户对照（白砚退回后补测，2026-12-10 14:20，台式机，**日常普通用户（非 trusted user）身份**，
目标路径 `0vzmwwnd…-gexiv2-0.14.6` 只在 unstable 源、daemon store 事先无此路径）：

```
# 默认带钥 --pull（隔离 store）：21.3 秒拉完闭包（99M）+ verify ✓ → VERIFY-PULL OK
# --system-config --pull（daemon store）：nix copy 被拒并给出明确提示 → VERIFY-PULL FAIL（预期，固化前）
```

**固化部署后复测（登记项 C，2026-12-11 01:35 闭环）**：nix.nix 双源配置随内核/桌面切换在 12-10 晚
部署生效（台式机 `/etc/nix/nix.conf` 实测已含 cache-unstable substituter 与 unstable 公钥）。同一
日常普通用户、同一路径、daemon store 事先仍无此路径：

```
# --system-config --pull --cache unstable（机器当前 nix.conf，零 CLI 覆盖）：
[unstable] narinfo HTTP 200 ✓ / path-info 命中 ✓ / 拉取（daemon store）+ nix store verify ✓ → VERIFY-PULL OK
```

即：固化部署后**普通用户在 daemon store 直接拉取 unstable 产物**已实测通过——「零本地编译」链路全通。

这组对照就是「零本地编译」现状的完整事实：产物本身任何用户都能验证可拉（隔离 store 模式）；
**装进系统**（daemon store）在固化部署前只有 root 能做，固化部署后普通用户也直接命中。

发布侧真机端到端（笔记本 192.168.50.244，2026-12-10 14:01 CST）：对已发布的 chromium 双输出做
**幂等重发布**（产物已在两套缓存，`nix copy`/`rsync` 均为无操作增量，只重新走一遍真实链路）：

```
publish-artifact.sh --cache both <chromium-unwrapped> <chromium-unwrapped-sandbox>
[stable]   签名写入 → rsync VPS → k02vl0k5….narinfo HTTP 200 签名 ✓ / ydq4zh0r….narinfo HTTP 200 签名 ✓（2426 narinfo）
[unstable] 容量 3003 MiB / 20480 MiB → rsync VPS → 两个 narinfo HTTP 200 签名 ✓（776 narinfo）
全部完成：目标=both，2 个顶层路径已发布并验证    PUBART_RC=0（23 秒）
```

与原始脚本 `/root/ch82-publish.sh` 的模式对照（2026-12-10 读原文核对）：核心动作完全一致
（`nix copy --to file://…?compression=zstd&compression-level=5&secret-key=…` → `rsync -aW --partial`），
本脚本在其上加了 `--cache` 选择、限速可调（原脚本 stable 腿不限速、unstable 450；本脚本默认两腿 450，
`--bw` 可改）、发布后公网 narinfo 逐路径验证、20G 配额闸门的独立退出码（13）、失败告警钩子、dry-run
与参数校验。

## 20.6 即时更新标准流程（新产物 → 台式机可拉取）

1. **构建**（专项卡驱动）：chromium `nix build .#chromiumLoong`（docs/18）；内核 `nix build .#linux-kernel-org`
   （docs/19）；DSH/electron（青岚）。
2. **发布**（构建机上，需签名私钥）：`publish-artifact.sh --cache both <产物顶层路径…>`
   ——多输出包把 `modules`/`dev` 等输出全部列出。
3. **客户端验证**（台式机）：`verify-pull.sh --cache both --pull <路径>`；固化后用 `--system-config` 再验一遍。
4. **要用进系统**（声明式，不是临时 nix profile）：把包/路径纳入仓库配置（如 `modules/desktop/heavy-apps.nix`、
   内核模块）→ 仓库提交 → 台式机 `nixos-rebuild`——这样下次系统更新也走同一套缓存。

## 20.7 限制与已知事项

- **签名私钥只在笔记本**（`/etc/nix/loongarch64nix.secret` 与 `…-unstable.secret`，0600；docs/13 §13.1）。
  笔记本 192.168.50.244 曾在 2026-12-10 10:50–13:59 离线（Wi-Fi 接入不稳），期间新产物无法签名发布；
  已恢复。若再次离线且产物紧急，选项：① 等笔记本恢复后发布（产物可先 `nix copy` 过去）；② Human 批准
  把私钥复制到台式机（改变密钥安全态势，需 Human 拍板，本文不擅自做）。
- VPS 入站带宽 ~0.4–0.5 MB/s：大产物上传以十分钟计（chromium 192 MB nar 实测约 7–10 分钟）；脚本发布后
  立即做的公网验证若撞上大文件仍在途中，会报 HTTP 非 200——稍等重跑同一命令即可（幂等，已发布的不会重传）。
- unstable 缓存配额 20 GiB + 7 天保留（retention.py），超量发布会被配额闸门拒绝。
- 台式机每日 `nix.gc --delete-older-than 7d`：验证拉取的临时路径（如本节的 telegram 7.4.7）不引用不保留，
  会被自然回收。
- 台式机部署源是 `/root/nixos-git`（GitHub 克隆 + 身份回填），`/root/nixos` 是旧副本不能当部署源
  （docs/19 §19.5）——本卡的 nix.nix 固化要经 GitHub 提交进入 `/root/nixos-git` 才会被台式机的部署带上；
  **因此仓库提交必须发生在台式机 switch 之前**（白砚验收提醒，2026-12-10）。
- 台式机 `trusted-users = root`：daemon 忽略非 trusted user 的 CLI 公钥覆盖（§20.2）——「谁能拉、
  用什么模式拉」以该节为准。

## 20.8 手工产物台账与保留标记（2026-12-11）

- **台账**：`publish-artifact.sh` 每次完整成功发布后往 `/srv/unstable-build/manual.jsonl` 追加一条
  `{ts, batch:"manual", caches, paths, versions, bytes, keep_until}`（dry-run/失败不写；`--keep-until YYYY-MM-DD`
  给临时产物设到期日，默认 never=长期保留；`--version` 可覆盖自动解析的版本号）。
- **演练**（只列不删）：笔记本上 `python3 retention.py --report`——列出全部顶层产物（夜间波次+手工）的
  来源/占用/发布时间/判定（保留期内/可回收/被引用保留/手工·长期保留/手工·已到期可议）。
- **本卡不开启手工产物的删除**：手工产物默认一律保留；是否回收、何时回收，由主理人看完演练报告后另派。
- **已完成判定认表达式**：run.py 的构建记录带 `expr_hash`（队列项自定义 expr 的哈希）；同版本号下
  expr 变了会重建、没变仍跳过；无 expr_hash 的老记录对带 expr 的队列项判未完成（无法证明表达式未变，
  当前 rev 的老记录已在部署时用「输出路径与当前 expr 求值一致」核验后补记哈希，不冤枉重建）。

## 20.9 发布后拉不到新包怎么办（2026-12-11）

一句话：先别慌着重试——这是 Nix 把「查不到」在本地记了一小时（负缓存），不是网络或签名坏了。

- **现象**：发布后一段时间内首次拉取提示「路径无效」，重试无效，约一小时后自愈（默认负缓存 1 小时）。
- **怎么办**：确认没有 nix 进程在跑 → 删掉 `~/.cache/nix/binary-cache-v8.sqlite` → 再试。
- **本项目的长期处理**：机器配置 `narinfo-cache-negative-ttl = 60`（**已入库，生效以各机器切换为准**——
  笔记本由主理人安排、台式机搭下一次计划内切换；外部用户机器仍是默认 1 小时）；发布脚本统一
  「先数据（nar/）后索引（narinfo）」——消除「拿到索引却拉不到数据」；代价是新产物索引要等数据传完
  （大包数十分钟），**请以发布脚本末尾的「narinfo HTTP 200 + 签名」为完成标志再拉**。细节见
  docs/13-binary-cache.md §13.10。
- 用 verify-pull.sh 验证时若 narinfo 404，脚本会直接把这条处理办法打印出来。
