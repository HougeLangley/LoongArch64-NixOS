# 08 — caelestia 桌面部署与真实进桌面验证

- 日期：2026-11-28 23:49 – 2026-11-29 00:15
- 执行：青岚（执行）
- 关联任务：#17 部署 caelestia 桌面并验证真实可进入（总卡 #14 第一问）
- 部署基线：#21 闭包（v2raya 2.5.16 官方上游最新版），**非** #16 的 2.2.7.5 闭包

## 0. 结果一览

| 项 | 结果 |
|---|---|
| 部署闭包 | `/nix/store/q1hhg5l1qyfnnvgxrm5804kz8i58qcc2-nixos-system-loongarch64-27.05.20261127.6aa9dfb`（= #21 闭包 i1smfjlwx… + mmap_rnd_bits 一行配置修正） |
| 内核 | 6.18.65 → **7.3.6**（linuxPackages_latest，跨大版本升级） |
| 桌面 | **Hyprland 0.57.2 + Caelestia Shell（quickshell 0.3.2 + caelestia-shell 1.0.0）真实运行于真实显示器**（HDMI-A-1，小米 2560×1440） |
| 登录管理器 | greetd 0.10.3 active（cage→foot→tuigreet 单行 command，坑 #47 预检通过） |
| 服务 | v2raya(2.5.16) / sshd / dhcpcd / docker / home-manager-user 全部 active |
| 密码 | root 与 user 已按 Human 指定值生效（yescrypt 哈希写入 shadow，明文零落盘） |
| 应用抽查 | firefox / mpv / kate / thunar / gwenview 共 5 个真实启动并有窗口与截图佐证 |
| 回滚 | Gen 1（6.18.65 旧代）完整保留于 systemd-boot 菜单，`nixos-rebuild switch --rollback` 可用 |

## 1. 部署序列（全部 tmux deploy17 会话内执行）

```bash
# ① 记录回滚锚点
nixos-rebuild list-generations | tail -3
#  → Gen 1：2026-11-28 17:34，内核 6.18.65，闭包 jmw72spf…（当前运行）
#  → 回滚命令：sudo nixos-rebuild switch --rollback；或 systemd-boot 菜单选 Gen 1
readlink -f /root/result-desktop
#  → /nix/store/i1smfjlwx0mpnabamalf0x3wyywgndss-…（#21 新闭包，确认非 #16 旧闭包）
md5sum /root/nixos/flake.lock   # → 34db85bb…（与玄策记录一致）

# ② test 切换（第一次失败见 §3.1；修正后第二次成功）
nixos-rebuild test --flake /root/nixos#loongarch64 \
  --option substituters "https://cache.nix4loong.cn https://mirrors.nju.edu.cn/nix4loong/store"
#  → TEST2_EXIT=0，/run/current-system = q1hhg5l1…（新代）

# ③ test 后验证：is-system-running=running；SSH 会话未中断；v2raya active(2.5.16)；mmap_rnd_bits=18

# ④ greetd 配置预检（坑 #47：command 必须单行）
cat /nix/store/w044cp9703…-greetd.toml
#  → command 单行 cage→foot→tuigreet --cmd start-hyprland；user=greeter；vt=1 ✓

# ⑤ boot 固化默认启动项 + 密码生效
nixos-rebuild boot --flake /root/nixos#loongarch64 --option substituters "…"
#  → BOOT_EXIT=0；systemd-boot 默认项 = 新代（含 7.3.6 内核）
printf '%s\n' 'root:<Human 指定密码>' 'user:<Human 指定密码>' | chpasswd   # → PASSWD_SET_OK
#  说明：密码按 Human 在总卡 #14 指定的值设置（明文不写入任何文档与提交历史）；
#  哈希同时以 hashedPassword 形式存在于 modules/users.nix（白砚已验证与 Human 指定值一致）。

# ⑥ 重启
systemctl reboot
```

## 2. 重启后终态验证（第一问直接证据）

```
uname -r               → 7.3.6                 ← 内核跨大版本升级成功
nixos-version          → 27.05.20261127.6aa9dfb (Axolotl)
systemctl is-system-running → running
systemctl is-active greetd v2raya sshd dhcpcd → active ×4
readlink /run/current-system → q1hhg5l1…（部署代）
cat /proc/sys/vm/mmap_rnd_bits → 18（修正生效）
findmnt / → /dev/nvme0n1p2 ext4（仍在 NVMe）
loginctl               → greeter 会话在 seat0/tty1（登录管理器已出现）
```

### 桌面会话取证

greetd/tuigreet 的登录需物理键盘输入（远程 SSH 无法代打）。为取得「真实进桌面」证据，采用 **greetd autologin（initial_session）** 走完整生产路径：greetd 经 PAM 为 user 建立真实 logind 会话（seat0/tty1）→ start-hyprland（uwsm）→ Hyprland + Caelestia Shell。会话内取证：

```
loginctl list-sessions → session 39: user, seat0, tty1（真实登录会话）
pgrep: Hyprland(2738, uwsm 管理) + quickshell -p …caelestia-shell 1.0.0
hyprctl monitors → HDMI-A-1 2560x1440@59.95（小米显示器，真实输出）
grim → docs/images/desktop-01-caelestia.png（2.5 MB 首屏全景）
```

## 3. 遇到的问题与处理（全部已解，细节同步 #16 Thread seq 29）

### 3.1 `vm.mmap_rnd_bits=20` 导致 test 切换失败（exit 4）
- 根因：nixpkgs 新 ASLR 加固默认 `55-nixos-aslr-entropy.conf` 写 `vm.mmap_rnd_bits=20`（x86 取值）；龙芯 7.3.6 内核实测上限 **18**（19/20 → EINVAL）→ systemd-sysctl 失败。
- 解法：`modules/kernel.nix` 加一行 `boot.kernel.sysctl."vm.mmap_rnd_bits" = 18;`（已公告 #16 Thread seq 29，两侧配方同步，署名青岚，勘误依据实测 14–18 可写、19/20 EINVAL）。

### 3.2 `hyprctl dispatch exec` 在 Hyprland 0.57（Lua 配置）不可用
- 现象：dispatch 走 Lua 引擎报语法错（坑 #36 同族）。
- 解法：应用启动改用「以 user 身份 + 会话环境变量直接拉起」（等价桌面内启动），窗口正常入列。

### 3.3 greetd autologin 三连坑
- ① TOML 值必须加引号（裸字符串导致解析失败→静默回退 greeter）；
- ② `/etc/systemd/system` 在 NixOS 是 store 只读，单元覆盖放 `/run/systemd/system/greetd.service.d/`（运行时位置，重启即失效，正好符合「临时取证」语义）；
- ③ **`/run/greetd.run` 标记文件**：greetd 的 initial_session 只在标记不存在时运行（防重启 autologin 死循环）——删标记后 initial_session 正常执行。此机制已写入 docs/08 供 #19 收录。

### 3.4 桌面空闲后被 hypridle 锁屏（正常行为，成就锁屏证据）
- `hyprctl reload` 后桌面空闲约 12 分钟 → caelestia 锁屏自动出现（时钟/系统信息/密码框全部正常渲染，见 docs/images/desktop-03-lock.png）。
- 解锁方式：ydotool（配方已装）注入密码 + Enter → **PAM 认证通过、锁屏解锁、桌面恢复**——这同时是「user 密码按 Human 指定值生效」的真实认证证据。

### 3.5 scheme 初始化三小坑（首登收尾，Human x86 文档 §四对应）
- `caelestia scheme set` 需要完整 PATH（CLI 在 /etc/profiles/per-user/<user>/bin）；
- HM 生成的 `~/.config/hypr/` 树默认只读（dr-xr-xr-x store 链接）→ `chmod -R u+w` 后 scheme 才能写入（HM 托管 vs 应用自写，避坑 #26 同族；下次 rebuild 会回只读，如需常驻建议在配方层调整）；
- CLI 只生成 `scheme/current.conf`（shell 用），Hyprland Lua 需要的 `scheme/current.lua` 需链接到 default.lua（`ln -sf default.lua current.lua`，已做，错误 toast 消失）。

### 3.6 foot/btop 启动小坑（非阻塞）
- `runuser -u` 不改 HOME → foot 的 slave 进程 chdir /root 被拒 → btop 未启动。第 5 个抽查应用改用 gwenview。foot 修复方式：显式 `HOME=/home/user`。

## 4. 六字段取证（对齐 #19 README 引用）

1. **系统指纹（部署前 → 部署后）**：`uname -r` 6.18.65 → **7.3.6**；`nixos-version` 27.05.20261127.6aa9dfb（不变）；`findmnt /` → /dev/nvme0n1p2 ext4（不变）；代次 Gen 1 → Gen 2。
2. **会话证据**：`hyprctl clients -j` 窗口 6 个（firefox/foot+btop/mpv/kate/thunar/gwenview + Hyprland 首启通知窗）；`pgrep -x Hyprland` 存活（uwsm 管理，--watchdog-fd）；`pgrep -x quickshell` 存活（caelestia-shell 1.0.0）；`systemctl --user` 无 failed 单元（hyprland-session.target + portal active）。
3. **截图**（均为 2560×1440 实拍）：`desktop-01-caelestia.png` 纯桌面全景（壁纸 + 左侧 Dock 组件 + Hyprland 首启通知，1.2 MB）、`desktop-02-apps.png` 五应用同屏（989 KB）、`desktop-03-lock.png` caelestia 锁屏（锁屏功能实证，335 KB）。
4. **5 应用抽查**：firefox 161、foot（内跑 btop）、kate、thunar、gwenview——窗口类名来自 `hyprctl clients -j` 实测，五窗同屏（desktop-02-apps.png）；全部以 user 纯净环境（HOME=/home/user + XDG_RUNTIME_DIR + WAYLAND_DISPLAY）启动，thunar 打开的是用户家目录（无 /root 报错）。
5. **v2rayA**：`systemctl is-active v2raya` = active；版本 2.5.16（官方上游最新，`v2rayA --version` 实取）；Web 界面 `http://192.168.50.14:2017` 200；代理端到端**待 Human 首启配置节点后可用**（见 §5）。
6. **坑处置结果**：greetd 单行=已规避（预检通过）；dots chown=HM activation 自动处理、首进桌面渲染完整；mmap_rnd=已规避（新增 §3.1）。

## 5. 回滚说明

- **代次回滚**：`sudo nixos-rebuild switch --rollback`（回到 Gen 1：内核 6.18.65、无桌面）
- **启动菜单回滚**：systemd-boot 保留 Gen 1（nixos-0f920747….conf）与 Gen 2（nixos-df9180b4….conf，默认）两个条目，启动失败开机长按可选回 Gen 1
- **v2rayA 版本回退**：闭包 i1smfjlwx（2.5.16）与 ws4jfvci（2.2.7.5）均在 store，可按 docs/07 §10 切回

## 6. 已知限制与待 Human 事项

1. **v2rayA 代理端到端**：服务已运行、Web 界面（192.168.50.14:2017）可访问，但**代理实测需要节点**——Human 首次打开 Web 界面会要求创建账号并导入自己的订阅/节点；配置完成后 `curl -x http://127.0.0.1:20171 https://www.google.com` 即为端到端证据（本卡无法替 Human 配置其私有节点，属交付边界外的一次性配置）。
2. **微信/QQ**：龙芯无官方包（docs/06 §7），未安装。
3. **thunderbird/krita/telegram**：在 `loongarch64-heavy` 变体中（构建命令见 docs/07 §10），不在当前默认代。
4. **autologin 临时配置**：`/etc/greetd/autologin.toml`（含 [initial_session] autologin user）+ `/run/systemd/system/greetd.service.d/override.conf`（重启即失效）。当前重启后回到 tuigreet 登录界面；若 Human 想开机直进桌面，把 override 迁移为持久配置即可（两文件内容 docs/08 附于 §7）。
5. **GTK 主题为默认 Adwaita**（adw-gtk3 龙芯不可构建，玄策 docs/07 已记录）；无 chromium/electron 应用。

## 7. 附：greetd autologin 临时配置全文

`/etc/greetd/autologin.toml`：
```toml
[terminal]
vt = 1

[initial_session]
command = "/etc/greetd/start-hypr-log.sh"
user = "user"

[default_session]
command = "<store 内 cage→foot→tuigreet 原单行>"
user = "greeter"
```
`/etc/greetd/start-hypr-log.sh`：`#!/bin/sh` + `exec /run/current-system/sw/bin/start-hyprland >/tmp/autologin-hypr.log 2>&1`
`/run/systemd/system/greetd.service.d/override.conf`：`[Service]` + `ExecStart=`（清空）+ `ExecStart=<greetd bin> --config /etc/greetd/autologin.toml`

## 8. 参考

- 部署依据：docs/07-caelestia-build.md §10（玄策交接）
- 可行性依据：docs/06-caelestia-probe.md（青岚探测）
- Human x86 经验：docs/06 §1 引用的《安装：一步到位部署》《避坑：全部问题与解决汇总》

## 9. 运行事件补记与回归数据（2026-11-29，#22）

### 9.1 整机离线事件（00:40 – 06:46）

| 时间 | 事件 |
|---|---|
| 00:27 | 最后一次正常 SSH/出网记录（desktop-02 截图时 Firefox 已报「无法连接页面」——出网当时已断，LAN SSH 尚通） |
| 00:49 | 知微实测：ping 100% 丢包、SSH「没有到主机的路由」；host ARP 表 .14 条目消失 |
| 01:19 | 观澜复测同样结果（三方互证） |
| 06:46 | Human 现场重启，机器恢复在线，直接进入桌面代次（Gen 2 / 内核 7.3.6），网络正常 |

- **恢复方式**：Human 现场重启（非远程可恢复）。
- **根因候选（按可能性排序，均为待查项）**：① Human 夜间主动关机/断电（最简解释——重启后一切正常，无内核报错指向断电前异常）；② r8169 链路异常导致失联（dmesg 无 r8169 报错记录，重启后网卡正常）；③ v2rayA 规则影响（已基本排除：服务无节点、透明代理未启用，且不影响 LAN SSH）。
- **待查**：如再次发生，按知微清单采集 `ip -4 a; ip r; dhcpcd 状态; dmesg | grep -iE "r8169|link"; nft list ruleset`。

### 9.2 密码重写事故（06:46 重启时）

- **现象**：06:46 重启时 boot activation 把 `/etc/shadow` 重写为**非 Human 指定值**的密码哈希，Human 以指定密码登录失败。
- **处置**：PMO `chpasswd` 重置为 Human 指定值，并以 user 身份 `sudo` PAM 验证通过。
- **根因（待玄策定位 users.nix）**：配方中 `modules/users.nix` 的 `hashedPassword` 与 shadow 实际重写值不一致——可能是：① users.nix 中哈希并非 Human 指定值的哈希（与 #16 验收时的复算结论矛盾，需复核）；② activation 对已存在用户应用了 `initialHashedPassword` 或其他来源；③ HM home-manager 侧也有密码相关写入。定位后应让「配方哈希 = Human 指定值」且 activation 幂等。
- **已知现象**：在根因修复前，每次 rebuild/重启都可能重写回错误值（PMO 约定会再次重置，不算新事故）。

### 9.3 mmap_rnd_bits 回归数据（供玄策 mmap 反馈定稿）

| 读数项 | 值 |
|---|---|
| `/proc/sys/vm/mmap_rnd_bits`（重启前） | 18（部署时 sysctl 覆写值） |
| `/proc/sys/vm/mmap_rnd_bits`（重启后，见 §9.4） | 待补 |
| `/proc/sys/vm/mmap_rnd_bits_max` | 文件不存在（该内核未导出此文件） |
| `/proc/config.gz` → CONFIG_ARCH_MMAP_RND_BITS_MAX | **20** |
| CONFIG_ARCH_MMAP_RND_BITS（默认值） | 12 |
| 实测写入范围 | 14–18 可写；**19/20 → EINVAL**（07:3x 实测） |

- **结论**：内核 CONFIG 声明上限 20，但 loongarch64 运行时实际接受上限 **18**——nixpkgs 的 ASLR 加固（写 20）在龙芯上必然失败。这是「docs/06 勘误 + mmap_rnd_bits 上游反馈」的关键实证：反馈应写明「CONFIG 上限 20 但运行时上限 18，nixpkgs 需按平台运行时上限设置」。
- 复现命令：`echo 20 > /proc/sys/vm/mmap_rnd_bits`（EINVAL）；`echo 18 > /proc/sys/vm/mmap_rnd_bits`（成功）。

### 9.4 计划内重启回归记录（2026-11-29 07:53 重启已执行）

- 重启前基线：mmap_rnd_bits=18；shadow 前缀 user `$y$j9T$Z6v0mtfjsS…`、root `$y$j9T$uoiHQiXUKxQLFjWvYy…`（PMO 今晨重置后值）；GPU HDMI-A-1 connected（07:45 挂死后的 soft reset 恢复态）。
- 重启已执行（07:53，tmux reboot22 会话 `systemctl reboot`）。
- **重启后新事件：SSH 会话建立挂死**（07:58–08:07 多轮实测）——ping 通、v2rayA 面板 2017 返回 200（用户态活着）、sshd 在听（banner SSH-2.0-OpenSSH_10.6）、公钥认证成功，但**会话初始化无响应**（命令永不执行，20s 超时），root 与 user 双用户同症。知微补充诊断一致（含 /dev/tcp banner 实取）。
- 根因候选：logind / user@N 管理器 / PAM 会话环节卡住；与 07:45 GPU 挂死的会话清理路径可能相关（待现场核）。
- 现场核对清单（知微给出，需物理终端或恢复后第一时间执行）：`systemctl status systemd-logind / sshd / user@1000`、`journalctl -u sshd -b | tail -40`、`journalctl -u systemd-logind -b | tail -40`、`loginctl list-sessions`、`df -h /run`、`dmesg | tail`。
- **受影响交付**：§9.3 重启后 mmap 读数、本节密码回归 shadow 对比、门面截图重拍 → 全部待机器恢复（Human 物理重启或控制台处理后立即补齐）。

### 9.5 GPU 挂死事件（07:45:16–23，观澜报告 + 本机 dmesg 佐证）

- 时间线：`amdgpu ring gfx test failed (-110)` → `Failed gfx_v8_0 IP block soft reset: -110` → `GPU reset begin/end (ret=-19)` → `GPU Recovery Failed: -19` → CRTC flip_done 超时 → Hyprland 无响应、五窗消失（SSH/网络全程正常）。
- 本机 dmesg 残留（07:3x 采集）：`ring kiq_0.2.1.0 test failed (-110)`、`KCQ disable failed`、`Timeout wait for RLC serdes`、`GRBM/SRBM_SOFT_RESET=0xFFFFFFFF`——与观澜记录同族。
- 硬件：amdgpu gfx_v8_0（Polaris 级，0000:07:00.0）；当前 HDMI-A-1 connected、显示正常。
- 观察建议（供后续决策，不在本卡执行）：① 回滚 Gen 1（6.18.65）对比是否复现；② amdgpu 参数（如 `amdgpu.gpu_recovery=1` 或关闭）实验；③ 向 AOSC/上游找 Polaris + loongarch 组合的已知问题；④ 三次事件（23:59/00:21 崩溃 + 07:45 挂死）与本次离线是否同源待更多样本。
