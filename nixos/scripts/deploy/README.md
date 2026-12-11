# 部署放行门槛（deploy-gate）

切换系统、往部署树同步配方、垃圾回收，这三个动作都要经过 `deploy-gate.sh`：
先拿机器锁（拿不到立即退出），切换系统前还要核对「试启动通过」的放行记录（没有就拒绝）。
为什么要有它、每一步怎么做，见 `docs/22-deploy-gate.md`。

| 文件 | 作用 |
|---|---|
| `deploy-gate.sh` | 唯一入口。子命令：`release`（登记放行）、`switch`（切换系统）、`sync`（同步部署树）、`gc`（垃圾回收）、`revoke`（撤销放行）、`bypass`（故障恢复绕过，必须写原因）、`status`（看锁、放行记录、审计） |
| `test-deploy-gate.sh` | 自测夹具：在临时目录里把每种情况走一遍（拒绝、演练、锁互斥、作废、撤销、绕过、残留信息清理），不碰真的 `/root/deploy`、不碰系统 |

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

## 部署树本地状态检查（sync 之前）

`sync` 在执行同步命令之前会先核对部署树的 git 状态：列出「只在本机的提交」
（`git log HEAD --not --remotes`）与「已跟踪文件的未提交改动」（`git status --porcelain`，
未跟踪文件不算违规——同步命令不会动它们）。有任何一项就拒绝同步并打印清单（退出码 2）；
确认真要丢弃或一并保留这些本地内容时，加 `--discard-local` 重试，清单与确认人会写进审计日志。
部署树本就干净时流程不变。

按设计保留在部署树里、允许有未提交改动的本地文件清单（脚本内 `LOCAL_OK_RE`）：
`configuration.nix`、`modules/desktop/gnome.nix`、`modules/home.nix`、`modules/users.nix`——
这些文件带着本机才有的内容（Human 身份与桌面偏好），按约定不提交回主线。清单里的路径相对
flake 目录；核对时脚本会按 git status 的仓库根相对路径动态剥掉 flake 子目录前缀再匹配，新增
约定条目时改 `LOCAL_OK_RE` 并同步本段。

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
