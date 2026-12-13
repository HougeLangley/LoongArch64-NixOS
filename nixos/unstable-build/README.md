# unstable 批构管线

`docs/15-unstable.md` §15.6 设计的落地实现：在龙芯笔记本上批量构建、签名、发布 NixOS-Unstable 包的
独立源。与 stable 源完全隔离（独立目录 / 独立签名键 / 独立 URL），不混用。

## 文件

| 文件 | 作用 |
|---|---|
| `queue.jsonl` | 待构建队列，一行一个 JSON：`{"pkg":"hello","wave":"W0","order":1}`（W0 八包 + W1 六包） |
| `queue-heavy.jsonl` | 重包队列（同格式）：4 小时级大包单独排段（当前仅 telegram-desktop；新增 4 小时级包由主理人在此文件加入），由重包实例每周日 19:00 用独立状态目录构建（跳过发布、保留用自己的台账） |

> **队列顺序须知（2026-12-12）**：运行器（run.py）按队列文件的**行序**处理条目；`order` 字段只是元数据
> （供人阅读与报表），**不参与排序**。因此两份队列文件都必须保持按 order 排列：新增条目一律追加到
> 文件末尾（order 取当前最大值 +1），不要在文件中间乱序插入——打乱行序会静默改变构建顺序。
> 该约束由 test-run.py 的 T6/T7 用例守门（真实文件单调性 + 故意打乱的夹具必须被判失败）。
| `run.py` | 构建驱动：断点续跑（同 pkg+rev 已有 ok 且输出仍在 store 就跳过）、**每包构建成功后立刻签名写入独立缓存（增量化）**、state.jsonl 台账、progress.md/status.json、flock 单实例、失败计数与 `--retry` |
| `publish.sh` | **只做 rsync 增量 + 状态页**（签名由 run.py 负责；每段 rsync 带有限次重试与指数退避，数据/索引步耗尽则留下「已构建已签名、未分发」事实日志并按退出码 3 中止=分发失败；状态页四文件同步失败只发说明性告警 `publish-status`「包已分发，仅状态页未更新」，不影响发布成功）：本地独立缓存 → VPS `/srv/http/cache-unstable/`，状态页 → VPS `/srv/http/status/unstable-build.{md,json}` 等 |
| `timers.expected` | 构建机上 loongarch64nix* 定时器的权威清单（名称、触发规则、用途）；预检 I 段只读比对实况，多出/缺失/规则不符都会报出 |
| `segment-stats.py` | 夜间管线段统计（只读）：按段时长/尝试/剩余、每段耗时 Top N、**同一 rev 下 ok 两次及以上的包**（白编分钟合计）、按日汇总；坏行跳过计数。标准库，`--json` 可选；`--rev` 可给完整 40 位或 ≥6 位前缀（修 GC 根后用于核对同 rev 重复包应为 0） |
| `build-window.sh` | Chromium 重编窗口开/跑/查/收脚本（2026-12-13 加）：open 前置核对+暂停 5 支定时器+写 /run 恢复单元与兜底+克隆检出；start 起构建单元；status 只读查看；close 幂等收窗。全部支持 --dry-run。测试见 test-build-window.sh；手册见 docs/18 §18.10.1 |
| `retention.py` | 7 天保留清理：删超过 N 天的 ok 构建输出，但保留仍被其余 narinfo 引用的依赖；可选 `--rsync` 让 VPS 一致（带 narinfo 数量门槛）。`--report` 演练报告：列出全部顶层产物（夜间波次 + manual.jsonl 手工发布）的来源/占用/判定，**只列不删**；手工产物默认长期保留（`keep_until` 到期才标「可议回收」，删除需主理人另派） |
| `nixos/modules/unstable-build.nix`（仓库） | 定时器接线：`loongarch64nix-unstable-build.timer` 每日 01:00（随机延迟 ≤15m），服务串行执行「构建」；另有重包段 `loongarch64nix-unstable-build-heavy.timer` 每周日 19:00（独立状态目录 /srv/unstable-build-heavy，跳过发布、保留用自己的台账）。**段末发布与保留清理自 2026-12-13 起由独立单元 `loongarch64nix-unstable-publish-segment.service` 执行**（段脚本写 publish-request.flag 后 `systemctl start --no-block` 触发；该单元无定时器、上界 6h、幂等标记门+队列完结复核、运行中再次触发由 systemd 排队合并不并发；关闭 5 支窗口定时器不影响它，构建机重启后无需重建——它是配置里的常规单元） |
| `classify_eval.py` | 全量评估分类：把 `nix-eval-jobs` 的 JSONL 归类为 A/B/E/D + 错误细类；`--input eval/meta.jsonl [--tsv …]` |
| `check-weekly-readiness.sh` | 周六 20:00 只读巡检台式机周更就绪（临时副本查闭包完整性＋发布作业状态），不就绪发「[台式机周更未就绪]」说明性告警 |
| `notify-failure.sh` | 失败告警：写 `failures.jsonl/md` + journal + 可选 webhook；按 stage/退出码分类——`build`=构建失败，`publish` 且退出码 3=**段末分发失败**（构建已完成、已签名、仅未分发），发布前检查失败单独文案，`publish-status`=状态页未更新（包已分发，无需紧急处理）；构建/发布/保留失败统一入口 |
| `RUNBOOK.md` | 失败处理标准流程：发现→诊断→修复→switch→定向重跑→验证→发布 + 常见错误速查 |
| `rollback.sh` | 回退预案：`--batch <name> [--dry-run] [--yes] [--sync]`，按 batch 撤销发布；引用保护（References 归一为裸哈希）+ VPS 删除安全门槛。注意：回退后 `run.py` 仍视为已完成（看 store 路径），需 `--retry`（或 `--retry-permanent`）重新构建签名 |
| `test-retention.py` | retention --report 与 run.py expr_hash 完成判定的夹具测试（纯本地） |

## 手工产物台账与保留标记

`cache-node/publish-artifact.sh` 每次完整成功发布后，往 `/srv/unstable-build/manual.jsonl` 追加一条：
`{ts, batch:"manual", caches, paths, versions, bytes, keep_until}`（版本自动从 store 路径名解析，`--version` 可覆盖；
`--keep-until YYYY-MM-DD` 给临时产物设到期日，默认 never=长期保留；dry-run 与失败不写）。

```sh
# 演练：全部顶层产物的来源/占用/保留判定（只列不删）
python3 retention.py --report
```

`run.py` 的已完成判定认表达式内容：每条构建记录带 `expr_hash`（队列项自定义 expr 的 sha256 前 16 位；
默认项为 None，其表达式恒为 `pkgs.<pkg>`）。同版本号下 expr 变了会重建，没变仍跳过；无 expr_hash 的老记录
对带 expr 的队列项一律判未完成（无法证明表达式未变）。测试：`python3 test-retention.py`。
| `rev-check.sh` | rev 自动跟随：查 GitHub loong-master head → 校验 40 hex → 原子写 `/etc/nix/loongarch64nix-unstable-rev`（0600）+ `rev.json`；失败保持旧值 |
| `rev-resolve.sh` | 打印生效 rev（合法文件值，否则钉死 `0ff1aae…` 回退） |
| `test-rev.sh` | rev 单测（7 情形 / 10 断言，纯本地夹具） |
| `README.md` | 本文件 |

运行时目录在笔记本 `/srv/unstable-build/`（脚本从仓库同步过去执行），台账与日志也在那里：
`state.jsonl`、`logs/<pkg>-<rev8>.log`、`progress.md`、`status.json`、`lock`。

## 用法

```sh
# 构建（rev 用 loong-master 的显式提交，不跟分支；每包成功后自动签名）
python3 run.py --rev 0ff1aae797fc469769d26895ac2a393ba5a01e17

# 只预览不构建（记录 status=dry，不影响断点续跑判断；测试时加 UNSTABLE_NO_SIGN=1 避免写生产缓存）
python3 run.py --rev <rev> --dry-run

# 失败重试
python3 run.py --rev <rev> --retry

# 增量发布（rsync + 状态页）
./publish.sh

# 7 天保留（先 dry-run 看会删什么）
python3 retention.py --days 7 --dry-run
python3 retention.py --days 7 --rsync     # 删除旧路径并同步 VPS（带安全门槛）
```

单实例：`flock /srv/unstable-build/lock`；重复启动会直接退出。
`UNSTABLE_NO_SIGN=1` 关闭签名（隔离测试用）；`UNSTABLE_BASE` / `UNSTABLE_CACHE` / `UNSTABLE_KEY` /
`UNSTABLE_VPS` 可覆盖路径。

## 配置

- 构建平台：`loongarch64-linux`；nixpkgs：`github:loongson-community/nixpkgs/<rev>`
  （上游 unstable 在龙芯没有二进制缓存，用 loong-master 可复用 Nix4Loong 缓存）。
- substituters：cache.nixos.org / cache.nix4loong.cn / nju 镜像 / 我们的 stable 源；
  unstable 源自身不作为构建输入（避免循环）。
- 签名键：`loongarch64nix-unstable-cache-1`
  - 私钥 `/etc/nix/loongarch64nix-unstable.secret`（0600，只在笔记本）
  - 公钥 `loongarch64nix-unstable-cache-1:wzKt23uxvFjCmuJZ+6FiH35iMsEd5BCZOGUYybheX2U=`
- 缓存目录：笔记本 `/srv/loongarch64nix-cache-unstable` → VPS `/srv/http/cache-unstable/`
  → `https://loongarch64nix.homebrewloongarch64.site/cache-unstable`
- 调度：每日 01:00（随机延迟 ≤15 分钟，与 stable 每日发布错开）；保留最近 7 天（PMO 2026-12-03 决策）。

## VPS（nginx）

在 `/etc/nginx/sites-available/loongarch64nix.conf` 的 stable `location /cache/` 之后加：

```nginx
location /cache-unstable/ {
    alias /srv/http/cache-unstable/;
    autoindex off;
    add_header Cache-Control "public, max-age=3600" always;
}
```

改动流程：备份原配置 → 插入 → `nginx -t` → `systemctl reload nginx` → 验证 stable `/cache/` 仍 200。
回滚：恢复备份并 reload。

## 执行记录

- **M1（2026-12-03）**：W0 八包 8/8（合计 3m11s），101 narinfo / 154 MB，VPS 独立通道 200，
  台式机客户端 COPY_EXIT=0。详见 `docs/15-unstable.md` §15.12。
- **W1（2026-12-03）**：python3 / nodejs / go / rustc / cmake / neovim 六包构建成功并签名入
  独立缓存；publish 改为增量 rsync；retention.py 与定时器模块落地。详见 `docs/15-unstable.md` §15.13。
- **W2（2026-12-03）**：ffmpeg / mpv（关 youtubeSupport）/ gimp（27 派生真编）/ qemu / firefox /
  telegram-desktop 六包构建成功并签名；telegram 首跑因 tlottie 时序敏感测试失败，用队列 `expr`
  局部关 `doCheck` 后重试通过（整包约 2h38m）；独立缓存 1.93GB / 628 narinfo，VPS 同步完成；
  firefox 客户端命中 COPY_EXIT=0。**注意：telegram/mpv 缓存里是 override 变体，stock 客户端会 cache miss——**
  命中所需的同款 override（tlottie 关 doCheck / mpv 关 youtubeSupport）见 `docs/15-unstable.md` §15.14.1
  末段「对客户端的含义」。
- **W3（2026-12-03）**：`nix-eval-jobs` 全量实例化分级（loong-master 0ff1aae）：顶层 28,207 条目 →
  A 候选 21,053（74.6%）/ B 2,863 / E 1,255 / D 2,167 / 其他 869；build 抽样说明 eval-OK 不保证可构建
  （A 小包 9/10；7 个 eval 层拒绝的大包 nix build 复核原因一致；唯二 eval-OK 大包探测超时未定性）；
  容量按 ~96 MB/包（偏高估计）⇒ 20G 约 100–200 包、全量约 2.0 TB 不可行。
  详见 `docs/15-unstable.md` §15.15。
- **P4（2026-12-03）**：curated 首批 50 包（batch `p4-curated1`）批量构建 → **49/50 成功签名**（仅 uv 0.13.10
  因 Rust 编译错误失败，C 类样本）；独立缓存 1.93GB/628 narinfo → **2,139,618,105 B/732 narinfo**，VPS 逐字节一致；
  发布纪律四项落地（`run.py` 的 permanent/batch + `publish.sh` 20G 配额闸门 + `rollback.sh` 回退预案 + retention 7 天），
  配额闸门/回退 dry-run（引用保护 1：less 被 bat 引用）/保留均已实测；`--retry-permanent` 单独即可强试（三种组合夹具实测）；
  rclone 客户端命中 COPY_EXIT=0。详见 `docs/15-unstable.md` §15.16。
- **首个更新周期（2026-12-03/04）**：巡检（nvchecker）唯一新版本 telegram-desktop **v7.4.7** → 本地 uplift 构建
  （2h24m，需 Rust widget helper 的 cargo vendor + 7.4.7 版 wallet-engine 补丁）→ 签名 → VPS 同步
  （2,245,163,357 B / 735 narinfo）→ **台式机**按路径拉取 COPY_EXIT=0（07:16 补测；笔记本等价验证亦成功）。
  管线新增 `run.py --only <pkg>` / `--force` 做定向更新。详见 `docs/15-unstable.md` §15.18。

## rev 自动跟随（R10，重要）

构建服务不再硬编码 `--rev`：它调用 `rev-resolve.sh` 读 `/etc/nix/loongarch64nix-unstable-rev`
（合法 40 位 hex 才用，缺失/非法回退钉死 `0ff1aae…`），并用 `nix flake metadata` 校验 rev 存在。
`loongarch64nix-unstable-rev-check.timer`（默认每日 00:30）会查 loong-master head 并更新该文件；
`/srv/unstable-build/rev.json` 记录**最新一次** bump/same/warn（历史在 journal；如需长期历史可改为追加写）。
GitHub API 用匿名调用（60 次/小时）每天 1 次足够，**不需要 token**。想临时钉住某 rev：直接改该文件
（rev-check 次日会再按 head 更新，属设计行为）。测试：`./test-rev.sh`（7 情形/10 断言）。

## 时间预算与分段接续

夜间窗口装不下全量重建时（如 rev 大 bump 之夜），run.py 支持「预算内体面收尾、后续段接着编」：

```sh
# 段 1：预算 270 分钟——超预算就不再开新包（当前在编包跑完），体面停，退出码 0
python3 run.py --rev <rev> --budget-minutes 270 --segment 1
# 段 2（接续）：已完成的包自动跳过（done_ok 含 expr_hash 判定），只编剩余的
python3 run.py --rev <rev> --budget-minutes 240 --segment 2
# 完结判定（只读，不构建不写台账；退出码 0=完结，1=未完结并列出剩余包名）
python3 run.py --rev <rev> --queue-complete
```

- 段记录写在 `$UNSTABLE_BASE/segments.jsonl`（默认 /srv/unstable-build/segments.jsonl）：
  每段一条 `{segment, rev, ts_start, ts_end, attempted, remaining}`；最后一段仍未完结会标 `alerted` 并走告警。
  `remaining` 是「队列里仍未完成的**唯一包数**」（不是尝试数）；成功构建的输出会在 `/nix/var/nix/gcroots/unstable-build`
  下建直接 GC 根（保留 30 天），避免周日 05:00 的 GC 把刚建好的输出回收、下一段把同样的包再编一遍
  （2026-12-13 第 1 段就是 59 个输出在 05:00 被回收，第 2 段重建花了 3.36 小时）。
- `--final-segment`：当天最后一段——结束时队列仍未完结则写台账并调用告警（`--stage incomplete`，剩余包清单）。
- 状态页：分段模式下 progress.md 多一行「第几段、剩余几个、下一段几点」（下一段文字由服务用
  `UNSTABLE_NEXT_SEGMENT` 环境变量传入）；不带这些参数时输出与旧版逐字一致。
- 「完结」的定义：每个队列项要么已完成（done_ok，含表达式哈希判定），要么失败已达尝试上限或属永久失败。
- **临到期不开大包**：某包上次耗时超过本段剩余预算就不在本段开工（留给下一段，不写记录不算尝试；
  无历史耗时则照常开）。只在有预算的分段模式下生效。
- **无新编不重复发布**：本段一个包都没新编、且本段开始前队列就已完结时，跳过发布与同步
  （不多跑一次到分发服务器的同步）；段前未完结（哪怕本段没新编也照常发布——发布前几段的成果）。
- **删除传播先索引后数据**：保留脚本的 `--rsync` 拆成两遍——先同步索引层（含删除，排除 nar/），
  再同步数据层（nar/）。方向与新增的「先数据后索引」相反，两种顺序各自安全。
- 测试：`python3 test-retention.py`（含预算体面停止/跨段不重复/完结判定/最后一段告警等用例）。

## 运行前预检清单（列全机器定时器与并行作业）

> 一键预检：在宿主机运行 `nixos/unstable-build/preflight.sh`（经 ssh 对构建机只读执行）生成预检报告，
> 含外部依赖可达性（GitHub、cache.nixos.org 与替换源）与「台式机周更准备情况」（下次窗口、按台式机身份+部署属性的完整性检查、上次周更结果、一行不编译提醒）与「核心设备节点」（/dev/null 等六个节点的类型、设备号与权限——关沙箱的构建曾把 /dev/null 弄成普通文件，这类底层损坏常规构建看不出来），异常时非零退出；下面的清单保留为人工兜底。周六 20:00 构建机还会自动跑一次只读的「台式机周更就绪」巡检（不就绪发说明性告警，见下节/RUNBOOK）。

> 教训：首夜运行（2026-12-12 凌晨）的预检只列了自己关心的四个新管线定时器，漏了构建机上原有的
> 每日作业——它与第 1 段并行约 236 分钟（可用内存一度降到 8–10G，所幸零失败）。下一次预检按本清单来。

**1. 列全机器定时器**（在构建机上，只读）：

```bash
systemctl list-timers --all --no-pager
```

实测（2026-12-11 21:4x 只读核对）共 12 个，与夜间时段（00:00–05:47）可能重叠的逐个标出：

| 定时器 | 触发 | 与新管线的关系 |
|---|---|---|
| nix-gc | 每日 00:00 | 并行：Nix store 垃圾回收 |
| loongarch64nix-publish | 00:00 起随机延迟 ≤30 分钟 | **并行：旧每日发布作业，一次约 5 小时**（首夜即与段 1 重叠 236 分钟的正是它） |
| loongarch64nix-unstable-rev-check | 00:30 | 新管线：版本检查 |
| loongarch64nix-unstable-build | 01:00 | 新管线：段 1 |
| loongarch64nix-check-updates | 02:30 | 并行：上游版本巡检（每日） |
| loongarch64nix-update | 每周日 18:00 | **已启用**（2026-12-12 由 04:00 改到 18:00 避开夜间窗口；定时器不补跑；部署树领先源码树则跳过并告警；重包实例在跑同样拒绝；细节见 docs/15 §15.6.6，原因与停用办法见 cache-node.nix 配置注释） |
| loongarch64nix-gc | 每周日 05:00 | 并行：管线 GC |
| loongarch64nix-check-lag | 08:30（每日） | 新增（2026-12-12）：构建机落后主线超 7 天告警 |
| loongarch64nix-unstable-build-cont1 | 07:30 | 新管线：段 2 |
| logrotate | 09:00 | 系统日志轮转 |
| loongarch64nix-unstable-build-cont2 | 13:02 | 新管线：段 3 |
| loongarch64nix-unstable-build-heavy | 周日 19:00 | 新管线：重包段（2026-12-12 加，待随切换部署；队列 queue-heavy.jsonl，独立状态目录） |
| fstrim / systemd-tmpfiles-clean | 每周一 / 每日 | 系统级，与构建无冲突 |

**2. 核对项**（可直接复制；前两条看锁是否空闲——构建锁由段单元里的 run.py 进程以 flock 独占持有，
锁文件本身永远是 0 字节，看大小没用）：

```bash
systemctl is-active loongarch64nix-unstable-build.service loongarch64nix-unstable-build-cont1.service loongarch64nix-unstable-build-cont2.service
pgrep -af 'unstable-run|run.py'                             # 有没有持锁的构建进程
df -h / /nix                                                # 磁盘余量
free -h                                                     # 可用内存
ls -l /etc/nix/loongarch64nix-unstable-webhook              # 告警接线文件在位（只看存在与权限，不回显内容）
flock -n /srv/unstable-build/lock -c 'echo 空闲' || echo 被占用   # 直接探锁（注意：空闲时会瞬间取得锁，非纯只读）
```

**原则**：发现并行作业时把它记为混杂因素，**不擅自停掉生产作业**（loongarch64nix-publish 是对外
发布，停它等于停服务）；新管线的失败处理见下节。

## 首次真实运行（2026-12-12）

三段接续结构的首次夜间运行（巡检晨报与主理人现场核对一致，无异常）：

- 版本检查：00:30:37 触发、00:30:40 结束，success；版本前移 68877f09 → b9180f0f。
- 第 1 段：01:07:39–05:47:51，success；尝试 20、成功 20、失败 0、剩余 58。
- 第 2 段：07:32:50–11:32:18，success；尝试 53、成功 53、失败 0、剩余 5。
- 第 3 段：13:02:07 触发，运行中（按预算最晚约 17:05）；队列 78 个包已成功 73、剩 5 个留给它。
- 并行的旧每日作业（loongarch64nix-publish）：00:02:28–05:03:45，success；与第 1 段重叠 236 分钟
  （与第 2、3 段重叠 0）；并行期间可用内存两次读数 11G（02:35）与 10G（03:14），旧作业结束后回到
  26G 左右。
- 内存不足记录 0；当天告警 0；例行垃圾回收（00:00:07）正常。
- 第 1 段比 270 分钟预算多约 10 分钟，是「在编包跑完」的体面收尾，不是超时被杀。

## 失败告警与处理（重要）
- 构建失败：`run.py` 每包 `status=fail` 后调用 `notify-failure.sh` → `/srv/unstable-build/failures.jsonl|md` + journal `ALERT`
  +（若配置）webhook；发布/保留/服务失败由服务脚本 `trap ERR` 走同一入口。
- 状态页：`https://loongarch64nix.homebrewloongarch64.site/status/unstable-failures.md`（`publish.sh` 同步）。
- webhook 配置：`UNSTABLE_ALERT_WEBHOOK` 或 0600 文件 `/etc/nix/loongarch64nix-unstable-webhook`（ntfy/Telegram/通用 HTTP）。
- 处理流程：见 **`nixos/unstable-build/RUNBOOK.md`**（发现→诊断→修复→switch→`--only --force` 重跑→验证→发布）。

## 队列更新（声明式，重要）

`queue.jsonl` 由 `nixos/modules/unstable-build.nix` 用 `builtins.readFile` 嵌进 Nix store；服务每次运行会用
store 里的版本**覆盖**运行时 `/srv/unstable-build/queue.jsonl`。所以「加包 / 改表达式」的正确做法是：
**改仓库 `nixos/unstable-build/queue.jsonl` → `nixos-rebuild switch`（或等每周 update 定时器）**，
2026-12-12 起队列共 79 个包：桌面包 deepseek-harness-desktop 已加入（第 79 个条目），其表达式指向构建
机上每日 00:02 自动对齐主线的源码树（`/srv/loongarch64nix-src/nixos`），因此每天按前一夜的主线构建；
切换后首个夜晚会重编一次（完成判定按表达式哈希）。该树进商店的内容只有低敏感身份字段（核查已验收）。
不要只改运行时文件（会被下次运行覆盖）。

队列项可带可选 `expr` 字段覆盖默认 `pkgs.<pkg>`，例如 mpv 关掉 youtubeSupport 以避开龙芯缺失的 deno：

```json
{"pkg":"mpv","wave":"W2","order":16,"expr":"(pkgs.mpv.override { youtubeSupport = false; })"}
```

W0 台账补记签名（白砚观察 2）：

```sh
python3 backfill_signed.py --dry-run    # 先看会补哪些
python3 backfill_signed.py              # 核对 narinfo 签名后写回（自动备份 state.jsonl）
```

## 下一步（W3 / 全量分级）

W2 六包（ffmpeg / mpv / gimp / qemu / firefox / telegram-desktop）已入队；下一步按 docs/15 §15.3.4
用 nix-eval-jobs 做全量实例化分级（28,895 包）。
