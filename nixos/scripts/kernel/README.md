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
| `watch-desktop-state.sh` | 每 5 分钟记录内核版本、系统代次、DSH 桌面是否在位、回滚项是否在，只在变化时写一行 |
| `apps-headless-launch-test.sh` | 无头 Xvfb 里分别启动微信 / QQ（临时 HOME，不碰用户数据），各等 25 秒看进程是否存活并抓一帧——确认旧世界 ABI 的程序在新内核上能启动 |

注意：`cyclictest` 在 `-q` 且不带 `-h` 时不输出任何汇总行，脚本里要带 `-h <微秒>`；`bootctl set-default` 要用条目文件名
（`nixos-<哈希>.conf`），不是 `nixos-generation-<号>.conf`；只启动一次的实验用 `bootctl set-oneshot`。
