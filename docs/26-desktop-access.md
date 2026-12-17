# 26. 台式机的登录：一人一把钥匙与临时自动登录

适用机器：龙芯台式机（`root@192.168.50.14`）。做这件事的原因（事故背景见 docs/22 §22.1）：以前所有成员共用一把钥匙，事后查不出一次操作是谁做的；
维护窗口里要多次重启，不想每次都等人坐到机器前登录。2026-12-11 实施。

## 26.1 一人一把登录钥匙

每名成员一把独立的 ED25519 钥匙。**私钥只放在宿主机**（192.168.50.29）上运行成员的那个账号的家目录里：`~/.ssh/team/<成员>.key`，权限 600；
私钥内容不进仓库、不进对话、不打印。公钥登记在台式机本地身份文件 `/root/identity/identity.json` 的 `authorizedKeys` 里
（这个文件不入库），经身份回填脚本写进系统配置，root 与普通用户两个账号都能用。

| 成员 | 钥匙文件（宿主机） | 公钥指纹（SHA256） |
|---|---|---|
| 青岚 | `team/qinglan.key` | `MQEA4sNDlnz2uDPQgRsOmF5ur5Oxf/JV/xiCes13DYs` |
| 玄策 | `team/xuance.key` | `gKT6Dj7bQ7lLGMunkVCFRoi9Gw8El/lojVA/qyTVSIY` |
| 玄策2 | `team/xuance2.key` | `Gn9l+Y8GVrAGWpLyzUZWMvjd5wGj1tX1Qu9kpEWHxaA` |
| 观澜 | `team/guanlan.key` | `wMYjF3ZRTqotCKEpeno23rnbt4Svml2hWHqOayjXeW4` |
| 知微 | `team/zhiwei.key` | `1kBStUqGkC9a4sku76KfDlvh9rh00sruKA50eM5rmnw` |
| 白砚 | `team/baiyan.key` | `DUuz795mXS0igKMbTr7lK7zuUHp34I+PAFAbfggEB+Q` |
| 墨渊 | `team/moyuan.key` | `ibd+2HLitmrRV6s73DJe44SDOyM9VnwQ5J9BV908sr4` |

另有三把不是本卡加的、本卡没有动：

- Human 自己的 ED25519：身份文件里一把（指纹 `3DYpb3CjolAlEhowCLiy0jhe6Iz14xuQ0v4/6LA4bhM`），`/root/.ssh/authorized_keys` 里另有一把（指纹 `Y0CE0SiDoTXrDAeL5HbkjL5wKr6CIx0vIIQyIaXauQE`）；
- 所有成员以前共用的 RSA（指纹 `f7a43DUW1JYB8C9RSXsTdwHsnrQXgkmm3ZqIa49bgn0`）。**它还没有停用**，等七名成员都用自己的钥匙登录过之后，
  由 PMO 决定是否停用（见 26.4 的待办）。

用自己那把钥匙登录：

```bash
ssh -i ~/.ssh/team/<自己的文件名>.key root@192.168.50.14
```

钥匙类型：ED25519 可用。2026-12-11 在台式机上用一把临时钥匙在真正的 sshd 上试登成功（客户端与服务端都是 OpenSSH 10.6）；
早先文档里「ed25519 被拒」是装机时 liveUSB 上旧客户端的问题。

如实说明：七把私钥都在宿主机的同一个目录下，技术上谁都能拿到别人的钥匙。所以归因靠两样东西——各人只用自己那把的纪律，
加上系统日志里的指纹对照；在共用钥匙停用之前，这只是一个约定，还没有强制力。

## 26.2 怎么查一次登录是谁

每次公钥登录，sshd 都会在系统日志里记下钥匙的指纹（日志级别 INFO 就够，不需要改 sshd 配置）：

```bash
ssh root@192.168.50.14 'journalctl -u sshd --since "-10 min" | grep "Accepted publickey"'
# … Accepted publickey for root from 192.168.50.29 ssh2: ED25519 SHA256:DUuz795mXS0igKMbTr7lK7zuUHp34I+PAFAbfggEB+Q
```

拿指纹到 26.1 的表里对：上面这把是「白砚」。指纹对不上的就是共用钥匙或 Human 自己的钥匙——查不出具体是谁。

对照表可以直接从宿主机的公钥生成（只列指纹，不碰私钥）：

```bash
for f in ~/.ssh/team/*.key.pub; do ssh-keygen -lf "$f"; done
```

## 26.3 给新成员加一把、停用某一把

授权列表不是直接改系统的文件，而是改台式机的本地身份文件，再走一遍回填和切换（和换用户名、换公钥是同一条路）：

```bash
# 在台式机上（root）
cp -a /root/identity/identity.json /root/identity/identity.json.bak-$(date +%Y%m%d-%H%M)
# 加一把：往 authorizedKeys 数组里追加一行完整公钥（注释写清是谁，例如 member:名字 #编号 台式机登录钥匙）
# 停一把：从同一个数组里删掉那一行
# 用 jq 改，例如追加： jq --rawfile k /路径/新公钥.pub '.authorizedKeys += ($k | split("\n") | map(select(length>0)))' \
#        /root/identity/identity.json > /root/identity/identity.json.new && mv /root/identity/identity.json.new /root/identity/identity.json
nix shell nixpkgs#python3 -c bash /root/k110/apply-local-identity.sh /root/nixos-git/nixos /root/identity/identity.json   # 回填（脚本来自仓库 nixos/scripts/，台式机上的副本在 /root/k110/；需要 python3）
bash /root/k110/check-identity-before-switch.sh /root/nixos-git/nixos                                                       # 自检（同一个目录）
# 然后照常：求值新闭包 → 登记放行 → 切换，都走 /root/deploy/deploy-gate.sh（docs/22）
```

切换时保持一条已经连着的会话不断开，切换后先确认旧方式还能登录，再确认新钥匙能用。

每次同步部署树（git pull / checkout）之后，身份回填要重跑一遍——回填写进的是已跟踪文件的本地修改，会被同步覆盖。
`/root/.ssh/authorized_keys`（Human 自己那把）不受这些操作影响。

## 26.4 临时自动登录（已于 2026-12-11 关闭）

状态：**已于 2026-12-11 关闭**。开启与关闭的经过：从第 48 代（2026-12-11 13:30）起开启（当时用一次真实重启验证过
自动进入桌面：日志 `pam_unix(gdm-autologin:session): session opened for user …`，`loginctl` 里该会话
`Service=gdm-autologin`、`Active=yes`）；随第 53 代「最后一次更新」切换时改为关闭，2026-12-11 21:08 重启后生效。
重启后的核对：开机停在登录界面（seat0 只有登录管理器的问候会话，无用户图形会话）、本轮日志里自动登录记录 0 条、
`/etc/gdm/custom.conf` 无 AutomaticLogin 行、系统 running、失败单元 0、代次与重启前一致。

这是 Human 2026-12-11 同意的临时设置（原话：「可以打开，我最近几天不用龙芯台式机」）；他 12 月 4 日出于隐私把它关掉了。

- 开关在哪：`nixos/modules/desktop/autologin.nix` 里的 `maintenanceWindowAutoLogin`。公开仓库里是 `false`；要打开时只在台式机的部署树里改成 `true`（本地修改，不入库）——2026-12-11 关闭后，部署树里已恢复为 false。登录的用户名沿用 `gnome.nix` 里的那一个（由身份回填改成真实用户名）。
- 防止被误提交：部署树的 `.git/hooks/pre-commit` 里有一段守卫，把这个文件以 `true` 暂存会被拒绝并提示怎么撤销。
- 同步部署树之后开关会变回 `false`（那是已跟踪文件的本地修改）：需要临时打开时，再改成 `true` 并切换一次。

**关闭已完成（2026-12-11）：把开关改回 false 并随第 53 代切换，21:08 重启后生效，当时的执行步骤如下。以后要临时打开，
把开关改回 `true` 走同样的门槛切换，用完按本节再关。**

```bash
# 在台式机上（root）：把部署树里的开关改回 false，再走一遍门槛切换；自动登录在下一次开机时不再生效
sed -i 's/^  maintenanceWindowAutoLogin = true;.*/  maintenanceWindowAutoLogin = false;/' /root/nixos-git/nixos/modules/desktop/autologin.nix
export NIX_CONFIG="experimental-features = nix-command flakes"
cd /root/nixos-git/nixos && nix build --no-link --print-out-paths '.#nixosConfigurations.loongarch64.config.system.build.toplevel'
/root/deploy/deploy-gate.sh release --closure <上一步输出的路径> --operator 青岚 --note "维护窗口结束，关闭自动登录"
/root/deploy/deploy-gate.sh switch --closure <同上> --operator 青岚 --dry-run && /root/deploy/deploy-gate.sh switch --closure <同上> --operator 青岚
grep AutomaticLogin /etc/gdm/custom.conf      # 应只剩 AutomaticLoginEnable=false
```

**已办结的待办（2026-12-11 18:02，台式机重启后）：被「开机那一代」钉住的 21 个路径已全部删除。** 放弃带凭据 chromium 时，
台式机上有 21 个路径删不掉——入口包、setuid 沙箱助手及其包装程序这 3 个，加上第 48 代的系统顶层路径和 17 个配套文件。
它们不含凭据，当时只是被「开机时那一代」（第 48 代）的回收根（`/nix/var/nix/gcroots/booted-system`）钉着。
台式机重启后用一条 `nix-store --delete` 一并删除（退出码 0）；删后清单 21 条全部不存在
（实测：2026-12-11 18:05，台式机，逐条检查文件系统与商店数据库）。清单文件 `/root/k114-剩余待删-重启后.txt` 留在台式机上备查。

商店目录里名字带 `chromium-google` 的条目还剩 11 个，都不在系统可达范围内、不含凭据，是有意留下的残留：
10 个旧派生项文件（`.drv`，只是构建记录）和 1 个 0 字节的旧构建锁文件（不是商店路径；存储目录对普通命令只读，所以删不掉）。
它们会不会在下次例行垃圾回收时被清走，还没有实测（未经确认）；回收后如果还在，再单独处理。

**另一个待办，交 PMO 决定：是否停用共用钥匙。** 七名成员都用自己的钥匙登录过之后，从身份文件的 `authorizedKeys` 里删掉共用 RSA
那一行，按 26.3 走一遍回填和切换即可；停用后没有自己钥匙的人就登不上了，所以要先确认七个人都验证过。

## 26.5 出问题时怎么退回去

- 钥匙：身份文件每次改动前都留了备份（`/root/identity/identity.json.bak-*`，最近一次 `identity.json.bak-before-k110-20261211-1328`）。
  把备份拷回去，重跑回填、自检、切换。
- 自动登录：已在 2026-12-11 关闭（见 26.4）；要临时打开按 26.4 的步骤操作；或者把系统切回第 47 代（没有自动登录）。
- 最坏情况（钥匙全都不管用）：SSH 只允许公钥登录，只能到机器跟前用控制台和密码登录；密码没有在本卡里改过。

## 26.6 使用与更新规定（Human 的一页，2026-12-12 定）

台式机上的三条规矩：

1. **台式机不做本地构建和编译**——系统更新与日常使用都不触发本地构建与编译；
2. **需要编译的软件都在龙芯笔记本（构建机）上完成构建、打包，并把二进制包分发到分发服务器**；
3. **台式机的软件更新只在每周日 00:00–08:00 进行**（从上游与我们的二进制分发服务器抓取）；其他时间 Human 使用台式机。

四个已定案的细节：

- 更新窗口内有人在用台式机 → **跳过本周**；
- 分发服务器缺某个包的产物 → **该包不更新、等下周**，严格不在台式机本地编译；
- **窗口外没有例外更新**，也不做例外流程；
- **团队成员在台式机上同样不做编译**（日常开发也不在台式机上做）。

不维护带 Google 凭证的 chromium；Chromium 只做纯版本——由笔记本构建、经分发服务器分发，不带任何个人凭证；台式机默认浏览器是 Firefox。

每周会看到什么：周日（更新窗口结束后）的一条记录——更新了什么 / 因有人在用而跳过 / 因缺产物
未更新哪些。机制已上线（周日 00:00–08:00 窗口、无人值守、带审计行与健康检查；首次启用 2026-12-20
的窗口），怎么看结果见 `nixos/unstable-build/RUNBOOK.md` 的「台式机每周日更新」小节。

## 26.7 团队成员操作规范（可照做）

- **台式机上可以做**：只读检查（看日志、查状态、读配置）、不产生构建的测试、使用已发布的软件。
- **台式机上不可以做**：任何会触发本地构建的系统切换或软件安装、进入会编译的开发环境、试用未发布的包。
- **要编译一律到笔记本（构建机）上做**，构建完成后经分发服务器取用。
- **违反时的处理**：立即停下、回退到改动前的状态，并在项目线程里说明经过。
- 更新机制（窗口怎么跑、缺产物怎么判定）已上线（周日 00:00–08:00 窗口、首次启用 2026-12-20）；运行细节见 `nixos/unstable-build/RUNBOOK.md` 的「台式机每周日更新」小节，不在本节重复。

## 26.8 给使用者的一页：每周日更新（首次启用 2026-12-20）

**时间**：每周日 00:00–08:00 自动更新；错过不补跑。

**那天你只需做一件事**：这 8 小时内不要用台式机，最稳的做法是那晚注销；登录着但空闲超过 15 分钟
也算「没人用」，更新照常进行，不过若更新需要重启显示管理器，登录着的会话会被结束、未保存的东西
会丢。如果确实在用，本周自动跳过，没有任何风险，下周日再做。

**那天会发生什么**（无人值守，你不用在场）：
1. 台式机自己检查有没有人在用；
2. 检查当夜发布的包是否齐全——不齐全就等，最多等到 08:00；仍不齐全则本周不更新、等下周；
3. 齐全才切换——切换只取二进制，不在台式机上编译；
4. 切换后做健康检查，不过就自动回到上一代，照常可用。

**怎么确认**：周日早上看一眼状态记录的一行（`/var/lib/loongarch64nix-weekly-update/status`，
`state=updated` 即成功）；或者让团队跑一次预检，看「台式机周更准备情况」那段。

**出问题怎么办**：
- `state=failed`（无论哪种原因）：系统都还在可用的那一代，把这条记录发给团队即可；若写明「已回
  滚」，说明健康检查没过、系统已自动回到上一代；
- 连续两周 `state=skipped_missing`（缺产物未更新）：也告诉团队。

**首次启用的前提**（两项由团队在 2026-12-20 之前确认，未满足则顺延一周）：含更新单元的系统闭包
已发布；按部署形态的演练已通过。

**与手工操作的关系**：手工切换仍走放行脚本；台式机上任何时候都不编译。

各状态含义与排查步骤的细节见运维手册的「台式机每周日更新」小节与 `docs/27-desktop-updates.md`。

## 26.9 第二个浏览器 Chromium

台式机出厂默认的浏览器是 Firefox，系统不会替你改默认浏览器。Chromium 是系统里的第二个浏览器，用不用、要不要在 GNOME「设置 → 默认应用」里把它设成默认，都由你自己决定。

- **怎么确认已经装上**：Chromium 已随 2026-12-20 的这次系统更新装到台式机上。更新完成后，在应用列表里看到名为「Chromium」的图标（蓝色 Chromium 标志）就是已经装好了；如果还没看到，请先确认这次更新是否已经完成（见上一节「每周日更新」里的「怎么确认」），不要把它当成需要手动下载安装。
- **怎么启动**：在应用列表里点「Chromium」图标；或按 Super 键（键盘上的窗口键）打开搜索，输入 Chromium 后回车。不需要打开终端，也不需要加任何参数。如果打开时出错或启动不了，把看到的现象告诉团队即可。
- **怎么选默认浏览器**（不改就一直是 Firefox）：
  1. 打开「设置」（应用列表里或屏幕右上角的菜单里都有）→「默认应用」；
  2. 找到网页这一项（英文界面是 Web，中文界面显示为「网络」），点它右边的下拉菜单；
  3. 选 Chromium 就把它设为默认浏览器；想保持 Firefox 为默认，这一项不用动。
  选错了随时可以改回来：回到同一个地方，把这一项改回 Firefox。
- **沙箱**：Chromium 以普通用户身份运行，沙箱保持开启；从应用列表直接启动即可，不需要加 `--no-sandbox` 之类的绕过参数，也不需要额外设置。
- **更新**：随每周日的系统更新一起更新，不单独更新；不需要另外下载，也没有单独的安装包要保留。
