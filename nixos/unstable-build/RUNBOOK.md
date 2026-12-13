# unstable 管线失败处理 Runbook

目标：构建/发布/保留任一环节失败时，**先被主动告知，再按固定流程在最短时间内定位与修复**。
本文件是团队处理 unstable 失败的标准流程；对应 `docs/15-unstable.md` §15.19（§15.19.6–15.19.8 为告警触达增强的补充）。

## 1. 告警长什么样

> **两类要分清（2026-12-13 起）**：「构建失败」类（stage=build）表示该段构建没成功，需要
> 看构建日志；「发布失败」类（stage=publish，正文含「已构建已签名、未分发」）表示
> 构建与签名都已完成、只是同步到分发服务器没成——包已经在本地缓存，**不需要重跑
> 构建**，等链路恢复后下一次成功的发布会把缺的补上。

- 服务端：systemd 服务失败时由 `notify-failure.sh` 写失败台账并（若配置）发 webhook；
  告警内容固定包含：**阶段（build/publish/retention/service）、包名、错误首行、退出码、rev、日志路径、状态页链接**。

段末发布独立单元（2026-12-13 起）：`loongarch64nix-unstable-publish-segment.service` 在段构建结束后独立执行发布与保留清理（上界 6h，与构建窗口的 5h 无关）。**看它失败**：`journalctl -u loongarch64nix-unstable-publish-segment` + `systemctl status loongarch64nix-unstable-publish-segment`；告警 stage=publish、退出码 3 =「已构建已签名、未分发」，处理同下述发布失败流程（查分发服务器通路，下一次成功发布补上）；幂等标记在 /srv/unstable-build/publish-request.flag，重跑只需重新触发（手动 `systemctl start loongarch64nix-unstable-publish-segment`，flag 在则发布，无 flag 空退）。

阶段要分清（2026-12-13 起）：`build` 是构建失败，要查构建；`publish` 且退出码 3 是**段末分发失败**——构建和签名都完成了，只是同步到分发服务器没成，下一次成功发布会补上，别按构建失败去查；`publish` 其它退出码是发布前检查未通过（缓存为空/超配额/拒绝名单等）；`publish-status` 是**状态页未更新**——包已分发，只有 progress/status/台账文件没同步成，无需紧急处理，看分发服务器通路即可，下一次成功发布会补上。
- **超时/被信号杀掉的服务级失败**：build 服务的 `ExecStopPost` 读取 systemd 服务结果
  （`$SERVICE_RESULT`），只在 `trap ERR` 覆盖不到的结果（`timeout`/`signal` 等）时记账，例如：
  `stage=service`、`error=构建服务以 timeout 结束（trap ERR 覆盖不到，经 ExecStopPost 记账）`。
  `exit-code` 情形仍由 `trap ERR` 记账（跳过防重复）；`success` 不记。
- 台账位置（笔记本）：`/srv/unstable-build/failures.jsonl`（结构化）、`/srv/unstable-build/failures.md`（最近 20 条）。
- **触达字段**：每条记录含 `delivery`（ok=接口接受、fail=发送失败、skipped=未配置 webhook）
  与 `http`（接口返回码或 `curl_error`）。**验收标准是有人收到，不是接口返回成功**——看到
  `delivery≠ok` 时按 §6 排查。
- 状态页（公网）：
  - 构建进度：`https://loongarch64nix.homebrewloongarch64.site/status/unstable-build.md`
  - 失败台账：`https://loongarch64nix.homebrewloongarch64.site/status/unstable-failures.md`
  - 失联检查快照：`https://loongarch64nix.homebrewloongarch64.site/status/deadman.json`
- journal：`journalctl -u loongarch64nix-unstable-build.service -n 100`（每次告警同时打 `ALERT ...` 行）。

## 2. 告警通道配置（选最可靠、易维护）

优先级：**系统 journal + 状态页**（零配置、永远可用）；需要手机推送时再配 webhook：

```bash
# 方式 A：ntfy（手机/浏览器订阅）
echo 'https://ntfy.sh/<你的私有topic>' > /etc/nix/loongarch64nix-unstable-webhook
chmod 600 /etc/nix/loongarch64nix-unstable-webhook
# notify-failure.sh 会 POST JSON {text,stage,pkg,error,exit,rev,status_url}

# 方式 B：Telegram bot（把 webhook 换成 sendMessage API 的包装脚本）
#   在 /etc/nix/loongarch64nix-unstable-webhook 放置一个可执行 URL 不行——
#   改为在模块里设 services.loongarch64nix-unstable.alertWebhook = "https://api.telegram.org/bot<TOKEN>/sendMessage?chat_id=<CHAT>";
#   注意 token 不要入库；也可用一个本地转发脚本（curl 把 text 送 Telegram）。
```

未配置 webhook 时：告警仍写 journal + 台账 + 状态页（`ALERT_WEBHOOK_SKIPPED`），不会静默丢失。

**当前状态（2026-12-11 实测）**：webhook 端点已启用（ntfy 私有频道，频道名不落文档，只在两个 0600
文件里）。12-11 12:3x 触达演练一次 → `ALERT_WEBHOOK_OK http=200`、台账 `delivery=ok`、服务端读回 ok；
此前的旧端点（裸机名，三台机器均解析不到）已作废——12-04 至 12-11 上午期间真实告警从未触达过人，
这段历史与排查过程见 docs/15 §15.19.7。

## 3. 标准处理流程（发现 → 诊断 → 修复 → 验证 → 发布）

运行前先过一遍**运行前预检清单**（列全机器定时器、并行作业、锁/磁盘/内存/告警接线，每项带只读命令）：
见 `nixos/unstable-build/README.md` 的「运行前预检清单」一节。

### 3.0.1 台式机每周日更新（首次启用 2026-12-20 窗口）

- **何时发生**：每周日 00:00–08:00；错过不补跑。窗口内若笔记本当夜的发布作业还没成功，每 15 分钟
  重试缺产物探测，等到 08:00。
- **提前巡检**：每周六 20:00（±10 分钟）会自动只读查一次台式机周更就绪（闭包完整性＋发布作业状态），不就绪会有「[台式机周更未就绪]」说明性告警，写明缺什么与建议动作；分发服务器不可达时发「无法判断」，不冒充缺失。
- **怎么看结果（三条只读途径）**：① 台式机的状态记录 /var/lib/loongarch64nix-weekly-update/status
  （KEY=VALUE：state/at/commit/generation/missing_count/detail）；② 放行审计 /root/deploy/deploy.log
  里 action=weekly-switch 的行（result=OK/FAIL/ROLLBACK）；③ 宿主机预检的「G. 台式机周更准备情况」
  一段（下次窗口、完整性检查、上次结果、固定提醒）。
- **六种状态与该做什么**（state= 取值）：
  - updated——更新到 commit 所示提交与 generation 代次，正常，无需动作；
  - skipped_in_use——有人在用（活跃图形会话，或图形会话空闲不足 15 分钟），正常，按 Human 的规定跳过本周；
  - skipped_missing——分发服务器缺产物——看状态记录里的 missing_count 与预检列出的缺失清单，等下一
    次成功的发布，下周自动恢复；连续两周则查发布作业；
  - skipped_window——在窗口外被触发，正常，无需动作；
  - failed——失败，detail 写明原因；若含「已回滚」说明健康检查（running＋显示管理器＋失败单元不增）
    没过、系统已自动回到上一代——需要人看；
  - running——正在跑，别动台式机。
- **周六晚自动巡检**：构建机每周六 20:00 跑一次只读的 `loongarch64nix-weekly-readiness`（不补跑）：查目标闭包完整性（临时副本、台式机身份）与发布作业最近一次 `Result`。就绪只记日志；不就绪发 `[台式机周更未就绪]` 说明性告警（写明缺多少、周日照常跳过、建议手动跑一次发布后复查）；分发服务器不可达发 `[台式机周更无法判断]`，不冒充缺失。
- **与手工切换的关系**：手工切换仍走放行脚本；周更是唯一例外（无人值守，带审计行与健康检查）。
  不要在窗口内手工切换台式机。
- **首次启用**：2026-12-20 的窗口内由一次性引导完成；之前的周日不会自动更新。

### 3.0 运行前预检（preflight.sh，值夜前跑一遍）

- **怎么跑**：宿主机一条命令 `nixos/unstable-build/preflight.sh`（经 ssh 对构建机只读执行；目标机可用
  环境变量覆盖），约 1–2 分钟（今晚实测 65 秒）。**结论与退出码**：末行「结论：X 项需注意 / Y 项异
  常」；退出码 0＝无异常（可直接进入夜间运行），1＝有异常（先把异常项按下面处置完再运行）。
- **各段看什么**：今夜定时器与并行作业（含重包定时器；与段窗口重叠的作业会标出——段窗口按时长
  区间估算：段 1 约 01:00–06:00、段 2 约 07:30–11:30、段 3 约 13:00–17:00、heavy 周日约 19:00–24:00，
  非精确值）；锁与进程（构建锁、运行器进程）；资源（磁盘余量、可用内存、当日内存不足记录）；告警
  接线（webhook 文件在位与权限）；队列内容比对（商店队列——当前系统代次自带的队列文件——与
  /srv 运行时副本是否一致；并核对商店队列含桌面包且表达式为 packages 输出、不含 telegram）；重包
  目录与定时器（重包队列恰含 telegram、重包状态目录存在、重包定时器单列核对）；每周自动切换
  状态（update 定时器与下次触发）；外部依赖可达性（GitHub API/git 端点、cache.nixos.org 与替换源
  逐个只读探测，超时 10 秒、每端点最多 2 次；含凭证的 URL 只显示主机名）。
- **常见判读与处置**（每条一行）：
  - 发布作业「可能落入段 1 窗口」→ 记为混杂因素，不停生产作业；
  - 副本与商店文件不一致 → 预期，段单元启动时覆盖；
  - 锁被持有 → 看是哪个段在跑，不要手动清；段单元在跑时报异常属预期，等它结束再跑预检；
  - 失败单元 > 0、告警接线缺失、队列内容不符 → 先查清再运行；
  - 磁盘余量低于阈值（脚本顶部 DISK_MIN_GB 可调）→ 查占用/清理后再运行；
  - 当日内存不足记录 > 0 → 看是哪个进程，必要时缩小当夜并发；
  - webhook 文件权限不是 600 → 改权限；
  - GitHub 不可达 → 今夜各段会跳过（版本检查保持旧值、发布作业中止）；
  - cache/替换源不可达 → 需下载的包可能构建失败；不可达记为需注意、不计异常（不致非零退出），
    全部可达为 [正常]。

> 重包（telegram-desktop）走每周日 19:00 的重包实例：独立状态目录 `/srv/unstable-build-heavy`、
> 队列 `queue-heavy.jsonl`，失败排查同本流程（台账在重包目录下）。设计说明见
> [`../../docs/15-unstable.md`](../../docs/15-unstable.md) §15.6.6。
- heavy 队列的表达式快照随系统代次生成；overlay 的修复要经一次切换才生效（周日 18:00 周更，或经放行脚本的手动切换）。

1. **发现**：收到告警（journal/状态页/webhook）→ 打开失败台账确认阶段与包名。
2. **诊断**：
   ```bash
   tail -1 /srv/unstable-build/failures.jsonl            # 最新失败（stage/pkg/error/exit/log/delivery/http）
   tail -50 /srv/unstable-build/logs/<pkg>-<rev8>.log    # 该包完整构建日志
   journalctl -u loongarch64nix-unstable-build.service --since "-30min" | tail -50
   ```
   先区分失败层：eval 错误（缺依赖/平台/unfree）vs build 错误（编译/测试）vs 发布错误（rsync/配额）。
   **若记录是 `stage=service` 且错误含「以 timeout/signal 结束」**：说明服务被系统终止（超时或信号），
   不是某个包构建失败——查 journal 同时间段的「timed out / Terminating」确认，再按 §4 处理残留
   （没跑完的包用 `--only --retry` 接续，发布没跑就手动补跑）。
3. **修复**：按 `docs/15 §15.18` 的做法改 `nixos/unstable-build/queue.jsonl` 里该包的 `expr`（或补丁/版本）：
   - eval/平台类：换可用表达式、补平台 patch、或标 B 类放弃；
   - 测试类：`doCheck=false` 定向 override（如 tlottie）；
   - 外部组件缺 API：按上游 packaging 升级对应组件（如 wallet-engine 走 patches 仓 commit 的做法）；
   - 发布类：清缓存/跑 retention/调 `UNSTABLE_MAX_BYTES` 前先核实配额。
4. **部署**：`nixos-rebuild switch`（queue 由模块 readFile 嵌 store，不 switch 则 nightly 仍用旧表达式）。
5. **定向重跑**（不必等夜间）：脚本用**系统闭包里的生效副本**（`/srv` 下的旧脚本副本已全部
   清除——分两次：2026-12-11 清大部分，2026-12-12 清剩余六份与孤儿缓存；那里只留运行时记录、
   队列副本与告警台账）。生效副本从构建单元里取
   （`UNIT`/`RUNPY` 两行取出后直接用；换系统代次后路径会变，重跑前重新取一次即可）：
   ```bash
   UNIT=$(systemctl cat loongarch64nix-unstable-build.service \
          | grep -o '/nix/store/[^ ]*loongarch64nix-unstable-build-start' | head -1)
   RUNPY=$(grep -ho '/nix/store/[^ "]*run\.py' "$UNIT" | head -1)
   UNSTABLE_BASE=/srv/unstable-build python3 "$RUNPY" \
     --rev "$(cat /etc/nix/loongarch64nix-unstable-rev)" \
     --only <pkg> --force --retry --max-attempts 5
   ```
6. **验证**：新产物 `signed=true`；缓存/VPS 逐字节一致；客户端按路径拉取命中（见 §15.18.5 命令）。
7. **发布**：`./publish.sh`（配额闸门）；失败台账/状态页自动同步（`publish.sh` 会带上 `failures.md|jsonl`）。
8. **复盘**：把根因与修复写进 `docs/15` 对应章节；若是通用坑，补进本 Runbook 或个性规则。

## 4. 常见失败速查

| 错误首行关键词 | 通常根因 | 处理 |
|---|---|---|
| `not available on the requested hostPlatform` | 平台/依赖链不支持龙芯 | 换表达式/补丁，或按 §15.15 B 类处理 |
| `unfree license` | 许可门禁 | 需要 `--allow-unfree` 或策略决定，非代码问题 |
| `no chromium Rosetta Stone entry` | Chromium/Electron 架构表 | 目前无通用解，放弃或替代品 |
| `cargo was not found` / `no matching package named` | Rust 组件缺工具链/vendor | 参考 §15.18.2：fetchCargoVendor + vendored-sources |
| `hash mismatch` | 源码/vendor hash 过期 | 用 nix 报出的 `got:` 更新 hash |
| `quota` / `超出 20G 配额` | 缓存超限 | 跑 retention/清理旧批次后重发 |
| `another run active` | 上一轮未结束/锁未释放 | 确认无 run.py 进程后删除 lock 或等其结束 |
| `构建服务以 timeout/signal 结束` | 服务被系统终止 | 查 journal 确认超时/信号；`--only --retry` 接续尾部包；手动补跑 publish |

### 4.1 专项处置两则（2026-12-12 实例）

**A. 切换被放行脚本拒绝：新队列条目求值失败**

- **现象**：`deploy-gate.sh release` 被拒，日志显示新队列条目求值失败——桌面包条目的表达式属性路径
  写错（该包是 flake 的 `packages.loongarch64-linux` 下的输出，不是顶层输出）。
- **原因**：表达式类输入在合入前没有在消费它的机器上真实求值。
- **处置步骤**：① 读被拒原因；② 在构建机上用运行器的同一命令形态只读求值该表达式（必须带
  `--expr`）；③ 改队列那一行；④ 在消费它的机器上求值通过后，重新同步、重建、放行、切换。
- **预防**：表达式类输入在合入前必须在消费它的机器上真实求值。

**B. 手工切换完成后几秒，系统被自动切换覆盖回旧配置**

- **现象**：手工切换成功后几秒，代次/配置回退（当日实际发生）。
- **原因**：重新激活的每周自动切换定时器带补跑属性，旧触发时间被算作错过而立刻补跑，从滞后的
  源码树构建并切换。
- **处置步骤**：① `systemctl stop loongarch64nix-update.timer`；② 核对当前代次与定时器状态；
  ③ 重新放行并切到目标代次；④ 核对定时器下次触发时间与 Persistent 值；⑤ `systemctl reset-failed`
  清掉失败标记。
- **预防**：定时器已改为不补跑；部署树领先于源码树时自动切换会跳过并告警（构建机自今日第三次
  切换起生效）；主线的放行脚本已加「定时器补跑检查」，以其修复并落地后的版本为准——在那之前，
  切换前人工 `systemctl list-timers` 看一眼带补跑属性的定时器。
  原因与机制细节见 `docs/15-unstable.md` §15.6.6。

## 5. 防呆与边界

- 单实例锁（flock）：并发触发不会互相踩踏；
- 永久失败标记（platform/unfree/removed）：默认不再重试，`--retry-permanent` 才强试；
- 告警失败不阻断构建（webhook 超时 10s，异常只记录）；
- 台账最多保留最近 20 条展示（jsonl 追加不删，便于审计）；
- `ExecStopPost` 只补「trap ERR 覆盖不到」的结束方式，`exit-code` 不重复记账（见 §1）。

## 6. 告警触达与失联检查

### 6.1 触达验收

告警的验收标准是**有人收到**。每次告警的发出成败写在台账的 `delivery`/`http` 字段：
- `delivery=ok` + `http=2xx`：接口已接受（仍不等于人看到，最终确认靠 Human 回话）；
- `delivery=fail`：按 §6.4 排查链路；
- `delivery=skipped`：未配置 webhook，告警只到 journal/台账/状态页。

### 6.2 触达演练（只发一次）

```bash
UNSTABLE_BASE=/srv/unstable-build "$NOTIFY" \
  --stage service --pkg "演练" \
  --error "演练：告警触达演练，收到请知悉；无需处理"
```
其中 `$NOTIFY` 是 notify-failure 的生效副本，取法与 §3 第 5 步同一来源（在同一 `UNIT` 上多取一行）：

```bash
NOTIFY=$(grep -o 'UNSTABLE_NOTIFY=[^ "]*' "$UNIT" | head -1 | cut -d= -f2)
```
发完看 stderr 的 `ALERT_WEBHOOK_OK/FAIL` 与台账新行的 `delivery/http`；
在线程写明发出时间与接口返回，请 Human 确认是否收到。**只发一次，避免骚扰**。

### 6.3 失联检查报警来了怎么办

`deadman-check` 报警「unstable 状态页失联」= 状态文件超 26h 未更新：

1. 确认笔记本是否在线：`ping 192.168.50.244` / SSH 可达性；不在线优先恢复网络（Wi-Fi 掉线曾发生）。
2. 在线则查定时器：`systemctl list-timers loongarch64nix-*` 与 `journalctl -u loongarch64nix-unstable-build.service --since "-26h"`——
   是服务没跑还是跑了但没发布。
3. 恢复后状态文件会随下一次巡检/发布自动刷新，报警自然消除；`/srv/http/status/deadman.json` 可对外复查。
4. 若 VPS 本身不可达：失联检查管不到（边界，见 §15.19.8）。

### 6.4 webhook 不可达的排查（不打印地址）

按顺序在笔记本上探测，全程不打印 webhook 地址与令牌：

1. **解析**：从 `/etc/nix/loongarch64nix-unstable-webhook` 取主机名（shell 变量，不 echo），
   `getent hosts "$H"`——解析失败即断点在 DNS/名字（2026-12-11 实测即此情形：裸机名无解析，
   台式机与宿主机同样解析失败）；
2. **直连**：`curl --max-time 10 -o /dev/null -w '%{http_code}'`（POST 一个 probe JSON）——`000` 为连不上；
3. **代理**：笔记本有本地代理端口（127.0.0.1:20170/20171）时经 `-x` 重试一次；
4. **端口性质**：若 TCP 通但 POST 失败，确认该端口上跑的是什么服务（2026-12-11 实测疑似 IP 的
   对应端口是 v2rayA 代理，不是 HTTP webhook 端点）；
5. 按结果：名字解析问题→在系统配置里**声明式**加主机名映射（不手改 /etc/hosts），先用
   `curl --resolve "$H:$PORT:$IP"` 验证可行再部署；端点不存在→请 Human 决定告警发到哪里。

## 7. 维护与回归

- `nixos/unstable-build/test-alert.sh`：notify-failure.sh 的离线夹具（7 断言：2xx/5xx/进程级失败/
  未配置/老格式记录兼容/webhook 地址与令牌不外泄），改动告警脚本后必跑；
- `nixos/cache-node/deadman-check.sh --dry-run`：失联检查演练模式（可用 `DEADMAN_NOW` 覆盖当前时间，
  用临时目录模拟过期状态文件），改动后必跑。
