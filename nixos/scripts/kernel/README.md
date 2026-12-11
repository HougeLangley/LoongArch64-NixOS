# 内核（#83）在龙芯台式机上用到的脚本

都是 2026-12-10/11 在台式机 192.168.50.14（root）上手工打通内核构建、部署、对照时用的；路径按当时的目录写死
（/root/nixos-git 是部署树，/root/k83-evidence 放证据），换机器要改。完整说明见 `docs/19-kernel.md`。

| 脚本 | 作用 |
|---|---|
| `build-chain.sh` | 先编内核包（`.#linux-kernel-org`），成功后自动编系统闭包；日志 /root/k83-kernel.log、/root/k83-sys.log |
| `verify-build-output.sh` | 挂一个看守：内核构建一结束就读产物 `.config` 的关键项、体积、模块数，写 /root/k83-verify.log |
| `benchmark-cooled-protocol.sh` | 新旧内核同口径基准：等系统安静、每项前冷却 60 秒，测 7z 单/多线程、`cyclictest`、Electron GPU 进程与 WebGL；在当前启动的内核上跑，结果写 /root/k83-evidence/bench-<内核>.txt |
| `benchmark-ab-first-pass.sh` | 上一版口径（开机 1 分钟后直接测），留着做对照，结论以冷却口径为准 |
| `rollback-entry-7.3.7.sh` | 一键重加 7.3.7 回滚启动项，再把默认项切回 7.3.8（不重启） |
| `protect-rollback-entry.sh` | 给回滚用的系统闭包和 7.3.7 内核加 GC 根，防止被垃圾回收 |
| `watch-desktop-state.sh` | 每 5 分钟记录内核版本、系统代次、DSH 桌面是否在位、回滚项是否在、系统状态、`la_ow_syscall` 模块是否已加载，只在变化时写一行；有情况时行首「!! 告警」并往系统日志写一条错误级别记录。`--once` 只看一次并打到标准输出（退出码 0 正常 / 31 模块未加载 / 32 系统状态不是 running），夜间巡检经 ssh 调的就是它 |
| `check-kernel-update.sh` | 查 kernel.org 最新稳定版，与配方里的版本比对；有新版醒目提示，取不到数据明说「取不到」。只检查、不下载、不改配方、不升级。`--json` 给巡检用；`--releases 文件或网址` 换一份数据（测试用）。退出码 0 已是最新 / 10 同系列有新补丁版 / 11 上游进了新系列 / 20 取不到 / 2 用法错误 |
| `kernel-line-checks.sh` | （库，不单独运行）夜间巡检 `nixos/cache-node/check-updates.sh` 在运行时加载它：跑上面两项检查，结果写状态目录的 `kernel-update.json`、`desktop-state.json`，有情况发告警（系统日志；配了告警脚本就同时调用）。经 ssh 把看守脚本喂给台式机只读地跑，不往台式机装任何东西 |
| `test-check-kernel-update.sh` | 自测夹具：模拟数据覆盖「有新版 / 没有新版 / 取不到（四种原因）」，并核对它只检查不改动 |
| `test-watch-desktop-state.sh` | 自测夹具：替身目录模拟模块已加载 / 未加载、系统状态正常 / 异常；验证 `--once` 的输出与退出码、循环模式只在变化时写一行 |
| `test-kernel-line-patrol.sh` | 自测夹具：用假的 nvchecker / ssh / logger 把巡检脚本端到端跑五种夜晚（正常、有新版且模块未加载、上游一条都没查到、个别条目没查到、库里文件缺失）；没有 python3 的机器上会跳过依赖 python3 的两段并写明原因 |
| `apps-headless-launch-test.sh` | 无头 Xvfb 里分别启动微信 / QQ（临时 HOME，不碰用户数据），各等 25 秒看进程是否存活并抓一帧——确认旧世界 ABI 的程序在新内核上能启动 |

注意：`cyclictest` 在 `-q` 且不带 `-h` 时不输出任何汇总行，脚本里要带 `-h <微秒>`；`bootctl set-default` 要用条目文件名
（`nixos-<哈希>.conf`），不是 `nixos-generation-<号>.conf`；只启动一次的实验用 `bootctl set-oneshot`。

自测（都不碰系统；2026-12-11 的通过数：工作机 56 / 23 / 62，台式机 47 / 23 / 25，笔记本 47 / 23 / 62）：

```bash
bash nixos/scripts/kernel/test-check-kernel-update.sh
bash nixos/scripts/kernel/test-watch-desktop-state.sh
bash nixos/scripts/kernel/test-kernel-line-patrol.sh
```

升级内核的逐项清单见 `docs/19-kernel.md` 的 19.8，两项自动检查的说明见 19.9。
