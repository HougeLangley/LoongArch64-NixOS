# 27. 台式机应用指向 unstable 源新版：覆盖层的维护方法（2026-12-11）

> 读者：以后要给台式机的某个应用换用 unstable 源里新版的人。
> 本次只做了 Telegram、Firefox 两个；其余应用跟现状，未做整体更新。

## 27.1 机制（一句话）

夜间管线在固定的 loong-master rev 上求值队列表达式并发布到 unstable 缓存；台式机的覆盖层在
**同一个 rev** 上求值**同一份表达式**——store 路径逐字节一致，客户端直接拉二进制，零本地编译。
（指 Firefox 的主体与 Telegram；Firefox 的外层包装是本机几秒装配的——拿包装层路径去查缓存得到 404
是正常的，不是坏了。）

- 覆盖层：`nixos/overlays/unstable-apps.nix`（ flake 输入 `nixpkgs-queue` 钉住管线当前的 rev）；
  接入点在 `nixos/flake.nix`（buildFixes 里加覆盖层 + `telegram-desktop` 绑定换向，共几行）。
- 当前指向（2026-12-11 实读）：Telegram 7.4.4 → **7.4.7**（`mr69ncid…`）、Firefox 161 → **162**
  （`sf46azbq…`；zh-CN 语言包同步 162）。

## 27.2 以后要把某个应用指向新版，怎么改

1. 查 unstable 源里有没有：先跑夜间管线让它编出来（或确认 `status.json` 里该包 ok），
   记下它的 rev（`/etc/nix/loongarch64nix-unstable-rev`）。
2. 把 `nixpkgs-queue` 的 rev 改成那个值；覆盖层里对应的表达式**与 queue.jsonl 里那条逐字一致**
   （改一边不改另一边，缓存就不再命中）。
3. 验证缓存里有二进制（不用先构建）：
   `nix eval --impure --expr '<按 27.1 的方式求值>.outPath'` 得到路径，
   `curl -sf https://loongarch64nix.homebrewloongarch64.site/cache-unstable/<哈希段>.narinfo` 返回 200 即可。
4. 走部署门槛切换（/root/deploy/deploy-gate.sh）；上一代系统留在开机菜单里。

## 27.3 回退

开机菜单选上一代系统（上一代的 Telegram/Firefox 是旧版）；或把 flake.nix 里那几行接线和绑定改回去再切换。

## 27.4 与「定期整体更新」的关系

本卡不做整体更新（系统 nixpkgs 仍钉在 11-28）。整体更新（系统 nixpkgs 跟上 loong-master）是另一件事，
做它的时候这个覆盖层可以整个撤掉（那时所有应用本来就是新的）。注意 Firefox 的 zh-CN 语言包哈希在
`packages/firefox-zh-cn/default.nix` 里跟着 firefox-unwrapped 的版本走——升 Firefox 时那一行要同步
（语言包 URL 含版本号，哈希失配会在构建期报出来，不会装错）。

## 27.5 每周日自动更新单元（2026-12-12 加，2026-12-13 按验收返工，落实「台式机不本地编译、周日窗口更新」新规定）

- 单元：`desktop-weekly-update.service/.timer`（模块 `nixos/modules/desktop-weekly-update.nix`，
  脚本 `nixos/desktop-update/weekly-update.sh`）。定时器每周日 00:00 触发（`OnCalendar=Sun *-*-* 00:00:00`）、
  `Persistent=false`（不补跑，错过等下周）；`TimeoutStartSec=9h`（容纳窗口内等待）。
- 单元环境：模块 `path` 显式提供脚本与依赖脚本用到的全部工具（nixos-rebuild/git/curl/coreutils/
  util-linux/gnugrep/gnused/gawk/openssh/bash——台式机 systemd 默认环境里这些都没有，实测见下）；
  依赖脚本（对齐库、身份回填、身份检查）随模块打包进商店，脚本引用商店路径，不指望 `/root/deploy` 碰巧有副本。
- 流程（脚本内顺序执行，跳过类条件命中即退出 0，不当失败）：
  1. 窗口检查：`date +%u` =7 且小时 ∈ [0,8)（与语言环境无关）；窗口外 → 「窗口外，不更新」；
  2. 有人在用检查：本机活跃、非远程的图形会话（loginctl Type=x11/wayland + Active=yes + Remote=no），
     且「不空闲」——IdleHint=no，或 IdleHint=yes 但空闲不足 15 分钟（宽限=人短暂离开不算走）→
     「本周因 Human 在用，跳过，下周日再做」；
  3. 对齐主线：复用对齐库 `align_src`（对齐库缺失或对齐失败 → 跳过并如实说明）；
  4. **身份回填 + 身份检查（对齐之后、切换之前，必做）**：对齐用 reset --hard 会冲掉本地身份，
     先 `apply-local-identity.sh` 回填（identity.json 存在才跑），再 `check-identity-before-switch.sh`
     通过才继续；未过 → 中止不切换（这正是会弄丢 Human 账户的缺陷，反例有测试覆盖）；
  5. 缺产物判定（台式机侧本机只读探测，判据为**路径级**、2026-12-13 修订）：先求目标闭包的 store 路径，
     再 `nix build --dry-run <闭包路径>`——输出含「don't know how to build these paths」的路径才是缺失
     （只有「paths will be fetched」不算缺，能从分发服务器取到）；缺则每 15 分钟重试（等笔记本当夜发布作业完成），
     到 08:00 仍缺 → 「本周因缺产物未更新」等下周；求值或查询失败按无法判断跳过，不编译；
  6. 切换硬闸：`nixos-rebuild switch --max-jobs 0`——任何需要本地构建的路径都会让命令失败而不是
     编译；已过 08:00 不再开始切换；
  7. 切换后健康检查（带宽限，宁可多等不误回滚）：等至多 120 秒让系统进入 running；「系统仍非
     running、或显示管理器不在运行、或失败单元数比切换前变多」任一命中 → `nixos-rebuild switch
     --rollback` 回到上一代（回滚只切代次，不触发构建），状态记 failed、detail 写「已回滚」。
- 放行审计留痕：自动切换在放行脚本同一份审计日志（`/root/deploy/deploy.log`）追加一行
  `action=weekly-switch`（含时间、目标闭包、主线提交、operator=desktop-weekly-update.service、
  结果 OK/FAIL/ROLLBACK），与手工放行的行可区分。
- 边界（与放行脚本的关系）：**手工切换仍一律走放行脚本**（release → 人工三查 → switch）；周更单元
  是唯一例外——无人值守场景不做试启动，以「审计行 + 健康检查 + 自动回滚」兜底（见 docs/22）。
- 状态记录（供预检读「上次结果」）：每次运行开始写 `state=running`，结束时按结局写
  `updated / skipped_in_use / skipped_missing / skipped_window / failed`，附 `at`（本地 ISO8601）、
  `commit`、`missing_count`（仅缺产物）、`generation`（仅更新成功）。文件
  `/var/lib/loongarch64nix-weekly-update/status`（目录由模块 tmpfiles 创建）。
- 说明性通知：webhook 文件存在才发（内容不回显），不存在只写日志；跳过类不发失败告警。
- 日志：`/var/log/desktop-weekly-update.log`（双写 stdout 与文件）。
- 台式机 systemd 默认单元环境实测（2026-12-13，只读一次性单元）：PATH 里仅 systemd/util-linux/
  openssh 等，nixos-rebuild、nix、git、curl、date、readlink、sleep、grep、sed、awk、bash、python3
  全部 MISSING——模块 `path` 是必需的，不是锦上添花。

## 27.6 首次启用（不破坏「台式机不本地编译」的引导路径）

该单元本身要随一次台式机系统切换才存在，而按新规定台式机不能本地构建。引导路径：
1. 主线合入本单元后，在笔记本上跑一次每日发布作业，把「含该单元的台式机闭包」发布到分发服务器；
2. 在最近的周日窗口内，用一次性临时定时器（`systemd-run --on-calendar`，不进系统配置）从
   `/root/deploy` 下的脚本副本执行同一流程，完成那一次「只取二进制」的切换；
3. 之后由正式单元接管（每次周日 00:00 自动触发）。

### 27.6.1 首次启用操作步骤（在台式机上以 root 执行；全程不在台式机上构建）

前提：发布作业已按新配置（属性 `loongarch64`）跑完，宿主机预检的「完整性」显示全部可取到（即台式机视角 dry-build 0 待建）；
台式机部署树 `/root/nixos-git` 已对齐到含这些脚本的主线，并确认 `git status` 无未提交改动（身份回填的那 4 个文件除外）。引导脚本与依赖**直接取自部署树，不要往 `/root/deploy` 复制任何东西**
（那里是放行脚本与放行审计日志）。

```bash
cd /root/nixos-git
DEPLOY_ROOT=/root/nixos-git bash nixos/desktop-update/bootstrap-first-run.sh --check        # ① 只读预演：期望「依赖校验通过：…（属性 loongarch64）」
DEPLOY_ROOT=/root/nixos-git bash nixos/desktop-update/bootstrap-first-run.sh --print-unit   # ② 打印一次性单元的完整命令
```

③ 在下一个周日窗口之前的任何时间，把 ② 打印的 `systemd-run …` 命令原样执行：它登记一个**只触发一次**的定时器
（默认 **2026-12-20 00:30**；要改时点用 `BOOTSTRAP_AT="2026-12-20 01:15:00"` 重新打印。不要改成每周重复规则：那样 12-20 之后
每个周日它都会再跑一次，而周更脚本没有互斥锁；选 00:30 而不是 00:00 是为了不与正式单元的触发时刻重合）。
到点先把部署树里的 `weekly-update.sh` 复制到树外快照 `/var/lib/loongarch64nix-weekly-update/bootstrap-weekly-update.sh`，
再执行该快照（周更脚本第 c 步会对部署树做 `git reset --hard`，直接执行树里的文件可能被换成新内容；打印的命令已包含这一步），
依赖路径经环境变量注入，流程与正式单元完全相同（有人在用则跳过、缺产物则不更新、`--max-jobs 0`、
切换后健康检查不过即回滚、写审计行与状态记录）。**这个临时定时器不补跑**：到点时台式机若关着，这次引导就静默错过——
确认开机后用 `BOOTSTRAP_AT` 重新打印并登记即可（首次启用顺延到最近的一个周日窗口内）。

④ 下一个周日窗口结束后核对：

```bash
systemctl list-unit-files | grep desktop-weekly-update      # 正式单元已进系统
systemctl list-timers | grep desktop-weekly-update          # 下一次触发 = 再下一个周日 00:00
cat /var/lib/loongarch64nix-weekly-update/status            # state=updated
grep weekly-bootstrap /root/deploy/deploy.log               # 审计行在位
systemctl list-units --all | grep loongarch64nix-weekly-bootstrap   # 一次性单元已结束（--collect 自动清理）
```

⑤ 没有副本需要清理；一次性单元结束后由 `--collect` 自行移除。⑥ 状态为 `skipped_*` 或 `failed` 时按运维手册处置，
并在下一个周日窗口内重做；**不要在窗口外手工切换台式机**。

### 27.6.2 按部署形态演练（首次启用前必须做；上传主线副本到台式机 /tmp 后以 root 执行）

```bash
SRC_ROOT=/tmp/rehearse-src bash /tmp/rehearse-first-run.sh    # 场景：齐全→切换→updated；健康检查失败→回滚→failed
```
期望：两场景全部 ✓、结尾「通过 15 / 失败 0」、前后对照表显示代次与真实审计日志行数不变（真实系统零触碰）。
何时做：首次启用前一周内一次，窗口开始前当天再各一次（脚本可重复执行、自带清理）。

## 27.7 周更的求值依赖：源码固定输出必须可从缓存取到（2026-12-19 加）

台式机周更在执行 `nix build --dry-run` / `nixos-rebuild dry-build --max-jobs 0` 之前，先要求值台式机系统闭包。求值阶段如果桌面包（deepseek-harness-desktop）的 IFD（如 `cargoLock` 从源码读文件）需要某个源码固定输出（fetchgit 带子模块），而台式机商店里没有它，Nix 会在**求值阶段**尝试在台式机上构建该 fetchgit（从 GitHub 克隆）；境外 DNS 不通时直接失败（`Failed to recurse into submodule path`），连「缺产物就跳过」都走不到。

这类源码固定输出不在 `nix-store -qR` 的运行时闭包里，因此发布作业必须单独发布「求值输入」：

- 2026-12-19 实测暴露该缺口；处置是手工把桌面包源码 FOD 与整个运行时闭包经局域网复制进台式机商店，随后求值通过（dry-run 0 待建、0 待取）。这只是应急处置，不能依赖下次。
- 现在 `cache-node/publish-artifact.sh` 会把闭包内派生的固定输出输入（`inputDrvs` 中 `outputHash` 类派生的已实现输出）随稳定缓存一起签名、同步并校验 narinfo；单跑用 `--eval-inputs-only`（只写稳定缓存）。
- `unstable-build/check-weekly-readiness.sh` 在完整性检查之后调用 `scripts/deploy/readiness-check.sh --eval-inputs-only`，逐条查求值输入 narinfo；缺失就按「未就绪」告警并写明缺什么，缓存不可达则报「无法判断」。
- 排查口径：先确认发布侧的求值输入已经补发；若 `status` 显示运行时闭包齐全而求值仍失败，优先查求值输入，不要误判成运行时缺包。
