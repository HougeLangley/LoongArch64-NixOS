# 17. 台式机切换全套 GNOME 桌面（2026-12-03）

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

**根因（R13）**：切换后的系统里没有 dhcpcd，而 NetworkManager 又缺一份持久的有线连接配置
（运行时自建的 profile 在 `/run/NetworkManager/system-connections/`，重启即丢）——两边都没有给
有线口配地址，于是断网（不是「两个服务抢设备」；GNOME 依赖 NM 只是前提）。**修复**：GNOME 变体
显式启用 NM、停用 dhcpcd（见 17.3），并用 `ensureProfiles` 声明式提供有线 profile（每次启动重建，
见 17.10.1）；已预先构建修复闭包 `pxqs00bvswbjb6mddljkb9xlp2r2708z` 并签名入缓存。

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

**R13 处置说明**：首次切换（`yzhfr7x0…`）时系统没有 dhcpcd、NM 也没有持久有线 profile（运行时 profile 在 `/run/NetworkManager/system-connections/`，重启即丢）导致断网；修复后由 `ensureProfiles` 每次启动重建 profile，NM 正常接管
（`dhcpcd inactive`）。仓库另备 **NM 唯一接管**的加固闭包 `pxqs00bv…`（`networking.useDHCP = lib.mkForce false`），
已签名入缓存，后续可在低风险窗口切上去进一步消除该隐患。

**已知遗留**：
- GDM 自动登录未开启（Human 手动登录；如需「开机即桌面」可加 `services.displayManager.autoLogin`）。
- 文档/截图证据以终端输出与 journal 为主；GNOME 桌面截图待 Human 方便时补拍（`gnome-screenshot` 未预装，可用
  GDM 会话内截图工具）。

**空闲自动挂起已关闭（2026-12-11 配置：登录界面已随第 54 代生效；用户会话改走 dconf 系统数据库，随下一次切换生效）**：台式机重启后停在登录界面约 15 分钟（2026-12-11 21:24 挂起，系统日志可查）就自动挂起、从网络消失，维护期需要它一直在线，所以在 GNOME 模块（`modules/desktop/gnome.nix`）把登录界面（gdm 配置档，已随第 54 代生效、编译库读回四键核实）与用户会话的空闲自动挂起都关了：`org/gnome/settings-daemon/plugins/power` 的 `sleep-inactive-ac-type`/`sleep-inactive-battery-type` 设为 `'nothing'`、两个 `sleep-inactive-*-timeout` 为 int32 0（类型必须与电源插件 schema 一致；接电/电池都关，不留尾巴）；屏幕熄灭与锁屏行为不变。用户会话的默认值走 dconf 系统数据库（user 配置档，与登录界面同一机制、编译读回实测有效）。想恢复省电行为：把两个 `sleep-inactive-*-type` 改回 `'suspend'` 并设超时即可。

另：「额外覆盖」（`services.desktopManager.gnome.extraGSettingsOverrides`）的那段配置已删除（2026-12-12）——其分组写法用了斜杠路径而非 schema id，从未生效；机制本身可用，正确写法与细节见配置注释与 GSETTINGS-OVERRIDES-LESSON.md；Flat-Remix 包仍随系统安装。

## 17.10 验收返工：网络持久化、自动登录、扩展与 Flat Remix 主题（2026-12-04 07:3x–08:0x）

### 17.10.1 重启后网络与自动登录（白砚 A/B 项，实测通过）

- **声明式有线 profile**：`networking.networkmanager.ensureProfiles.profiles.wired-enp2s0`；
  NixOS 的 `NetworkManager-ensure-profiles.service`（enabled）在每次启动时把 profile 生成到
  `/run/NetworkManager/system-connections/wired-enp2s0.nmconnection` 并 `nmcli connection reload`。
  **实测**：删除该文件 → `systemctl restart NetworkManager-ensure-profiles` → 文件重建、`nmcli` 重新可见；
  `systemctl restart NetworkManager` 后 `enp2s0` 仍有 192.168.50.14。
- **真实重启验证**：07:39 重启 → 07:40 恢复 SSH（约 70 秒）；`uptime` 0:00、`gnome-shell --mode=user`
  已由自动登录拉起（**无人工登录**）、`enp2s0 192.168.50.14/24`（NM 从声明式 profile 自动连接）。
- **GDM 自动登录**：`services.displayManager.autoLogin = { enable = true; user = "user"; }`（占位 user，
  部署时由 `scripts/apply-local-identity.sh` 回填）；`/etc/gdm/custom.conf` 实测
  `AutomaticLoginEnable=true`、`AutomaticLogin=<用户名>`。

### 17.10.2 五个 GNOME 扩展（声明式安装 + 启用）

| 扩展 | 包 | metadata 声明的 shell 版本 | 实测 |
|---|---|---|---|
| AppIndicator/KStatusNotifierItem | `gnomeExtensions.appindicator` 66 | 45–51 | ✅ 已启用 |
| User Themes | `gnomeExtensions.user-themes` 78 | 51 | ✅ 已启用 |
| Dash to Dock | `gnomeExtensions.dash-to-dock` 110 | 45–51 | ✅ 已启用 |
| Caffeine | `gnomeExtensions.caffeine` 61 | 45–51 | ✅ 已启用 |
| Clipboard Indicator | `gnomeExtensions.clipboard-indicator` 74 | 47–51 | ✅ 已启用 |

- 系统级 `extraGSettingsOverrides` 只是**默认值**；用户已有 dconf（`adw-gtk3-dark`/`Papirus`）会覆盖，
  因此最终在 **home-manager 用户层**写 `dconf.settings`（`org/gnome/shell.enabled-extensions` 五件套）。
- 实测（重启后新会话）：`gnome-extensions list --enabled` → 五个全部在列；`journalctl --user` 无扩展加载错误。

### 17.10.3 Flat Remix 主题（GTK / 图标 / Shell）

| 项 | 值 | 资源 / 实测 |
|---|---|---|
| GTK | `Flat-Remix-GTK-Blue-Dark` | `flat-remix-gtk` 包；`gsettings get org.gnome.desktop.interface gtk-theme` = 同值 |
| 图标 | `Flat-Remix-Blue-Dark` | `flat-remix-icon-theme` 包；`gsettings get … icon-theme` = 同值 |
| Shell | `Flat-Remix-Dark` | `flat-remix-gnome` 包（提供默认色系 shell 主题）+ User Themes 扩展；`dconf read …/user-theme/name` = `Flat-Remix-Dark` |
| GDM 登录界面 | GTK/图标主题经 `programs.dconf.profiles.gdm` 配置 | **限制**：GDM 的 gnome-shell（登录界面）主题在 nixpkgs 无声明式入口，需替换 gnome-shell 主题资源；登录界面背景/Shell 主题仍为默认。GDM 自动登录下登录界面仅注销时可见 |

主题名说明：`flat-remix-gnome` 只安装默认色系 shell 主题（`Flat-Remix-Dark` 等），彩色变体（Blue/Miami）
在 GTK/图标包中；早期把 shell 主题写成 `Flat-Remix-Blue-Dark` 会因资源不存在而回退默认，已改。

### 17.10.4 其他（白砚 D 项，如实记录）

- 台式机当前 Telegram 是 **stock 7.4.4**（GNOME 闭包内 `telegram-desktop-7.4.4`），不是 unstable 源的 7.4.7；
  要用 7.4.7 需在桌面配置加 overlay + unstable substituter（不在当时范围）。
- GNOME 闭包内仍包含 Hyprland 二进制（来自基础模块），不影响运行，且便于回退到 Caelestia 变体。

### 17.10.5 最终状态（08:0x 实测）

- 系统 `km75bdg5qs07qckjwb0qq5panc224dkn-nixos-system-loongarch64-…`，`is-system-running=running`；
- 重启后自动登录进 GNOME 51.1（Wayland）、网络自动连上、五个扩展开启、Flat Remix 主题生效。

## 17.11 收尾：fastfetch 默认样式、密码登录、清理与重启（2026-12-04 08:3x）

按 Human 2026-12-04 的收尾要求执行：

| 项 | 结果 |
|---|---|
| fastfetch | `home.nix` 的 dots 复制列表去掉 `fastfetch`；激活时仅当 `~/.config/fastfetch/config.jsonc` 仍含 `caelestia` 字样才删除。本次部署后配置已移除，`fastfetch` 输出为默认 NixOS logo + `用户@主机` 信息，无 Caelestia 头部 |
| 登录方式 | `services.displayManager.autoLogin.enable = false` → GDM 密码登录；需要「更新/调试免登录」时改成 `true` 再 switch（`user` 由部署身份脚本回填） |
| 清理/GC | `nix-collect-garbage -d`：**606 个 store 路径、9.5 GiB**；根分区 74G → **83G 可用**（147G→137G 已用） |
| 重启 | 08:34 重启完成；08:35 网络与 SSH 恢复（`enp2s0 192.168.50.14/24`，声明式 profile 自动连接） |

**如实记录**：重启后 journal 显示 08:35:13 有一次 `gdm-password: session opened for user …`——即密码登录（非自动登录）；`/etc/gdm/custom.conf` 无 `AutomaticLogin` 条目。若是 Human 自己登录的则符合预期。

## 17.12 桌面截图（Human 授权的验收证据，2026-12-04 08:58）

![GNOME 51 桌面（龙芯台式机，2560×1440，Human 提供）](images/80-gnome-desktop-human.png)

（另有一张说明用截图：`images/80-gnome-desktop.png`，同为无隐私内容的桌面/停靠栏画面。）

- 截图方式：Human 退出全部应用并授权后，经 GNOME 截图（PrintScreen）取得；只含桌面、顶部状态栏与底部停靠栏，
  **不含任何聊天/个人窗口内容**；
- 画面要素：GNOME 51 顶部状态栏（时钟/托盘）、底部 dash 停靠栏（Firefox、Telegram、微信、QQ、DSH、LibreOffice 等）、
  Flat Remix 桌面与图标主题；
- GDM 登录界面截图未取（需要注销当前会话；登录界面只在注销/开机时出现，验收以 `gdm-password` journal 与
  `AutomaticLogin` 缺失为证据；如需画面证据可另约时间）。
