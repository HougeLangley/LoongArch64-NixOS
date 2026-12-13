# Chromium 第二阶段启用手册（desktop.chromiumLoong）

写给操作者：重编完成、沙箱验证通过之后，怎么让台式机真正拿到 Chromium。
开关已预置（`nixos/modules/desktop/chromium-loong.nix`，`desktop.chromiumLoong.enable`
默认 false）。每一步的判据写明，不满足不要进入下一步。
## a. 前提（三条都满足才继续）
1. 重编完成：周二窗口结束后，`nix build --no-link --print-out-paths .#chromiumLoongWrapped`；GC 根在位（防 05:00 回收，见 docs/13 §13.6b）。
   在 `/srv/chromium-build/nixos/packages/chromium` 下有产物路径。
2. 沙箱验证 PASS：
   ```bash
   cd /srv/chromium-build/nixos/packages/chromium
   sudo ./verify-sandbox.sh "$P"
   ```
   `$P` 为第 1 步的产物路径；判据：总结论 PASS（主验非 root 不带 --no-sandbox
   正常、对照带 --no-sandbox 正常）。
## b. 发布包装层产物与全部运行依赖到稳定缓存
按 docs/13 既有即时发布流程（`nixos/cache-node/publish-artifact.sh`，签名在打包机
完成；拒绝名单按 store 路径**哈希**比对，新产物哈希不同，不会误伤）：
```bash
P=$(cd /srv/chromium-build/nixos/packages/chromium && nix build --no-link --print-out-paths .#chromiumLoongWrapped)
nix-store -qR "$P" > /root/chromium-paths.txt
sudo /srv/chromium-build/nixos/cache-node/publish-artifact.sh \
  --cache stable --paths-file /root/chromium-paths.txt
```
- 闭包应覆盖开关打开后进闭包的所有路径（包装层、sandbox 输出、desktop-entry 的
  构建期输入）；desktop-entry 本身是台式机侧新建的小派生，不在本次发布范围，属正常。
- 发布后核对（全绿才继续）：
  ```bash
  cd /srv/chromium-build/nixos/packages/chromium
  sudo ./check-published.sh "$P" https://loongarch64nix.homebrewloongarch64.site/cache
  ```
  判据：输出「N 个路径都在缓存」（退出 0）；有缺失会列出路径（退出 1），
  缓存不可达则退出 2——后两者都回到发布步骤重试/排查。串行查 narinfo，
  Chromium 闭包约 200+ 路径要 **5–10 分钟**，不是卡死。
## c. 打开开关（台式机配置一处改动）
- 新增一个模块文件（或在既有配置里）写：
  ```nix
  { desktop.chromiumLoong.enable = true; }
  ```
  并把它加进台式机配置的 `imports` 列表。
- 对台式机闭包 dry-run（flake 在仓库的 nixos/ 子目录，命令要在 nixos/ 目录里执行，
  或用显式 flake 路径）：
  ```bash
  cd /srv/chromium-build/nixos   # 或任何已对齐的部署树/发布树
  nix build --dry-run --no-link \
    /srv/chromium-build/nixos#nixosConfigurations.loongarch64.config.system.build.toplevel
  ```
- 判据：待建清单里**没有 chromium 相关派生**（grep 输出，路径名含
  chromium / chrome / sandbox 的为 0 条）；剩下的只有系统装配的小派生
  （开关一开系统派生本身是新的，实测一切命中缓存时也有 7 个系统小派生待建——
  这些是正常的）。有 chromium 相关待建 → 回到 b。
- 附注：实测：check-published.sh 对旧产物 180 秒、107 个路径缺 1（正是从未发布的包装层产物本身——识别力成立）；对真实闭包（约百条路径）要 5–10 分钟。
## d. 走正常流程
提交开关改动 → 验收 → 周日窗口的发布作业构建台式机闭包（全部替换、全部命中缓存）
→ 放行切换 → 台式机在下一个周日更新里得到 Chromium（首次启用之后的那个周日）。
**回退**：把 `desktop.chromiumLoong.enable` 改回 `false`（一处改动），下一次周日更新
即从闭包里移除 Chromium，回到 Firefox-only。
## e. 给使用者的一句话

Chromium 会作为**第二个浏览器**出现（验证/兼容用途），默认浏览器仍是 Firefox。
