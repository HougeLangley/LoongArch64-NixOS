# chromium 子 flake

- `chromiumLoong`：带 LoongArch 补丁的 Chromium。默认沙箱构建必成功（`ccache-guard.sh` 在缓存目录不可写时自动禁用 ccache）；关沙箱构建只允许有人值守并跑前跑后核对 `/dev/null` 等核心设备节点，细节见 `docs/18-chromium.md` §18.11。

- 沙箱验收：`sudo ./verify-sandbox.sh <包装层产物商店路径> [助手路径] [超时秒]`（非 root headless 不带 --no-sandbox；PASS=退出 0+有 DOM+无 seccomp 拒绝；对照组带 --no-sandbox；临时助手副本用完即删）。
