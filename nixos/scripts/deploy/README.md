# 部署放行门槛（deploy-gate）

切换系统、往部署树同步配方、垃圾回收，这三个动作都要经过 `deploy-gate.sh`：
先拿机器锁（拿不到立即退出），切换系统前还要核对「试启动通过」的放行记录（没有就拒绝）。
为什么要有它、每一步怎么做，见 `docs/22-deploy-gate.md`。

| 文件 | 作用 |
|---|---|
| `deploy-gate.sh` | 唯一入口。子命令：`release`（登记放行）、`switch`（切换系统）、`sync`（同步部署树）、`gc`（垃圾回收）、`revoke`（撤销放行）、`bypass`（故障恢复绕过，必须写原因）、`status`（看锁、放行记录、审计）、`timers`（只读：单独跑定时器补跑检查） |
| `test-deploy-gate.sh` | 自测夹具：在临时目录里把每种情况走一遍（拒绝、演练、锁互斥、作废、撤销、绕过、残留信息清理），不碰真的 `/root/deploy`、不碰系统 |

## 按机器的部署树路径（gate.env，2026-12-12 加）

两台机器共用同一份脚本，但部署树在不同位置——脚本启动时读一个按机器的配置文件，避免「靠人记得 export」：

- 位置与格式：`/root/deploy/gate.env`，`KEY=VALUE` 每行一个，支持注释与空行。支持的键：`DEPLOY_FLAKE`（部署树 flake 路径）、`DEPLOY_ATTR`（配置名；默认 `loongarch64`，与仓库 `nixos/deploy-attr.txt` 是同一出处，发布作业构建前会断言两者一致）、`DEPLOY_DIR`（放行状态目录）、`DEPLOY_IDENTITY`（本地身份文件路径，默认 `/root/identity/identity.json`）、`DEPLOY_KIND`（目标机类型 `desktop` 或 `laptop`，决定是否套用台式机的两道闸；未配时按配置名推断，含 `laptop` 的算构建机、其余按台式机从严）。
- 优先级：**环境变量 > gate.env > 内置默认**（环境变量已设时配置不覆盖；测试可用 `DEPLOY_GATE_ENV` 改配置文件位置）。
- **两台机器各自的值**：台式机 `/root/nixos-git/nixos`（不建 gate.env，用内置默认即可）；构建机（笔记本）`/root/nixos/nixos`（需建 gate.env 写入 `DEPLOY_FLAKE=/root/nixos/nixos`，由执行卡落地）。
- 配置文件里的 `DEPLOY_FLAKE` 若不是 git 仓库（或其父目录不是），脚本会明确拒绝并提示当前取值、配置文件路径与 README 位置。
- 注意：检出里带身份回填的本地改动是预期状态（见 deploy_tree_local_check 的约定清单），gate.env 只解决「路径按机器取值」，不改变本地状态检查的规则。

## 构建机的两棵源码树（不要混）

构建机（笔记本）上有两棵，职责不同：**部署树** `/root/nixos/nixos`（gate.env 的 DEPLOY_FLAKE）给放行脚本用，每次切换/对齐时更新到最新主线；**发布树** `/srv/loongarch64nix-src` 给每日发布作业用，只在发布作业运行时对齐。两棵提交不同属预期（发布树停在上一次发布的提交）；预检 H 段会分别显示三棵（含台式机 `/root/nixos-git`，它只有一棵）。

## 安装到台式机

```bash
# 在工作机仓库根目录执行；台式机上只在 /root/deploy/ 下新增文件
ssh root@192.168.50.14 'mkdir -p /root/deploy'
scp nixos/scripts/deploy/deploy-gate.sh nixos/scripts/deploy/test-deploy-gate.sh root@192.168.50.14:/root/deploy/
ssh root@192.168.50.14 'cd /root/deploy && chmod +x deploy-gate.sh test-deploy-gate.sh && bash test-deploy-gate.sh'
```

运行后在 `/root/deploy/` 下还会有四个自动产生的文件：`deploy.lock`（锁）、`deploy.lock.holder`（谁占着锁）、
`smoke-ok.txt`（放行记录）、`deploy.log`（审计）。

## 日常怎么用

```bash
G=/root/deploy/deploy-gate.sh

# 1) 试启动通过后，登记放行（写明是谁、证据在哪）
$G release --closure /nix/store/<哈希>-nixos-system-… --operator 你的名字 --note "包级冒烟通过" --evidence "/root/…/smoke.log"
```

登记时脚本会核验 `--evidence`：文件不存在或为空（0 字节）就拒绝登记，原因写明是哪一个文件；核验结论由脚本生成并写进
放行记录，不依赖手写备注。证据里出现待切换闭包的哈希（试启动日志天然包含它）时，记录会标注「含目标闭包路径」；未出现则标注
「未发现目标闭包路径」，请人工确认试启动来源。不带 `--evidence` 也可以登记，但记录会标注「未提供试启动证据文件」。

### 构建机的两棵源码树（核对提交前先认清是哪一棵）

- **部署树**：放行脚本的 `gate.env` 里 `DEPLOY_FLAKE`（构建机 `/root/nixos/nixos`，台式机 `/root/nixos-git/nixos`）。决定切换/放行用哪个配置；每次切换前 `sync`/对齐把它更新到主线。
- **发布树**：`/srv/loongarch64nix-src`，只在发布作业运行时对齐；它停在上一次发布时的提交是正常的，下一次发布会自动前进。
- 台式机只有一棵部署树；核对提交时先确认 `git rev-parse HEAD` 跑的是哪棵路径。

## 部署树本地状态检查（sync 之前）

`sync` 在执行同步命令之前会先核对部署树的 git 状态：列出「只在本机的提交」
（`git log HEAD --not --remotes`）与「已跟踪文件的未提交改动」（`git status --porcelain`，
未跟踪文件不算违规——同步命令不会动它们）。有任何一项就拒绝同步并打印清单（退出码 2）；
确认真要丢弃或一并保留这些本地内容时，加 `--discard-local` 重试，清单与确认人会写进审计日志。
部署树本就干净时流程不变。

**可在任意目录调用**（2026-12-12 加）：sync 的被包装命令会在配置解析出的部署树内执行
（脚本先 `cd` 到解析出的树再运行命令），调用者在哪个目录都无关——不必先 cd 到部署树。
命令结束后回到原目录；非 git 目录的拒绝提示保持不变。

按设计保留在部署树里、允许有未提交改动的本地文件清单（脚本内 `LOCAL_OK_RE`）：
`configuration.nix`、`modules/desktop/gnome.nix`、`modules/home.nix`、`modules/users.nix`——
这些文件带着本机才有的内容（Human 身份与桌面偏好），按约定不提交回主线。清单里的路径相对
flake 目录；核对时脚本会按 git status 的仓库根相对路径动态剥掉 flake 子目录前缀再匹配，新增
约定条目时改 `LOCAL_OK_RE` 并同步本段。
sync 前的检查会把这几类改动单列为「预期的身份回填（不算本地漂移）」并列出文件名；除此之外的
已跟踪文件改动与「只在本机的提交」仍按原规则拦截。

```bash
# 2) 切换系统（先拿锁 → 对部署树求值 → 核对放行记录 → 执行原有的 nixos-rebuild switch；成功后这条放行自动作废）
$G switch --operator 你的名字 --dry-run       # 只演练：走完加锁、求值与核对，不执行；没有放行记录会在这里被拒绝并印出闭包路径
$G switch --operator 你的名字                 # 正式切换。核对的是部署树求值出来的闭包（原有切换命令实际会切到的那个）
#    --closure 只是交叉核对：与求值结果不一致就拒绝、什么都不执行。日常不需要写它。

# 3) 往部署树同步配方 / 垃圾回收（只加锁与留痕；命令写在 -- 之后）
$G sync --operator 你的名字 -- rsync -a …
$G gc   --operator 你的名字 -- nix-collect-garbage …

# 看现状
$G status
```

每个命令都支持 `--help`。退出码：0 成功；2 用法或求值出错、或 `--closure` 与求值结果不一致；3 锁被占；4 没有放行记录；5 绕过未写原因；其余是被包装命令的退出码。
带自定义命令（写在 `--` 之后）时必须同时给 `--closure`；脚本不知道自定义命令会切到哪里，执行前会提示，执行后比对当前系统，不是放行的闭包就把记录标成 `MISMATCH`。

## 自测

```bash
bash nixos/scripts/deploy/test-deploy-gate.sh      # 退出码 0 = 全部通过（2026-12-11：73 项）
```

夹具用环境变量 `DEPLOY_DIR` 把所有文件指到临时目录，并在 PATH 最前面放了替身的 `nix` 和 `nixos-rebuild`；
其中「不带 -- 时选用原有切换命令」只用演练模式验证，所以夹具在有 nixos-rebuild 的机器上跑也不会切换系统。

## 本地身份的两道保护（sync 后自动恢复 / release 前检查，2026-12-12 加）

**为什么有**：2026-12-12 构建机上 Human 的登录账户丢失——`sync` 的强制检出（`reset --hard`）把部署树上的
本地身份回填（4 个文件的未提交改动）冲掉了，而 `release` 之前没有身份检查，三次切换都用了不带身份的版本。
放行脚本是切换前的最后一道闸，所以补上两道：

**第一道：sync 之后自动恢复身份**

- 身份文件路径：`DEPLOY_IDENTITY`，默认 `/root/identity/identity.json`；可用环境变量或 `gate.env` 里的
  `DEPLOY_IDENTITY=` 按机器指定。
- sync 成功执行后，脚本检查部署树是否已回填（看 `modules/users.nix` 的 `userName` 是否还是占位值 `user`、
  `adminKeys` 是否为空）：
  - 已回填 → 打印「✓ 部署树已回填本地身份（同步后仍在）」，不再动文件；
  - 没回填且身份文件存在 → 调用部署树里的 `scripts/apply-local-identity.sh` 重新套用，打印
    「✓ 已重新套用本地身份（<身份文件>）」；套用失败 → 同步以退出码 2 结束、审计记 `sync identity_apply_failed`，
    不假装成功；
  - 没回填且身份文件不存在 → 只如实说明「未发现身份文件…未套用」（不影响同步本身），release 时仍会被第二道拦住。
- 为什么先检查再套用：套用脚本用纯 bash/awk/sed 解析身份文件与改写配置（**不依赖 python3**，台式机没有
  python3 也能跑），但只在身份真被冲掉时才需要写文件；正常 sync 只做确认，不产生任何改动。套用失败时
  失败并停下是对的，不要带着丢失身份的状态继续。

**第二道：release 之前检查**

- `release` 在登记放行前检查部署树：`userName` 仍是公开占位值 `user`、或 `adminKeys` 为空 → 拒绝放行（退出码 2），
  打印「✗ 拒绝放行：部署树未回填本地身份，切换后本机将没有你的登录账户与公钥。」并指出是用户名还是公钥的问题，
  审计记 `release refused_identity`。`release --dry-run` 也走这道检查（可用来只读确认部署树的身份状态）。
- 恢复：先跑 `sync`（会自动重新套用），或手动
  `bash <部署树>/scripts/apply-local-identity.sh <部署树> <身份文件>`。
- 两台机器当前布局：台式机部署树 `/root/nixos-git/nixos`、身份文件 `/root/identity/identity.json`；
  构建机部署树 `/root/nixos/nixos`（由 `gate.env` 指定）、身份文件 `/root/identity/identity.json`。

## 台式机的两道闸：周日窗口 + 不得本地编译（2026-12-12 加）

**规定出处**：Human 2026-12-12 定——龙芯台式机不做本地构建/编译，需要编译的软件都在龙芯笔记本上构建并
分发到分发服务器；台式机只在每周日 00:00–08:00 更新，窗口外无例外。放行脚本是切换前的最后一道闸，所以
对 `DEPLOY_KIND=desktop` 的目标加两道检查（构建机 `DEPLOY_KIND=laptop` 不受影响）。

**第一道：窗口门禁**

- 只在**周日 00:00–08:00**（本地时间；00:00 含、08:00 不含）允许 `switch`；窗口外直接拒绝（退出码 2），
  提示写明规定要点与「窗口外无例外」，审计记 `switch refused_window`。
- **没有绕过开关**：`release`（登记放行）不受窗口限制，只有 `switch` 受限；故障恢复的 `bypass` 仍必须
  写原因并进审计——它不是窗口例外，用它在窗口外切换会留下审计记录。

**第二道：不得落到本地编译**

- 台式机 `switch` 前做可替代性检查，判据是**路径级**（2026-12-13 修订；派生级「will be built」清单对没从头构建过的机器永远非空，不能用来判断）：先求目标闭包的 store 路径，
  再 `nix build --dry-run <闭包路径>`（只判断，不构建不下载）：输出含「don't know how to build these paths」→
  这些路径本机与分发服务器都没有、切下去会本地编译 → 拒绝（退出码 1）并列出路径；只有「paths will be fetched」→ 通过。
  dry-run 失败或求值失败 → 「无法判断」保守拒绝（退出码 2），审计记 `switch refused_local_build`。
- dry-run 本身失败（网络/求值错误）时按「无法判断」保守拒绝，不赌。
- 台式机只允许默认切换命令（`nixos-rebuild switch --flake …`）：自定义命令无法求值目标闭包、也就无法做
  可替代性检查，直接拒绝（审计记 `switch refused_desktop_custom`）。
- **切换命令本身硬禁止本地构建**：台式机目标的默认命令会带上 `--max-jobs 0`（构建机不带）。可替代性检查
  与真正切换之间即使有变化（比如检查后分发服务器的产物被清理），命令也会失败而不是在台式机上编译。

## 定时器补跑检查（release/switch 之前，2026-12-12 加）

**为什么有这道检查**：2026-12-12 17:50 的实例——手工切换到的新代次重新激活了一个
`Persistent=true` 的定时器（时点当天从周日 04:00 改到 18:00），其上次触发戳早于最近的
应触发时刻，systemd 在激活时**立刻补跑**，自动切换从滞后的树构建并覆盖了手工切换。
放行脚本当时对这一风险没有任何提示。

**检查做什么（本轮 版重写，不依赖 nix 求值与任何外部解释器）**：`release` / `switch` 在正式动作前，
对目标闭包里 wantedBy 含 `timers.target` 且 `Persistent=true` 的定时器逐个判断：
1. 定时器清单：直接读目标闭包的 `etc/systemd/system/*.timer` 单元文件（Persistent=、
   OnCalendar=、WantedBy=timers.target 三个字段纯 bash 解析）。
2. 上次触发：读目标机 stamp 文件（`/var/lib/systemd/timers/stamp-<单元>.timer` 的 mtime；
   自测可用 `GATE_STAMP_DIR` 注入替身目录）。
3. 最近应触发时刻：纯 `date` 推算（支持「每日 HH:MM」与「每周某日 HH:MM」两类形态）；
   上次触发早于最近应触发（5 分钟容差）→ 会补跑。
4. 推算不了的 OnCalendar 形态（如 `*:0/5`、按月、多条件复合）→ 如实打印「无法推算」并按
   会补跑保守处理——宁可多拦一次，不可漏拦一次。
5. 目标闭包里没有单元文件时，回退读当前运行系统 `/run/current-system` 的定时器并打印口径
   说明；两处都取不到才按「无法判断」拒绝。
6. `Persistent=false`（2026-12-12 起每周自动切换即为此配置）不参与判定，直接列为无风险。
运行条件：只用 coreutils（grep/sed/stat/date），无 python3、无 nix 求值。
**检出后**：醒目列出定时器名与原因；无显式确认参数时拒绝进入 release/switch（退出码 2），
不产生任何副作用。确认接受（例如已先 stop 对应 timer 或人工处理过触发戳）时，加
`--accept-timer-catchup` 重试——**该参数只在读过告警内容之后使用**，确认会记入审计日志
（`action=timer_catchup result=accepted`）。

## 只读单独运行补跑检查（`timers` 子命令，2026-12-12 加）

想在切换前先看一眼「哪些定时器会在激活时立刻补跑」，不必走 `release --dry-run`，用只读的 `timers` 子命令：

```bash
G=/root/deploy/deploy-gate.sh
# 检查当前运行系统的定时器；当前系统的闭包路径用 $(readlink -f /run/current-system) 取到
$G timers --closure "$(readlink -f /run/current-system)"
```

- `--closure` 必须是 `/nix/store` 下的系统闭包路径（形如 `/nix/store/<哈希>-nixos-system-…`）。
  `/run/current-system` 是符号链接，直接把字面路径传进去会被路径格式校验拒绝，先用 `readlink -f` 取真实路径。
- 不需要 `--operator`，不拿锁、不写放行记录、不写审计日志——只打印结果。
- 预期输出：先是 `== 只读定时器补跑检查：<闭包> ==`，接着是一行行定时器清单
  （每个定时器列出 `Persistent=`、`OnCalendar=` 与「无风险 / 会补跑」的判定），最后一行结论：
  - `✓ 无会立刻补跑的定时器`：可以直接去 release/switch；
  - `⚠ 检出会立刻补跑的 Persistent 定时器（激活时可能覆盖刚做的切换）：…`：先处理（stop 对应 timer 或处理触发戳）。
- 退出码：`0` 无风险；`1` 检出会补跑、或无法判断（目标闭包与当前运行系统都取不到定时器单元）；
  `2` 用法错误（缺 `--closure`、路径格式不对、或带了本子命令不接受的参数）。
- `timers` 只报告、不接受确认：带 `--accept-timer-catchup` 会被直接拒绝（该参数是 release/switch 的确认参数，
  会写审计记录）。确认真要接受补跑风险时，处理定时器后走 release/switch。

**为什么不要用 `release --dry-run` 来看**：`release` 在跑补跑检查之前还有两个前置校验——必须用 `--operator`
写明操作人，`--closure` 也必须是真实闭包路径（同样要 `readlink -f`）。按直觉拼 `release --dry-run` 会先撞这两个
校验，看不到检查输出；只想看检查结果时用 `timers`。
