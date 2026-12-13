# chromium 子 flake

## 上游更新时的自助维护（五步）

1. 改 `flake.nix` 里的上游版本/来源（nixpkgs rev 或 Chromium 版本号）。
2. 补丁打不上时，构建会在补丁阶段（下载源码之后、开始编译之前，十几分钟内）就失败——
   此时取商店里的源码树跑 `./check-patches.sh <源码树路径>` 定位是哪支、偏移多少，
   修好（第 3 步）后 close 再重开窗；上游更新后也可先于开窗做一次预检。
   取法（待 12-15 周二 14:50 实测后回填）：商店里那批 `<哈希>-source` 输出中
   主源码包是最大的一个——`ls -Sd /nix/store/*-source | head -1`。
3. 修 rejects（rebase 补丁、必要时改代码），重跑到全部「可应用」。
4. `nix build --dry-run .#chromiumLoong` 确认只有 Chromium 相关待建。
5. 用 `build-window.sh` 开窗重编（手册见 `docs/18-chromium.md` §18.10.1），完成后按启用手册发布。

- `chromiumLoong`：带 LoongArch 补丁的 Chromium。默认沙箱构建必成功（`ccache-guard.sh` 在缓存目录不可写时自动禁用 ccache）；关沙箱构建只允许有人值守并跑前跑后核对 `/dev/null` 等核心设备节点，细节见 `docs/18-chromium.md` §18.11。

- 沙箱验收：`sudo ./verify-sandbox.sh <包装层产物商店路径> [助手路径] [超时秒]`（非 root headless 不带 --no-sandbox；PASS=退出 0+有 DOM+无 seccomp 拒绝；对照组带 --no-sandbox；临时助手副本用完即删）。
