# 27. 台式机应用指向 unstable 源新版：覆盖层的维护方法（#107，2026-12-11）

> 读者：以后要给台式机的某个应用换用 unstable 源里新版的人。
> 本次只做了 Telegram、Firefox 两个；其余应用跟现状，未做整体更新。

## 27.1 机制（一句话）

夜间管线在固定的 loong-master rev 上求值队列表达式并发布到 unstable 缓存；台式机的覆盖层在
**同一个 rev** 上求值**同一份表达式**——store 路径逐字节一致，客户端直接拉二进制，零本地编译。
（指 Firefox 的主体与 Telegram；Firefox 的外层包装是本机几秒装配的——拿包装层路径去查缓存得到 404
是正常的，不是坏了。）

- 覆盖层：`nixos/overlays/unstable-apps.nix`（ flake 输入 `nixpkgs-queue` 钉住管线当前的 rev）；
  接入点在 `nixos/flake.nix`（buildFixes 里加覆盖层 + `telegram-desktop` 绑定换向，共几行）。
- 当前指向（2026-12-11 实读）：Telegram 7.4.4 → **7.4.7**（`mr69ncid…`）、Firefox 161 → **162**
  （`sf46azbq…`；zh-CN 语言包同步 162）。

## 27.2 以后要把某个应用指向新版，怎么改

1. 查 unstable 源里有没有：先跑夜间管线让它编出来（或确认 `status.json` 里该包 ok），
   记下它的 rev（`/etc/nix/loongarch64nix-unstable-rev`）。
2. 把 `nixpkgs-queue` 的 rev 改成那个值；覆盖层里对应的表达式**与 queue.jsonl 里那条逐字一致**
   （改一边不改另一边，缓存就不再命中）。
3. 验证缓存里有二进制（不用先构建）：
   `nix eval --impure --expr '<按 27.1 的方式求值>.outPath'` 得到路径，
   `curl -sf https://loongarch64nix.homebrewloongarch64.site/cache-unstable/<哈希段>.narinfo` 返回 200 即可。
4. 走部署门槛切换（/root/deploy/deploy-gate.sh）；上一代系统留在开机菜单里。

## 27.3 回退

开机菜单选上一代系统（上一代的 Telegram/Firefox 是旧版）；或把 flake.nix 里那几行接线和绑定改回去再切换。

## 27.4 与「定期整体更新」的关系

本卡不做整体更新（系统 nixpkgs 仍钉在 11-28）。整体更新（系统 nixpkgs 跟上 loong-master）是另一件事，
做它的时候这个覆盖层可以整个撤掉（那时所有应用本来就是新的）。注意 Firefox 的 zh-CN 语言包哈希在
`packages/firefox-zh-cn/default.nix` 里跟着 firefox-unwrapped 的版本走——升 Firefox 时那一行要同步
（语言包 URL 含版本号，哈希失配会在构建期报出来，不会装错）。
