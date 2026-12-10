# unstable 管线失败处理 Runbook（#81）

目标：构建/发布/保留任一环节失败时，**先被主动告知，再按固定流程在最短时间内定位与修复**。
本文件是团队处理 unstable 失败的标准流程；对应 `docs/15-unstable.md` §15.19。

## 1. 告警长什么样

- 服务端：systemd 服务失败时由 `notify-failure.sh` 写失败台账并（若配置）发 webhook；
  告警内容固定包含：**阶段（build/publish/retention/service）、包名、错误首行、退出码、rev、日志路径、状态页链接**。
- 台账位置（笔记本）：`/srv/unstable-build/failures.jsonl`（结构化）、`/srv/unstable-build/failures.md`（最近 20 条）。
- 状态页（公网）：
  - 构建进度：`https://loongarch64nix.homebrewloongarch64.site/status/unstable-build.md`
  - 失败台账：`https://loongarch64nix.homebrewloongarch64.site/status/unstable-failures.md`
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

## 3. 标准处理流程（发现 → 诊断 → 修复 → 验证 → 发布）

1. **发现**：收到告警（journal/状态页/webhook）→ 打开失败台账确认阶段与包名。
2. **诊断**：
   ```bash
   tail -1 /srv/unstable-build/failures.jsonl            # 最新失败（stage/pkg/error/exit/log）
   tail -50 /srv/unstable-build/logs/<pkg>-<rev8>.log    # 该包完整构建日志
   journalctl -u loongarch64nix-unstable-build.service --since "-30min" | tail -50
   ```
   先区分失败层：eval 错误（缺依赖/平台/unfree）vs build 错误（编译/测试）vs 发布错误（rsync/配额）。
3. **修复**：按 `docs/15 §15.18` 的做法改 `nixos/unstable-build/queue.jsonl` 里该包的 `expr`（或补丁/版本）：
   - eval/平台类：换可用表达式、补平台 patch、或标 B 类放弃；
   - 测试类：`doCheck=false` 定向 override（如 tlottie）；
   - 外部组件缺 API：按上游 packaging 升级对应组件（如 #79 的 wallet-engine patches 仓 commit）；
   - 发布类：清缓存/跑 retention/调 `UNSTABLE_MAX_BYTES` 前先核实配额。
4. **部署**：`nixos-rebuild switch`（queue 由模块 readFile 嵌 store，不 switch 则 nightly 仍用旧表达式）。
5. **定向重跑**（不必等夜间）：
   ```bash
   python3 /srv/unstable-build/run.py --rev "$(cat /etc/nix/loongarch64nix-unstable-rev)" \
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

## 5. 防呆与边界

- 单实例锁（flock）：并发触发不会互相踩踏；
- 永久失败标记（platform/unfree/removed）：默认不再重试，`--retry-permanent` 才强试；
- 告警失败不阻断构建（webhook 超时 10s，异常只记录）；
- 台账最多保留最近 20 条展示（jsonl 追加不删，便于审计）。
