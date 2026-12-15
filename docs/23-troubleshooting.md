# 23. 排错速查表：看到什么现象、实际是什么、现在怎么办

> 写给这台机器的使用者（Human）自己：出问题先用这张表「认现象」，认出是哪一类再点进对应的文档章节照做，
> 不要凭感觉往错误方向排查（比如把凭证问题当成浏览器坏了、把缓存延迟当成网络坏了）。
> 每行四项：看到什么现象、实际是什么问题、现在怎么办、详细说明在哪个文档的哪一节。
> 内容全部出自已有文档；表里没收录的现象，再查 [`00-overview.md`](00-overview.md) §9 排错索引。
> 最后更新：2026-12-15。

## 台式机：桌面与应用

| 看到什么现象 | 实际是什么 | 现在怎么办 | 详细位置 |
|---|---|---|---|
| 双击 DSH 桌面停在启动失败页 | 桌面应用只用随包内核（2026-12-11 起），与「这台机器执行过 `npm update -g @deepseek-ai/dsh`」无关 | 看桌面日志里内核进程入口是否指向包内 `resources/dsh`；仍起不来按文档排查 | [`20-dsh-desktop.md`](20-dsh-desktop.md) §20.9、[`21-known-issues.md`](21-known-issues.md) §21.6（已关闭） |
| 桌面应用「设置 → 模型」右侧内容区整片空白、无法新增模型配置 | 桌面应用 deepseek-harness-desktop 0.34.0（随包内核 0.2.3-alpha.2）的已知缺陷，调查中。确认：与台式机截图现象一致（设置 → 模型右侧整片空白）；应用日志无相关报错属预期。只影响新增/修改模型配置，已配置的模型与会话不受影响；笔记本上 npm 全局的 0.3.0-rc.2 同一页正常 | 暂无临时办法，等修复；计划随 2026-12-20 的系统更新修复 | [`21-known-issues.md`](21-known-issues.md) §21.15 |
| 插图区域出现雪花噪点（历史现象） | 曾因 Electron 43.7.7 的 GPU 进程在 Wayland 下启动即崩、退回软件渲染；**已本地修复（2026-12-11）**：默认改走 X11 后端，GPU 加速保留 | 若再现此现象，先确认桌面包版本，再按维护指引检查启动参数 | [`21-known-issues.md`](21-known-issues.md) §21.1（已修复）、[`20-dsh-desktop.md`](20-dsh-desktop.md) §20.8 |
| 想找「带 Google 登录」的 chromium，或台式机菜单里 Chromium（Google 登录）入口不见了 | 带凭证的版本已于 2026-12-11 彻底放弃并全部删除；台式机默认浏览器是 Firefox | 不要再找；需要浏览器用 Firefox，需要常规 chromium 从二进制缓存安装 | [`21-known-issues.md`](21-known-issues.md) §21.3、[`18-chromium.md`](18-chromium.md) |
| 常规 chromium 启动就崩（SIGILL，或装了沙箱助手后子进程被杀） | 龙芯移植版的沙箱问题：带沙箱启动崩在取沙箱路径（SIGILL），setuid 助手装上后 seccomp-BPF 层又杀沙箱子进程 | 装 setuid 沙箱助手并加 `--disable-seccomp-filter-sandbox` 启动（保留第一层沙箱）；真正的修法在移植版的 seccomp 策略 | [`21-known-issues.md`](21-known-issues.md) §21.10、[`../nixos/scripts/chromium/README.md`](../nixos/scripts/chromium/README.md)「已知问题」一节 |
| 微信 / QQ 启动报 `GLIBC_2.27 not found` | 旧世界 ABI 应用没有走 liblol 兼容加载器（自己敲了二进制路径） | 从应用菜单里启动（菜单项已接好兼容层） | [`00-overview.md`](00-overview.md) §8.6 与 §9 |
| 微信后台每约 30 分钟连崩 5 次识字进程（wxocr）、留 core | 旧世界兼容层经 liblol 预加载走新世界 libc 的线程退出路径冲突；发生在子任务结束时，功能正常 | 图片文字提取实测正常（2026-12-12），聊天不受影响；崩溃记录由保留上限兜底，暂不修复 | [`21-known-issues.md`](21-known-issues.md) §21.11 |
| 换显示器或换机器后黑屏、显示器提示「无信号 / 超出范围」 | caelestia 变体的显示器模式写死为 `HDMI-A-1 / 2560x1440@144`，与你的显示器不符 | 先按 `@120` 降刷新率试；按自己显示器的输出名与时序改配方里那一行；黑屏后的三种恢复方法在文档里 | [`07-caelestia-build.md`](07-caelestia-build.md)「显示器配置（必读）」、[`21-known-issues.md`](21-known-issues.md) §21.7 |
| 重启后进不了桌面 / 机器断网失联 | 启动项或网络配置问题，机器本身多半没坏 | 屏幕亮：`Ctrl+Alt+F3` 切文本终端登录后回退；黑屏死机：长按电源，启动菜单选旧代次 | [`17-gnome.md`](17-gnome.md) §17.6（恢复流程） |

## 台式机：登录与系统维护

| 看到什么现象 | 实际是什么 | 现在怎么办 | 详细位置 |
|---|---|---|---|
| SSH 登录提示 `Permission denied (publickey)`，用的是 ed25519 密钥 | 本机 OpenSSH 的 hostbound 校验与 ed25519 不兼容（RSA 正常） | 改用 RSA 密钥登录：`ssh -i ~/.ssh/id_rsa user@<机器IP>`；或给账号补一把 RSA 公钥 | [`00-overview.md`](00-overview.md) §6.1、[`21-known-issues.md`](21-known-issues.md) §21.5 |
| 开机菜单里 7.3.7 回滚项或旧代次不见了 | 启动菜单上限 10 项，清理旧代次时会连带删掉旧内核入口 | 需要一个可用回滚项时，按文档里的方法用「当前配置 + 旧内核配方」重建（全部命中缓存，约半分钟）；以后清理代次前先确认留下一个可用回滚代 | [`19-kernel.md`](19-kernel.md) §19.7.5 |
| 切换系统时被「放行门槛」拒绝（提示没有放行记录，或提示锁被别人占着） | 保护机制在正常工作：这个系统闭包没有「试启动通过」的登记，或正有另一个部署操作在跑 | 先对要切换的闭包做试启动并登记放行，再切换；锁被占就按提示查是谁、等对方结束；故障恢复用 bypass 并必须写原因留痕 | [`22-deploy-gate.md`](22-deploy-gate.md) |

切换后自己的登录账户不见了（2026-12-12 实例）：

- **现象**：登录时找不到自己的账户；/home 下自己的家目录属主显示为「未知」；系统里只剩公开默认账户。
- **原因**：切换所用的源码副本没有带上本地身份回填——账户信息不在公开仓库里，是各机器本地回填的。
- **处置步骤**：① 只读核对运行系统的账户与机器上的身份文件；② 在部署用的源码副本上重新套用本地
  身份并通过身份检查；③ 重新走放行与切换；④ 核对自己的账户回到系统里、公钥在位。
- **预防**：放行脚本已加的两道检查（同步后自动重新回填、放行前身份检查）；切换后的核对清单必须
  包含「本人账户在位」，不能只看「有个普通用户在」。放行与身份机制见 [`22-deploy-gate.md`](22-deploy-gate.md)。

**C. ed25519 密钥 SSH 登录被拒：不是服务端配置（2026-12-13 调查）**

- 服务端：两台机器 OpenSSH 10.6p2；`sshd -T` 的 PubkeyAcceptedAlgorithms 含 `ssh-ed25519`、AuthorizedKeysFile 含 `/etc/ssh/authorized_keys.d/%u`；后者文件 444 root:root（构建机 1 把、台式机 9 把），目录 755；仓库 `networking.nix` 未限制算法，`users.nix` 走 `openssh.authorizedKeys.keys`，无 Match/AuthorizedKeysCommand。
- 客户端：本地 ed25519 私钥带口令且 BatchMode 无 agent → `ssh -vvv` 显示 `Server accepts key` 后 `sign_and_send_pubkey` 无法签名（`we did not send a packet`），服务端只记 `Connection closed by authenticating user … [preauth]`——与 21.5 现象一致。台式机 journal 同时有多条 `Accepted publickey … ED25519`，说明服务端接受 ed25519。
- 只读复现：`ssh -o IdentitiesOnly=yes -i <ed25519 私钥> -vvv root@<机器> true`，看是否停在 `sign_and_send_pubkey`；`ssh-keygen -y -P '' -f <私钥>` 可判断私钥是否带口令（报 incorrect passphrase 即带口令）。
- 结论与建议：不改服务端配置；带口令的 ed25519 私钥先 `eval $(ssh-agent)` + `ssh-add`（或改免口令密钥）再登录；新机器接入时确认身份回填把 ed25519 公钥也写进 authorized_keys（构建机目前只有 1 把、非 ed25519）；旧 liveUSB 客户端用 OpenSSH ≥10 复测。
- 复查条件：新机器接入、客户端 OpenSSH 变化、或私钥带口令时按上面只读命令复查；- 构建机补充核对（2026-12-13 第二轮）：构建机两处 authorized_keys（/root/.ssh/authorized_keys
  与 /etc/ssh/authorized_keys.d/root）当时都只有 ssh-rsa——「ed25519 被拒」最直接的原因就是
  服务器上没装这把 ed25519 公钥。装键走身份文件（authorizedKeys 加 ed25519 条目 → 重新套用），
  不要手工改机器上的 authorized_keys。
仍无法在不改配置前提下做端到端 ed25519 正向复现（需把测试公钥装入 authorized_keys，按规则不允许）。

## 笔记本与夜间管线：构建、缓存与告警

| 看到什么现象 | 实际是什么 | 现在怎么办 | 详细位置 |
|---|---|---|---|
| Chromium 重编窗口 `start` 之后 5 支夜间定时器又变成 active（`status` 显示窗口已被自动收窗） | 构建单元秒败，OnFailure 触发恢复单元把定时器全部恢复；本次根因是单元 ExecStart 写了 `/bin/bash`（这台机器没有该路径），脚本已修（主线 2b50927：真实解释器路径 + 启动后 3 秒核对，未起来即明确报错） | 看 `journalctl -u chromium-build --no-pager \| tail` 与 `build-window.sh status` 确认；修正原因后重新 `open` → `start`；**开窗后与每次跟跑都必须用 status 确认 5 支定时器为 inactive** | [`18-chromium.md`](18-chromium.md) §18.10.1、[`build-window.sh`](../nixos/unstable-build/build-window.sh) |
| 周日 18:00 后收到「周更失败」告警，但系统看起来已切到新代次 | 周更单元自身文件也变了，switch-to-configuration 重启它造成假失败（2026-12-13 实例：SIGTERM → 第二次运行撞瞬态单元 exit 1；系统实际已切到第 40 代）。2026-12-13 修复后该单元在切换期间不再被重启/停止，此情形不会再出现 | 判读：看 `/run/current-system` 与 `systemctl status loongarch64nix-update`——代次已前进、新单元在位即实际成功；处置：`systemctl reset-failed loongarch64nix-update` 清掉失败标记即可 | 本节与 [`modules/cache-node.nix`](../modules/cache-node.nix) 内注释 |
| 刚发布的新包，一小时内在这台机器上拉取提示「路径无效 / not valid」，但别的机器、用 curl 查都正常 | Nix 把「缓存里查不到」的结果在本地缓存了一小时（查询负缓存），不是网络问题也不是签名问题 | 确认没有 nix 进程在跑时，删掉 `~/.cache/nix/binary-cache-v8.sqlite` 再试；或换一台没参与构建的机器验证。本项目的机器已把负缓存设为 60 秒（已入库，生效以各机器切换为准），请以发布脚本末尾的「narinfo HTTP 200 + 签名」为完成标志再拉 | [`13-binary-cache.md`](13-binary-cache.md) §13.10、[`20-instant-update.md`](20-instant-update.md) §20.9 |
| 状态页出现失败记录，或收到一条构建失败告警 | 管线按设计发现了失败，告警链路在正常工作 | 按运行手册走「发现 → 诊断 → 修复 → 定向重跑 → 验证 → 发布」；里面有常见失败速查。告警经团队自用的 ntfy 私有频道触达（演练已验证） | [`../nixos/unstable-build/RUNBOOK.md`](../nixos/unstable-build/RUNBOOK.md)、[`15-unstable.md`](15-unstable.md) §15.19 |
| 笔记本电脑夜里掉线后，早上发现夜间构建没跑、也没有任何告警 | 整条管线都在笔记本上，它离线时定时任务不跑，「没有告警」和「一切正常」看起来一样 | 人工看一下状态页更新时间；分发服务器上的失联检查会经同一 ntfy 频道报警（触达演练已验证） | [`15-unstable.md`](15-unstable.md) §15.19 |

代构建的闭包在目标机上要本地编译（台式机周更被拒 / 完整性校验报缺失）——两则（2026-12-13 实例）：
**A. 身份错位：代构建时套了构建机自己的身份**
- **现象**：台式机周更被放行脚本以「会落到本地编译」拒绝，或发布后完整性校验报缺失。
- **原因**：发布作业在笔记本上代构建台式机闭包时，套的是笔记本自己的身份回填——目标机视角里
  依赖身份文件的那部分派生哈希都不同（今晚的实例里，台式机视角有 211 个派生需要本地构建；
  修复已在主线 cc7e268：两份身份显式传路径、每次套用前恢复主线、产物断言——闭包里
  authorized_keys.d/<用户> 的密钥行数等于身份文件条数、无占位用户文件）。
- **诊断**（只读对照求值，四步都是只读；临时副本不碰真实树，对照完删除）：① 构建机
  `git -C /srv/loongarch64nix-src archive <同一提交> nixos | tar -x -C <临时目录>` ＋ `bash
  nixos/scripts/apply-local-identity.sh <临时目录>/nixos /root/identity/desktop-identity.json`（脚本
  从主线取）；② 构建机 `nix eval --raw "path:<临时目录>/nixos#nixosConfigurations.<属性>.config.system.build.toplevel"`；
  ③ 目标机 `nix eval --raw "/root/nixos-git/nixos#nixosConfigurations.<属性>.config.system.build.toplevel"`；
  ④ 两边输出应是同一个商店路径，不同 → 身份或属性错位；属性从 `nixos/deploy-attr.txt` 取。
- **处置与预防**：按主线修复后的发布作业重建；发布后从台式机视角 dry-run（`nixos-rebuild dry-build
  --flake /root/nixos-git/nixos#loongarch64`）必须 0 个待建。
**B. 属性错位：构建了并存备选的配置**
- **现象**：同上（周更被拒 / 完整性校验报缺失），但两份闭包哈希不同是因属性不一致。
- **原因**：发布作业构建的是「并存备选」的属性 loongarch64-heavy，而台式机实际部署的是
  loongarch64（修复已在主线 4434e77：属性名唯一出处 `nixos/deploy-attr.txt`；发布作业构建前断言
  放行脚本默认 DEPLOY_ATTR 与周更单元 FLAKE_ATTR 一致，不一致/缺失/非法即构建前失败；周更单元
  文件存在时才校验，其运行时读取同一出处随周更单元那张卡落地）。
- **诊断**：核对目标机放行审计里的切换命令实际使用的属性，与发布作业构建的属性。
- **处置与预防**：同 A（修复后重建＋目标机视角 dry-run 0 个待建）。
两条共用结论：**替谁构建，就用谁实际部署的入口（身份、属性等本地输入）；完整性/可替代性检查要从目标机的视角做**。机制细节见 docs/13 §13.2.1 与 docs/22，不在本节重复。

**A. 判据量错了东西：台式机被放行脚本拒绝（理由是需要本地构建，但分发服务器上其实齐全）／周更记缺产物若干、每周跳过，但包都在**（2026-12-13 修复）

- **现象**：台式机周更被放行脚本拒绝，理由是「需要本地构建」；或周更记「缺产物若干、每周跳过」——但
  分发服务器上这些包其实齐全。
- **原因**：「会不会落到本地编译」的判据曾用 `nixos-rebuild dry-build` 的派生级「will be built」
  清单——它对任何没从头构建过这套配置的机器永远不会是 0（列的是禁止替代的构建期小件与允许替代
  的系统级派生），而运行时闭包在分发服务器上其实齐全、`--max-jobs 0` 下无需构建。
- **诊断**：派生级清单永远非空——在目标机上取一次基线即可识破；用路径级命令复核：
  `nix build --dry-run --no-link <闭包路径>`，看输出是否含「don't know how to build these paths」
  （拦截时退出码仍是 0，不要只看退出码）。
- **处置与预防**：判据已是路径级（放行脚本与周更单元均已改）；新判据上线前先在目标机取基线。

**B. 同一批包被编了两遍、段记录的剩余数对不上：每周垃圾回收删掉刚编的输出**（2026-12-13 修复）

- **现象**：夜间管线把同一批包编了两遍；段记录表现为「尝试 72 / 成功 72 / 剩余 65」，对不上。
- **原因**：每周垃圾回收落在夜间段窗口内，删掉刚编出来的输出，下一段重编（实为 59 个输出被回收
  后回到待编）。
- **诊断**：对照 `segments.jsonl` 与 `state.jsonl` 里同一包的两次 ok 与输出路径、journal 里垃圾
  回收的删除清单。
- **处置与预防**：成功构建的输出已建 GC 根（run.py）；回收单元在夜间构建进行中（锁被持有或任一
  夜间段单元 active/activating/reloading）会跳过并留日志（gc.sh）。回收机制见 docs/13 的长期机制表。

构建机的 /dev/null 变成普通文件：关沙箱的构建在 setup 阶段报 `/dev/null: Permission denied`
（2026-12-13 实例）：

- **现象**：关沙箱的构建（如 `nix build --option sandbox false` 的实验构建）在 stdenv 的 setup 阶段失败，报
  `/dev/null: Permission denied`。
- **实际是什么**：构建机的 /dev/null 不是设备节点而是一个 27 字节的普通文件——之前某次关沙箱的
  实验构建把宿主机的设备节点破坏成了普通文件。任何不在 Nix 沙箱里、以非 root 身份运行的程序都
  写不了 /dev/null；沙箱内构建不受影响，所以常规构建一直正常、不易发现。
- **怎么办**（root，不留 /dev/null 不存在的窗口）：python 里 `os.unlink` 后立即 `os.mknod("/dev/null",
  0o666|S_IFCHR, os.makedev(1, 3))`；核对 `stat -c "%F %A %t:%T"` ＝ crw-rw-rw- 1:3，并以构建用户写一次确认。
- **详细位置**：登记见已知问题 21.12；防复发靠预检的「核心设备节点」检查（将随预检下发，以主线是否已含为准）。

夜间某段「构建全部成功、但增量发布没传完」：段单元 Result=timeout、分发服务器缺这批包
（2026-12-13 实例）：

- **现象**：段单元 Result=timeout（退出状态 15）、rsync 报 255、告警「构建服务以 timeout 结束」；
  分发服务器上缺这批包的 narinfo（本地签名缓存里有）。
- **实际是什么**：发布与构建共用段单元的 5 小时硬上限——构建越久留给发布的时间越少（2026-12-13
  第 2 段：构建 234 分钟后发布 66 分钟被杀，索引步没传完；当天手工补发布后复核 108/108 在位）。
- **怎么办**：主线已把段末发布拆成独立单元（loongarch64nix-unstable-publish-segment，自己的
  6 小时上界；段脚本写标记后 --no-block 触发），之后会自动补传；紧急止血可按段脚本的发布步骤做
  一次手工补发布（独立瞬态单元、超时放宽、不带签名密钥、避开夜间段）。
- **详细位置**：段流程见 docs/15 对应章节；「段末发布独立单元」条目见运维手册（以主线为准）。

## 装机与重装（liveUSB）

| 看到什么现象 | 实际是什么 | 现在怎么办 | 详细位置 |
|---|---|---|---|
| liveUSB 上装 Nix 报 `No space left on device` | liveUSB 的根分区只有 256 MiB | 先 `mount -t tmpfs -o size=32g tmpfs /nix` 再装；注意 `/nix` 是内存盘，重启就没了 | [`00-overview.md`](00-overview.md) §3 |
| 重装后从别的机器 SSH 提示主机密钥变了 | 重装生成了新主机密钥，属正常 | 在发起连接的机器上 `ssh-keygen -R <机器IP>` 清掉旧指纹 | [`00-overview.md`](00-overview.md) §9 |
