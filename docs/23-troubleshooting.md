# 23. 排错速查表：看到什么现象、实际是什么、现在怎么办

> 写给这台机器的使用者（Human）自己：出问题先用这张表「认现象」，认出是哪一类再点进对应的文档章节照做，
> 不要凭感觉往错误方向排查（比如把凭证问题当成浏览器坏了、把缓存延迟当成网络坏了）。
> 每行四项：看到什么现象、实际是什么问题、现在怎么办、详细说明在哪个文档的哪一节。
> 内容全部出自已有文档；表里没收录的现象，再查 [`00-overview.md`](00-overview.md) §9 排错索引。
> 最后更新：2026-12-11。

## 台式机：桌面与应用

| 看到什么现象 | 实际是什么 | 现在怎么办 | 详细位置 |
|---|---|---|---|
| 双击 DSH 桌面停在启动失败页 | 桌面应用只用随包内核（2026-12-11 起），与「这台机器执行过 `npm update -g @deepseek-ai/dsh`」无关 | 看桌面日志里内核进程入口是否指向包内 `resources/dsh`；仍起不来按文档排查 | [`20-dsh-desktop.md`](20-dsh-desktop.md) §20.9、[`21-known-issues.md`](21-known-issues.md) §21.6（已关闭） |
| 插图区域出现雪花噪点（历史现象） | 曾因 Electron 43.7.7 的 GPU 进程在 Wayland 下启动即崩、退回软件渲染；**已本地修复（2026-12-11）**：默认改走 X11 后端，GPU 加速保留 | 若再现此现象，先确认桌面包版本，再按维护指引检查启动参数 | [`21-known-issues.md`](21-known-issues.md) §21.1（已修复）、[`20-dsh-desktop.md`](20-dsh-desktop.md) §20.8 |
| 想找「带 Google 登录」的 chromium，或台式机菜单里 Chromium（Google 登录）入口不见了 | 带凭证的版本已于 2026-12-11 彻底放弃并全部删除；台式机默认浏览器是 Firefox | 不要再找；需要浏览器用 Firefox，需要常规 chromium 从二进制缓存安装 | [`21-known-issues.md`](21-known-issues.md) §21.3、[`18-chromium.md`](18-chromium.md) |
| 常规 chromium 启动就崩（SIGILL，或装了沙箱助手后子进程被杀） | 龙芯移植版的沙箱问题：带沙箱启动崩在取沙箱路径（SIGILL），setuid 助手装上后 seccomp-BPF 层又杀沙箱子进程 | 装 setuid 沙箱助手并加 `--disable-seccomp-filter-sandbox` 启动（保留第一层沙箱）；真正的修法在移植版的 seccomp 策略 | [`21-known-issues.md`](21-known-issues.md) §21.10、[`../nixos/scripts/chromium/README.md`](../nixos/scripts/chromium/README.md)「已知问题」一节 |
| 微信 / QQ 启动报 `GLIBC_2.27 not found` | 旧世界 ABI 应用没有走 liblol 兼容加载器（自己敲了二进制路径） | 从应用菜单里启动（菜单项已接好兼容层） | [`00-overview.md`](00-overview.md) §8.6 与 §9 |
| 微信聊天正常，但后台每约 30 分钟连崩 5 次识字进程（wxocr）、留 core | 旧世界兼容层经 liblol 预加载走新世界 libc 的线程退出路径冲突；微信图片识字大概率不可用 | 聊天不受影响可正常用；截图识字暂不可依赖；core 堆积已由保留上限兜底，等修复方案 | [`21-known-issues.md`](21-known-issues.md) §21.11 |
| 换显示器或换机器后黑屏、显示器提示「无信号 / 超出范围」 | caelestia 变体的显示器模式写死为 `HDMI-A-1 / 2560x1440@144`，与你的显示器不符 | 先按 `@120` 降刷新率试；按自己显示器的输出名与时序改配方里那一行；黑屏后的三种恢复方法在文档里 | [`07-caelestia-build.md`](07-caelestia-build.md)「显示器配置（必读）」、[`21-known-issues.md`](21-known-issues.md) §21.7 |
| 重启后进不了桌面 / 机器断网失联 | 启动项或网络配置问题，机器本身多半没坏 | 屏幕亮：`Ctrl+Alt+F3` 切文本终端登录后回退；黑屏死机：长按电源，启动菜单选旧代次 | [`17-gnome.md`](17-gnome.md) §17.6（恢复流程） |

## 台式机：登录与系统维护

| 看到什么现象 | 实际是什么 | 现在怎么办 | 详细位置 |
|---|---|---|---|
| SSH 登录提示 `Permission denied (publickey)`，用的是 ed25519 密钥 | 本机 OpenSSH 的 hostbound 校验与 ed25519 不兼容（RSA 正常） | 改用 RSA 密钥登录：`ssh -i ~/.ssh/id_rsa user@<机器IP>`；或给账号补一把 RSA 公钥 | [`00-overview.md`](00-overview.md) §6.1、[`21-known-issues.md`](21-known-issues.md) §21.5 |
| 开机菜单里 7.3.7 回滚项或旧代次不见了 | 启动菜单上限 10 项，清理旧代次时会连带删掉旧内核入口 | 需要一个可用回滚项时，按文档里的方法用「当前配置 + 旧内核配方」重建（全部命中缓存，约半分钟）；以后清理代次前先确认留下一个可用回滚代 | [`19-kernel.md`](19-kernel.md) §19.7.5 |
| 切换系统时被「放行门槛」拒绝（提示没有放行记录，或提示锁被别人占着） | 保护机制在正常工作：这个系统闭包没有「试启动通过」的登记，或正有另一个部署操作在跑 | 先对要切换的闭包做试启动并登记放行，再切换；锁被占就按提示查是谁、等对方结束；故障恢复用 bypass 并必须写原因留痕 | [`22-deploy-gate.md`](22-deploy-gate.md) |

## 笔记本与夜间管线：构建、缓存与告警

| 看到什么现象 | 实际是什么 | 现在怎么办 | 详细位置 |
|---|---|---|---|
| 刚发布的新包，一小时内在这台机器上拉取提示「路径无效 / not valid」，但别的机器、用 curl 查都正常 | Nix 把「缓存里查不到」的结果在本地缓存了一小时（查询负缓存），不是网络问题也不是签名问题 | 确认没有 nix 进程在跑时，删掉 `~/.cache/nix/binary-cache-v8.sqlite` 再试；或换一台没参与构建的机器验证。本项目的机器已把负缓存设为 60 秒（已入库，生效以各机器切换为准），请以发布脚本末尾的「narinfo HTTP 200 + 签名」为完成标志再拉 | [`13-binary-cache.md`](13-binary-cache.md) §13.10、[`20-instant-update.md`](20-instant-update.md) §20.9 |
| 状态页出现失败记录，或收到一条构建失败告警 | 管线按设计发现了失败，告警链路在正常工作 | 按运行手册走「发现 → 诊断 → 修复 → 定向重跑 → 验证 → 发布」；里面有常见失败速查。告警经团队自用的 ntfy 私有频道触达（演练已验证） | [`../nixos/unstable-build/RUNBOOK.md`](../nixos/unstable-build/RUNBOOK.md)、[`15-unstable.md`](15-unstable.md) §15.19 |
| 笔记本电脑夜里掉线后，早上发现夜间构建没跑、也没有任何告警 | 整条管线都在笔记本上，它离线时定时任务不跑，「没有告警」和「一切正常」看起来一样 | 人工看一下状态页更新时间；分发服务器上的失联检查会经同一 ntfy 频道报警（触达演练已验证） | [`15-unstable.md`](15-unstable.md) §15.19 |

## 装机与重装（liveUSB）

| 看到什么现象 | 实际是什么 | 现在怎么办 | 详细位置 |
|---|---|---|---|
| liveUSB 上装 Nix 报 `No space left on device` | liveUSB 的根分区只有 256 MiB | 先 `mount -t tmpfs -o size=32g tmpfs /nix` 再装；注意 `/nix` 是内存盘，重启就没了 | [`00-overview.md`](00-overview.md) §3 |
| 重装后从别的机器 SSH 提示主机密钥变了 | 重装生成了新主机密钥，属正常 | 在发起连接的机器上 `ssh-keygen -R <机器IP>` 清掉旧指纹 | [`00-overview.md`](00-overview.md) §9 |
