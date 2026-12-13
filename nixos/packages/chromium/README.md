# chromium 子 flake

## 上游更新时的自助维护（五步）

1. 改 `flake.nix` 里的上游版本/来源（nixpkgs rev 或 Chromium 版本号）。
2. 取到新版本源码树后：`./check-patches.sh <源码树路径>`
   （几分钟内报出哪支补丁不再适用、偏移多少；这是开窗流程里 open 之后、start 之前的一步）
   源码包的取法见 `docs/18-chromium.md` 的开窗手册：构建启动后源码即在商店。
3. 修 rejects（rebase 补丁、必要时改代码），重跑到全部「可应用」。
4. `nix build --dry-run .#chromiumLoong` 确认只有 Chromium 相关待建。
5. 用 `build-window.sh` 开窗重编（手册见 `docs/18-chromium.md` §18.10.1），完成后按启用手册发布。

- `chromiumLoong`：带 LoongArch 补丁的 Chromium。默认沙箱构建必成功（`ccache-guard.sh` 在缓存目录不可写时自动禁用 ccache）；关沙箱构建只允许有人值守并跑前跑后核对 `/dev/null` 等核心设备节点，细节见 `docs/18-chromium.md` §18.11。

- 沙箱验收：`sudo ./verify-sandbox.sh <包装层产物商店路径> [助手路径] [超时秒]`（非 root headless 不带 --no-sandbox；PASS=退出 0+有 DOM+无 seccomp 拒绝；对照组带 --no-sandbox；临时助手副本用完即删）。
