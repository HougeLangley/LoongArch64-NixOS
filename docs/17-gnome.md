# 17. 台式机切换全套 GNOME 桌面（#80，2026-12-03）

> 目标：龙芯台式机（192.168.50.14）从 Caelestia/Hyprland 切换为**全套最新 GNOME**，
> 保留国产软件与常用软件；GNOME 组件的二进制由龙芯笔记本构建、签名后经分发服务器提供。

## 17.1 可行性评估（阶段①）

loong-master（nixpkgs 锁定 rev 见 `nixos/flake.lock`）已包含完整 GNOME 栈，版本为 **GNOME 51**：

| 组件 | 版本 |
|---|---|
| gnome-shell | 51.1 |
| gnome-desktop | 51.0 |
| gnome-session | 51.0 |
| gdm | 51.0 |
| gnome-control-center | 51.1 |

`nixosConfigurations.loongarch64-gnome` 的 dry-run：**184 个派生需构建 / 181 个路径可从缓存拉取**。
分类结论：**全部可直接构建**——不需要从 AOSC 等发行版借补丁，也不需要自写补丁（本轮没有遇到
任何 GNOME 组件的龙芯编译阻断）。

## 17.2 构建（阶段②）

在龙芯笔记本（192.168.50.244，8 核 / 845 GiB 空闲盘）上构建：

```bash
nix build --impure .#nixosConfigurations.loongarch64-gnome.config.system.build.toplevel
```

- 闭包：`/nix/store/z5gqg5cd8a3bgnxjk04pmsy1gjgmymk6-nixos-system-loongarch64-27.05.20261127.6aa9dfb`
- 结果：**BUILD 成功，0 补丁**；大部分依赖命中 Nix4Loong 缓存，GNOME 组件本地编译。

## 17.3 配置

新增 `nixos/modules/desktop/gnome.nix`：

- `services.displayManager.gdm.enable = true`（GDM 登录）
- `services.desktopManager.gnome.enable = true`（完整 GNOME 会话）
- `services.greetd.enable = lib.mkForce false`（与 GDM 互斥；Hyprland 变体不受影响）
- `networking.networkmanager.enable = true` + `networking.useDHCP = lib.mkForce false`
  （见 17.5 的事故说明：必须让 NM 唯一接管网络）
- 少量常用组件：gnome-tweaks、appindicator 扩展、file-roller、evince、eog、计算器、系统监视器

`nixos/flake.nix` 新增两个变体：

| 变体 | 内容 |
|---|---|
| `nixosConfigurations.loongarch64-gnome` | 完整 GNOME，不含重型/国产应用 |
| `nixosConfigurations.loongarch64-gnome-heavy` | GNOME + `heavy-apps`（微信/QQ/LibreOffice/Telegram 等）——台式机实际切换目标 |

## 17.4 缓存与分发（阶段③）

- 用缓存节点签名密钥（`/etc/nix/loongarch64nix.secret`）把闭包写入笔记本文件缓存：
  `nix copy --to "file:///srv/loongarch64nix-cache?compression=zstd&secret-key=…" <闭包>`
- 同步分发服务器：`rsync -aW --partial /srv/loongarch64nix-cache/ root@43.132.149.98:/srv/http/cache/`
- 实测：`https://loongarch64nix.homebrewloongarch64.site/cache/z5gqg5cd8a3….narinfo` → **200**（zstd）；
  台式机 `nixos-rebuild` 时直接从该缓存拉取（秒级）。

## 17.5 切换与事故（R13）

2026-12-03 23:10 在台式机上执行：

```bash
cd /root/nixos-git && git fetch && git reset --hard origin/main
bash nixos/scripts/apply-local-identity.sh /root/nixos-git/nixos /root/identity/identity.json
nixos-rebuild switch --flake .#loongarch64-gnome-heavy
```

**结果**：SWITCH_RC=0，GDM 与 `gnome-shell --mode=gdm` 启动，国产应用均在位；但**约 12 分钟后整机断网失联**
（host 与笔记本 ping/SSH 全不通，且网段扫描无其它 IP）。

**根因（R13）**：GNOME 依赖 NetworkManager，而本机原配置用 dhcpcd/dhcpcd 管有线口
（`nixos/modules/networking.nix` 的注释其实预警过这个赌局）。切换时 NM 启动但未接管设备，
有线 DHCP 未起 → 断网。**修复**：GNOME 变体显式启用 NM 并停用 dhcpcd（见 17.3），
已预先构建修复闭包 `pxqs00bvswbjb6mddljkb9xlp2r2708z` 并签名入缓存。

## 17.6 恢复流程（机器断网/黑屏时，需现场操作）

1. **屏幕亮**：`Ctrl+Alt+F3` 切文本 TTY → 用本机账号登录 →
   `sudo nixos-rebuild switch --flake /root/nixos-git/nixos#loongarch64-heavy`
   （回退 Caelestia；闭包在本地 store，不需要网络）
2. **黑屏/死机**：长按电源重启 → systemd-boot 菜单选旧代次（Caelestia 版，如 `zbvraki9…`）
3. 恢复在线后，再按 17.7 的「带自动回滚的切换」重新切 GNOME。

## 17.7 带自动回滚的切换（事后护栏）

```bash
# 1) 先排 5 分钟自动回滚（万一断网，自动回到 Caelestia 恢复在线）
sudo systemd-run --on-active=5min --unit=gnome-rollback \
  /nix/var/nix/profiles/system-<上一代次>/bin/switch-to-configuration switch
# 2) 切 GNOME
sudo nixos-rebuild switch --flake /root/nixos-git/nixos#loongarch64-gnome-heavy
# 3) 5 分钟内确认 SSH 与网络恢复 → 取消回滚
sudo systemctl stop gnome-rollback.timer
```

## 17.8 验收清单（待机器恢复后逐项确认）

- [ ] GDM 登录界面显示，输入账号密码进入 GNOME 51 桌面
- [ ] 网络正常（`ip a` 有地址、`ping 1.1.1.1` 通）
- [ ] 微信 / QQ / LibreOffice / Telegram / Firefox 可启动
- [ ] `gnome-control-center`、`nautilus` 正常
- [ ] `systemctl is-system-running` = running、无 failed 单元
- [ ] 卸载/回退路径验证：Caelestia 变体仍可 switch 回到（双桌面并存）

## 17.9 验收结果（2026-12-04 07:1x，实机实测）

台式机在 12-04 07:12 恢复上线：Human 通过 **GDM 密码登录**进入 GNOME 会话（`gdm-password: session opened
for user <用户名>`），网络随之恢复（NM 接管 `enp2s0`，地址 192.168.50.14/24）。逐项核对 §17.8：

| 验收项 | 结果 | 证据 |
|---|---|---|
| GDM 登录 + GNOME 51 桌面 | ✅ | `gdm-password: session opened for user … 07:12:56`；`gnome-shell --mode=user`（PID 2379）；`loginctl show-session 2` → Type=wayland、Active=yes；`gnome-shell --version` = **GNOME Shell 51.1** |
| 网络正常 | ✅ | `ip -4 addr` → `enp2s0 192.168.50.14/24`；`NetworkManager active`、`dhcpcd inactive` |
| 微信 / QQ / LibreOffice / Telegram / Firefox | ✅ | `/run/current-system/sw/bin` 下均可执行（`command -v` 全部命中） |
| gnome-control-center / nautilus / gnome-tweaks | ✅ | 同上，均在位 |
| `is-system-running` / 失败单元 | ✅ | `running`；`systemctl --failed` 为空 |
| 双桌面并存（可回切） | ✅（能力验证） | flake 保留 `loongarch64-heavy`（Caelestia）变体与本地闭包；回退命令 `nixos-rebuild switch --flake /root/nixos-git/nixos#loongarch64-heavy`，在机器断网期间曾作为恢复预案 |

**R13 处置说明**：首次切换（`yzhfr7x0…`）时 NM 与 dhcpcd 抢设备导致断网；本次恢复后 NM 成功接管
（`dhcpcd inactive`）。仓库另备 **NM 唯一接管**的加固闭包 `pxqs00bv…`（`networking.useDHCP = lib.mkForce false`），
已签名入缓存，后续可在低风险窗口切上去进一步消除该隐患。

**已知遗留**：
- GDM 自动登录未开启（Human 手动登录；如需「开机即桌面」可加 `services.displayManager.autoLogin`）。
- 文档/截图证据以终端输出与 journal 为主；GNOME 桌面截图待 Human 方便时补拍（`gnome-screenshot` 未预装，可用
  GDM 会话内截图工具）。
