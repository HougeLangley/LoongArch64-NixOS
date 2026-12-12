# repo/ —— 推送前「新增行」检查

## 用法

```bash
# 提交前自检（默认检查已暂存改动）：
nixos/scripts/repo/check-additions.sh

# 推送前检查某基线之后的全部新增行：
nixos/scripts/repo/check-additions.sh <基线提交>

# 登录用户名禁用词由仓库外文件提供（每行一个词；真实账号名不写进仓库）：
nixos/scripts/repo/check-additions.sh --username-file ~/.config/repo-username-words <基线>
```

退出码：发现违规（登录用户名 / 看板卡号 / 凭证形态）= 1；绝对路径与超长行只告警（WARN，不致非零退出），输出里标「需人工确认」。

## 五类规则

| 类别 | 规则 | 处置 |
|---|---|---|
| a. 登录用户名 | 禁用词表由 `--username-file` 提供（默认留空，不写进仓库）；未提供词表时该类检查视为未执行，默认判失败，除非 `--allow-no-username` | 命中 = 违规 |
| b. 看板卡号 | `#N`、`卡 #N`、`任务 #N` 及 1–3 位裸卡号（`#` 前不能是字母/数字/下划线/`# repo/ —— 推送前「新增行」检查

## 用法

```bash
# 提交前自检（默认检查已暂存改动）：
nixos/scripts/repo/check-additions.sh

# 推送前检查某基线之后的全部新增行：
nixos/scripts/repo/check-additions.sh <基线提交>

# 登录用户名禁用词由仓库外文件提供（每行一个词；真实账号名不写进仓库）：
nixos/scripts/repo/check-additions.sh --username-file ~/.config/repo-username-words <基线>
```

退出码：发现违规（登录用户名 / 看板卡号 / 凭证形态）= 1；绝对路径与超长行只告警（WARN，不致非零退出），输出里标「需人工确认」。

## 五类规则

| 类别 | 规则 | 处置 |
|---|---|---|
/`{`，后不能紧跟字母数字）；排除「坑 #N」「避坑 #N」与紧挨编号的上游语境（issue(s)/PR/pull request/merge request/MR 后接编号，或 owner/repo#N 形态）——行内其它位置出现 issue/pull 字样不影响其它卡号的判定。注意：裸 #N（不带 PR/issue 字样与 owner/repo 前缀）一律按违规处理——如草稿里的「谢谢某个上游编号」会被标出，这是预期行为而非误报 | 命中 = 违规 |
| c. 凭证形态 | GitHub 令牌前缀（ghp 与 github_pat 开头的串）、带凭据的 URL（用户名与口令写在主机名前）、认证头写法、口令/令牌/密钥类的赋值写法、私钥块头 | 命中 = 违规 |
| d. 绝对机器路径 | 只覆盖 `/root/`、`/home/<用户>/`、`/tmp/`、`/srv/` 下具体路径（其它前缀如相对路径、变量不在本规则内）；白名单（脚本顶部 `WHITELIST_RES` 数组，可增补）：`/srv/unstable-build`、`/srv/loongarch64nix-src`、`/etc/nix`、`/nix/store`、`/run/current-system`、`/run/user/<数字>` | 白名单外 = 告警「需人工确认」 |
| e. 超长行 | >200 字符 | 告警 |

## 增补禁用词与白名单

- 禁用词：编辑 `check-additions.sh` 顶部 `USERNAME_PATTERNS` 数组，或用 `--username-file`（推荐，词表留仓库外）。
- 白名单：编辑 `check-additions.sh` 顶部 `WHITELIST_RES` 数组（正则片段，逐条一行）。

## 夹具与自检

自测夹具里的违规样例一律在**运行时构造**（字符串拼接或 printf 生成），不得在仓库里写字面量样例——否则检查工具自己过不了自己的检查。自测末尾附「仓库自身 0 违规」的回归门槛（对仓库工作区与主线最新提交各跑一次）。

## 自测

```bash
nixos/scripts/repo/test-check-additions.sh
```

五类各有正反用例（含保留项不误报），输出通过数与退出码。
