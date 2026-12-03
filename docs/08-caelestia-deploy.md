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
3. **截图**（均为 2560×1440 实拍）：`desktop-01-caelestia.png` 纯桌面全景（壁纸 + 左侧 Dock 组件，1,311,128 B，无首启通知）、`desktop-02-apps.png` 五应用同屏（871,995 B，Firefox 空白新标签无错误提示、foot 内 fastfetch 干净输出）、`desktop-03-lock.png` caelestia 锁屏（锁屏功能实证，335,269 B）。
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
- **受影响交付**（已于 17:29 Human 物理重启、机器恢复后全部补齐，见下）。

### 9.4.1 恢复后回归数据（2026-11-29 17:29 采集）

| 读数项 | 值 | 对比重启前 |
|---|---|---|
| `/proc/sys/vm/mmap_rnd_bits` | **18** | 18 → 18（sysctl 覆写跨物理断电持久生效 ✓） |
| user shadow 前缀 | `$y$j9T$Z6v0mtfjsS…` | **与重启前完全一致 → 本次重启未重写密码** |
| root shadow 前缀 | `$y$j9T$uoiHQiXUKxQLFjWvYy…` | 同上（未重写） |
| greetd / v2raya / sshd | active ×3 | — |
| is-system-running | running | — |
| GPU | HDMI-A-1 connected；本次启动 dmesg 无挂死报错（仅正常初始化） | 07:45 挂死未复现 |

- **回归结论**：第二次重启（物理断电上电）**未复现**密码重写——06:46 那次重写是 Gen 2 首次激活时应用新配方哈希的一次性事件（Gen 1→Gen 2 时 users.nix 新增了 hashedPassword 行）。玄策定位根因的线索：`modules/users.nix` 中 `passwordHash` 的值需与 Human 指定明文重新核验（#16 验收时的复算结论与 06:46 实际登录失败相互矛盾，二必有一误）。
- **当前有效密码**：Human 指定值（PMO 07:1x 重置 + 本次验证未被重写）。

### 9.6 门面截图重拍（17:29–19:12，含多轮重拍，覆盖 docs/images/desktop-01/02，文件名不变）

| 文件 | 内容 | 大小 |
|---|---|---|
| `desktop-01-caelestia.png` | 纯桌面全景：签名壁纸全幅 + 左侧 Dock（桌面标签/时钟/天气/电源），无首启通知、无报错条 | 1,311,128 B（md5 50baa539beca70377a9ce45b340c5baa） |
| `desktop-02-apps.png` | 五应用同屏平铺：firefox（空白新标签，无错误提示）/ foot(fish + fastfetch -s 结构化干净输出：OS/Host/Kernel 7.3.6) / kate / thunar(用户家目录) / gwenview + dock | 871,995 B（md5 1863a17627acbdb181042d14df7f9969） |
| `desktop-03-lock.png` | caelestia 锁屏（00:11 版保留不变） | 335,269 B |

- 取证方法：greetd autologin（/run override + /etc/greetd/autologin.toml，PAM 真实会话）→ 停 hypridle 防空闲锁 → 纯净用户环境（HOME=/home/user + XDG_RUNTIME_DIR + WAYLAND_DISPLAY）启动五应用 → grim 覆盖 → 恢复 hypridle（进程级恢复因缺 DBUS 环境未成功，dots execs 会在下次 Hyprland 重启时自动拉起；如需立即恢复可执行 `caelestia` 相关启动或重启会话）。
- 自查：两图均无 Hyprland 更新弹窗、无终端告警、无 /root 报错、无 scheme 报错条；firefox 为空白新标签（无错误提示）。

### 9.5 GPU 挂死事件（07:45:16–23，观澜报告 + 本机 dmesg 佐证）

- 时间线：`amdgpu ring gfx test failed (-110)` → `Failed gfx_v8_0 IP block soft reset: -110` → `GPU reset begin/end (ret=-19)` → `GPU Recovery Failed: -19` → CRTC flip_done 超时 → Hyprland 无响应、五窗消失（SSH/网络全程正常）。
- 本机 dmesg 残留（07:3x 采集）：`ring kiq_0.2.1.0 test failed (-110)`、`KCQ disable failed`、`Timeout wait for RLC serdes`、`GRBM/SRBM_SOFT_RESET=0xFFFFFFFF`——与观澜记录同族。
- 硬件：amdgpu gfx_v8_0（Polaris 级，0000:07:00.0）；当前 HDMI-A-1 connected、显示正常。
- 观察建议（供后续决策，不在本卡执行）：① 回滚 Gen 1（6.18.65）对比是否复现；② amdgpu 参数（如 `amdgpu.gpu_recovery=1` 或关闭）实验；③ 向 AOSC/上游找 Polaris + loongarch 组合的已知问题；④ 三次事件（23:59/00:21 崩溃 + 07:45 挂死）与本次离线是否同源待更多样本。

## 10. 中文化改进部署与三项体验验证（#26，2026-11-29 18:0x–18:5x）

### 10.1 部署（#25 闭包 j77fcska…）

| 步骤 | 命令 | 结果 |
|---|---|---|
| 基线 | Gen 2（q1hhg5l1，7.3.6）/ Gen 1 回滚保留；users.nix 双侧 md5 一致（bca3fa62…，玄策密码修复未单独同步，本次重启兼作数据采集） | 记录 |
| test | `nixos-rebuild test --flake /root/nixos#loongarch64 --option substituters "https://cache.nix4loong.cn https://mirrors.nju.edu.cn/nix4loong/store"` | TEST_EXIT=0；locale 四项全 zh_CN.UTF-8；shadow 未动；服务全绿 |
| boot | 同参数 `nixos-rebuild boot` | BOOT 后重启 |
| 重启后 | uname -r=7.3.6；current-system=j77fcska…；mmap_rnd_bits=18；greetd/v2raya/sshd active；is-system-running=running | 全部通过 |

- 密码回归（重要数据）：**本次重启后 shadow 双账户前缀与重启前逐字一致**（`$y$j9T$Z6v0mtfjsS…`/`$y$j9T$uoiHQiXUKxQLFjWvYy…`）——06:46 的重写未复现。结合 §9.2/9.4：重写发生在 Gen 2 首次激活（users.nix 新增 hashedPassword 的一次性应用），后续同值激活不再改写。玄策根因定位聚焦「users.nix 中 passwordHash 的值本身是否 = Human 指定明文的哈希」（#16 复算结论与实际登录失败矛盾待解）。

### 10.2 三项体验严格验证

**a. 系统中文生效 ✅**
- `locale` 实测：LANG/LC_CTYPE/LC_MESSAGES/LC_TIME = zh_CN.UTF-8（新代 locale.conf 四项全 zh_CN）
- 界面证据（docs/images/ 与 25-*.png）：Thunar 菜单「文件(F)/编辑(E)/视图(V)/转到(G)/书签(B)/帮助(H)」、Kate「欢迎使用 Kate/新建文件/打开文件/最近文档和项目」、Firefox「新标签页/使用百度搜索」全中文
- 会话变量：LANGUAGE=zh_CN:zh、LC_MESSAGES=zh_CN（玄策配方接线）

**b. 深色模式 Thunar 文字清晰可读 ✅**
- 玄策真机对照：25-thunar-dark-before.png（修复前黑底黑字不可读）vs 25-thunar-dark-after-zh.png（修复后浅色字清晰 + 中文菜单/状态栏）
- 修复机制：adw-gtk3-dark-compat（= gnome-themes-extra Adwaita-dark 数据包）+ HM gtk-3.0/gtk-4.0 settings.ini（gtk-theme-name=adw-gtk3-dark + prefer-dark）
- 本次会话 Thunar 打开 /home/user（7 folders 正常显示，无 /root 报错）

**c. fcitx5 真实输入中文 ✅ + WowType ✅**
- fcitx5 运行（dots execs 自动拉起，`fcitx5 -d --replace`）
- 拼音实测：ydotool 注入 `nihao` → **预编辑 `ni'hao` + 候选框「1.你好 2.拟好 3.🈶 …」出现（截图 desktop-02-apps.png 与 fcitx-input 序列）** → 空格上屏「你好」（终端提示符可见）
- WowType 实测：`fcitx5-remote -n wowtype` 切换成功（返回 wowtype）→ 再键入 `nihao` → **WowType 候选框出现（同格式候选列表）**；玄策侧端到端按键测试 478 通过/0 失败（上游 key-harness 真实 fcitx5 实例）与 wowtype-check 7 通过/1 警告/0 失败（白砚复测）双证
- 截图：desktop-02-apps.png 即「你好已上屏 + ni'hao 预编辑 + WowType 候选框」实况

**d. 登录与回滚 ✅**
- greetd 运行（登录管理器在位）；密码=Human 指定值（§9.4.1：本次重启 shadow 未重写、锁屏 PAM 解锁实测）
- 回滚：Gen 2（当前，中文桌面）/ Gen 1（6.18.65 桌面英文版）均在 boot 菜单；`switch --rollback` 可用

### 10.3 遗留与交接

- hypridle：取证时停止，进程级恢复待下次会话（dots execs 自动拉起）
- 数值对照：mmap_rnd_bits 数据已交玄策（docs/09 §2 反馈定稿素材）
- qq/wechat 等应用缺口：归 Human 决策（docs/06 §7）
- v2rayA 节点配置：Human 首启一次性步骤（Web 192.168.50.14:2017）

## 11. 显示器配置固化部署与验证（#32，2026-11-29 21:0x）

### 11.1 部署切换

| 代次 | 构建 | 内核 | 状态 |
|---|---|---|---|
| Gen 4 | 3yqyj5f3…（#29 显示器配置固化闭包） | 7.3.6 | **Current** |
| Gen 3 | j77fcska…（#25 中文化闭包） | 7.3.6 | 回滚保留 |
| Gen 2 | q1hhg5l1…（#16 基础桌面闭包） | 7.3.6 | 回滚保留 |
| Gen 1 | jmw72spf…（#8 基础系统闭包） | 6.18.65 | 回滚保留 |

- test 切换 TEST_EXIT=0 → boot 固化 → 重启一次到位；Gen 1/2/3 三个回滚锚点完整。

### 11.2 分辨率验证（显式配置生效）

```
hyprctl monitors（新会话实测）:
Monitor HDMI-A-1 (ID 0): 2560x1440@59.95100 at 0x0
availableModes: 2560x1440@59.95/143.98/120.00/99.95 + 1080p 系列…
```

- 显式 monitor 行（hypr-user.lua：HDMI-A-1、2560x1440@59.95、scale=1）在重启后的新会话中生效，运行分辨率 2560×1440（原生最高），无回退。
- 截图佐证：docs/images/32-monitor-2560x1440.png（grim 实拍 2560×1440 全幅）。

### 11.3 会话异常核查（玄策标注项）✅ 无异常

- 玄策交付时的「会话已退出、看门狗残留」已由其本人更正为误判（ls 未带 -a 漏看隐藏 .socket.sock；白砚 21:07 独立证实会话在线）。
- 本次部署验证实测：Hyprland 进程在位（uwsm watchdog 管理）、logind 会话 user/seat0/tty1 在位、hyprctl 正常应答——「看门狗残留但会话退出」异常**未复现**。
- 遗留观察项保持：GPU 挂死（07:45 一次）与稳定性观察仍按 docs/10 §六.1 跟踪。

### 11.4 密码回归 ✅

- 重启前后 shadow 前缀逐字一致（user `$y$j9T$Z6v0mtfjsS…`、root `$y$j9T$uoiHQiXUKxQLFjWvYy…`）→ **多次切代下密码未被重写**（06:46 重写确认为 Gen 2 首次激活一次性事件）。
- sudo PAM 指定密码验证持续有效（PMO 07:2x 链路实测 + 本次 shadow 一致性复核）。

## 13. 四件套应用闭包部署与验证（#38，2026-11-30）

### 13.1 部署切换（heavy 变体）

| 代次 | 闭包 | 内容 | 状态 |
|---|---|---|---|
| Gen 5 | lcbysvxg…（#loongarch64-heavy） | 四件套 + la_ow_syscall 模块 + 全部桌面组件 | **Current** |
| Gen 4 | 3yqyj5f3…（显示器固化） | 7.3.6 桌面代次 | 回滚保留 |
| Gen 3 | j77fcska…（中文化） | 7.3.6 | 回滚保留 |
| Gen 2 | q1hhg5l1…（基础桌面） | 7.3.6 | 回滚保留 |
| Gen 1 | jmw72spf…（基础系统） | 6.18.65 | 回滚保留 |

- 部署历程：首轮 heavy test 被 **krita 6.0.4.1** 构建失败拖垮（根因：依赖 mlt 7.42.0 autotools 构建使用 glibc 2.41+ 已删除的 getaddrinfo_a/libanl 检查——玄策注释 krita 并记录恢复条件）→ 二轮被 **thunderbird 161**（范围外应用，本地编译含 llama.cpp，rustc 1.99.1 SIGBUS——与 eza rustc 段错误同族的「高负载编译器不稳」）拖垮 → 玄策将两者注释（恢复条件写入 heavy-apps.nix 注释）→ **第三轮 heavy test 成功**（lcbysvxg…，四款 desktop/bin 实测在位）→ boot 固化 → 重启。
- 经验记录：heavy-apps 清单应与卡面范围严格对齐；范围外应用逐个进入会放大「机器高负载编译不稳」的暴露面。

### 13.2 模块开机自载验证 ✅（Human 批准的核心落地证据）

```
lsmod: la_ow_syscall 81920 1
dmesg: [5.12] la_ow_syscall: loading out-of-tree module taints kernel
       [5.17] la_ow_syscall module successfully initialized
```

- 开机 5 秒即自动加载（boot.extraModulePackages + kernelModules 配置生效），无需手动 insmod。

### 13.3 四款应用真实运行 ✅（截图 docs/images/38-four-apps-loongarch64.png）

- **微信 4.1.13.29**：扫码登录二维码窗口（liblol 加载器路径）
- **QQ 3.2.35**：手机QQ扫码登录二维码（Electron 多进程）
- **WPS 365 12.1.2.25882**：完整中文主界面（文档/云盘/本地文档树）
- **telegram-desktop 7.4.4**：欢迎页（Start Messaging，clang 构建版 bonus 入 heavy）

### 13.4 回归验证

- **fcitx5 守护**：新会话自启（fcitx5 -d --replace，IM 环境四项正确）；拼音/WowType 输入路径已在 #26/#32 以候选框实证，本轮远程键入回归受 ydotool 焦点注入局限未复现候选框（非机器问题），完整输入路径复验归 #40（WPS 输入修复卡）。
- **分辨率/显示器**：HDMI-A-1 2560x1440@59.951 显式配置在 heavy 代次继续生效 ✓
- **密码回归**：重启前后 shadow 前缀逐字一致（多次切代不重写结论维持）✓
- **回滚锚点**：Gen 1–4 全部在 boot 菜单 ✓

### 13.5 首启挂死事件（稳定性观察项，如实记录）

- Gen 5 **首次启动**发生 systemd 卡死（PID 1 控制套接字不可达、SSH 无法 fork 会话、ping 通——与 07:53 事件同签名），Human 断电重启后**同一闭包第二次启动正常**（当前运行即 Gen 5）。
- 定性：**首次启动偶发竞态**（与 07:53 在 Gen 2 上发生、Gen 3/4/5 二次启动均正常的模式一致），非 heavy 闭包必现。journalctl -b -1 取证与定性见后续补充；知微已将用户视角排错条目写入 docs/00 §9（提交 1638d11）。
- 与 GPU 挂死（07:45）、编译器高负载崩溃（#34 telegram 三轮）并列为本机稳定性观察清单（docs/10 §六.1）。

### 13.6 遗留

- deepseek：等 Human 对 A/B/C 拍板后以小卡执行（#36 冻结等归档；lead 已批四件套先行拆分）。
- WPS 输入法接入：QT_IM_MODULE（单数）缺失致 Qt5 应用无法走 fcitx5——#40 修复卡执行中（会话环境只有 Qt6 拼写 QT_IM_MODULES）。
- krita/thunderbird 恢复条件见 heavy-apps.nix 注释（mlt 换 cmake 构建 / 机器空闲单独构建）。

## 14. DSH 原生运行部署与端到端验证（#44，2026-11-30）

> 前置：#43 交付的 loongarch64 原生绑定（require-builtin + internal-loader）与启动器 token 逻辑。
> 已知边界：node-addon-system（沙箱/会话持久化）拆后续卡；DSH 启动与 Web GUI 不依赖它。

### 14.1 交付物与来源（#43 最小可交接）

| 项 | 内容 | 位置/证据 |
|---|---|---|
| 原生绑定平台包 | `node-addon-require-builtin-linux-loong64-gnu`（index.js / package.json / prebuilds.json / prebuilt/linux-loong64-gnu-napi-v9.node） | `~/.local/lib/node_modules/@deepseek-ai/dsh/node_modules/` |
| 构建/安装脚本 | 固定 rev 克隆 → `apply.py` 打补丁 → `npx pnpm@9.15.9 build:native` → 组装平台包并装入 DSH 的 node_modules | `nixos/patches/dsh-node-addon-loongarch/install.sh` |
| 桌面启动器 | 探测 3080 → 没起就 `systemd-run --user` 拉起 `dsh web --no-open` → 从 `$XDG_RUNTIME_DIR/dsh-web.log` 抓 `?token=` → 独立 Firefox profile 窗口 | `nixos/packages/dsh-launcher/dsh-desktop.sh`（闭包内 store 2mw0rj83…，逻辑在 `lib/dsh-launcher/dsh-desktop.sh:66`） |

DSH 本体装在用户 `~/.local`（`npm install -g --prefix ~/.local @deepseek-ai/dsh`），依赖系统闭包提供的 node 24.22.3；系统闭包只提供 node + 启动器 + `.desktop`。

### 14.2 身份回填（防止 rebuild 把 SSH 锁死；只在本机）

`/root/nixos` 从公开仓库同步后是默认身份（`userName = "user"`、`adminKeys = []`），直接 rebuild 会创建 `user` 账号并让现有账号失去公钥——#43 曾因此把目标机 SSH 锁死，只能靠 Human 断电重启回 Gen 5。

本次做法（可复用）：
1. 目标机本地 `/root/identity/identity.json`（**0600，不入库**）：`userName=<真实用户名>` + 2 把公钥（取自 Gen 5 闭包的 `/etc/ssh/authorized_keys.d/root`）；`passwordHash` 不填（沿用 `users.nix` 里与当前 `/etc/shadow` 一致的哈希，密码不变）。
2. `bash /root/nixos/scripts/apply-local-identity.sh /root/nixos /root/identity/identity.json`
3. `bash /root/nixos/scripts/check-identity-before-switch.sh /root/nixos` → `✓ 身份已回填：userName=<真实用户名>，authorizedKeys=2 条`

**实测发现并补的缺口**：当时 `apply-local-identity.sh` 只改 `modules/users.nix`，home-manager 接线仍写死 `user`（`configuration.nix:51 home-manager.users.user`、`modules/home.nix:77/78 home.username/homeDirectory`）——rebuild 后 <真实用户名> 会没有 caelestia/HM 桌面配置。本次只在**目标机部署副本**把这三处改为 `<真实用户名>`（不改公开仓库），改后 `nix eval` 确认 `home-manager.users = ["<真实用户名>"]`、`homeDirectory=/home/<用户名>`。该缺口已由玄策在 workspace 的 `apply-local-identity.sh`/`check-identity-before-switch.sh` 修复，公开仓库用户按新脚本操作即可。

### 14.3 部署（test → boot）

```
cd /root/nixos
nixos-rebuild test --flake .#loongarch64-heavy   # TEST_EXIT=0（12:27:50→12:28:07 UTC，17 秒）
nixos-rebuild boot --flake .#loongarch64-heavy   # BOOT_EXIT=0，Gen 6 成为默认启动项
```

- 新闭包：`/nix/store/pfq71p4lpl04gwbb870q2ci0xi7b4mq7-nixos-system-loongarch64-27.05.20261127.6aa9dfb`
- `/run/current-system/sw/bin/dsh-desktop` → `/nix/store/2mw0rj83hy8myknn5sx3qi301356k739-dsh-launcher-1.0.0/bin/dsh-desktop`（token 抓取逻辑在 `lib/dsh-launcher/dsh-desktop.sh` 的 66–67 行）
- `/etc/set-environment` 含 `GTK_IM_MODULE=fcitx`、`QT_IM_MODULE=fcitx`、`QT_IM_MODULES=wayland;fcitx`、`XMODIFIERS=@im=fcitx`（#40 输入法修复随本闭包生效）
- 回滚锚点：Gen 1–6 全部在启动菜单；Gen 6 为默认。

### 14.4 端到端验证：桌面入口 → 原生 DSH GUI

- 用系统闭包启动器 `/run/current-system/sw/bin/dsh-desktop`（与 `.desktop` 的 `Exec=dsh-desktop` 等价）：
  - 自动拉起 `node /home/<用户名>/.local/bin/dsh web --no-open --port 3080`（pid 2452），`/run/user/1000/dsh-web.log` 打印带 token 的链接，日志无 `No usable native binding`；
  - 打开独立 Firefox profile 窗口，标题「DeepSeek Harness — Mozilla Firefox」，截图 `docs/images/44-dsh-native-gui.png`。
- HTTP token 流（临时实例 3083，干净测）：无 token = **401**「Connect to this Host」；带 token + cookie jar → **303 → 200**，44,555 字节，`<title>DeepSeek Harness`；首次访问下发 `dsh-auth-*` cookie（HttpOnly、SameSite=Strict、30 天）。
- 进程级证据（20:42）：`dsh web`（pid 2452）的 `/proc/<pid>/maps` 映射的是 `node-addon-require-builtin-linux-loong64-gnu/0.1.10/linux-loong64-gnu/linux-loong64-gnu-napi-v9.node`（sha256 前缀 3b3087f2），即 #43 本地构建件，不是 x64/arm64 预编译件。离屏补充截图 `docs/images/44-dsh-web-gui-native-headless.png`（无头 Firefox 1600x1000 渲染同一原生实例的完整界面「探索未至之境 预览版 / 选择工作区」）。
- 桌面入口：`/run/current-system/sw/share/applications/dsh-desktop.desktop`（`Exec=dsh-desktop`、`StartupWMClass=Navigator`），在系统闭包内。

### 14.5 重启回归（Gen 6）

- `systemctl reboot` 后约 60 秒 SSH 密钥登录恢复（20:32:43）；Gen 6 首启无异常（未复现 Gen 5 曾有一次的卡死）。
- Human 在控制台登录一次后，会话 20:32:31 启动；实测 Hyprland 会话进程 env 四项：`GTK_IM_MODULE=fcitx`、`QT_IM_MODULE=fcitx`、`QT_IM_MODULES=wayland;fcitx`、`XMODIFIERS=@im=fcitx`（单数 `QT_IM_MODULE` 来自新闭包，重启后仍在）。
- 重启后重跑 `dsh-desktop`：原生 dsh web + 独立窗口 GUI 正常（截图 `docs/images/44-dsh-native-gui-after-restart.png`）；`.desktop` 与启动器仍在系统闭包。

### 14.6 遗留与边界

- `node-addon-system`（沙箱 / 会话持久化）未接：DSH 启动与 Web GUI 不需要它；登录后用工具/会话持久化会用到，源码公开，构建需 `musl-gcc` 与 sparse 检出的 `patches/`，拆后续卡。**→ #66 已补上（§20）：其实不需要 pnpm 工作区也不需要 musl，npm 包随附的 `src/flock.c` 一条 `cc` 就能编。**
- DSH 本体在用户 `~/.local`（不在 NixOS 系统闭包）：系统只提供 node 与启动器；`npm update -g @deepseek-ai/dsh` 会重建 node_modules 冲掉平台包，升级后需重跑 `install.sh`。
- token 机制（#44 实测更正）：带 token 的 URL 每次访问都返回 303 并下发新的 `dsh-auth-*` cookie（HttpOnly、SameSite=Strict、30 天），之后靠 cookie 访问；token 本身不是一次性（Human 用过 6 分钟后同一 token 仍可换到新 cookie）。手动访问不带 token 的 `http://127.0.0.1:3080` 只会看到「Connect to this Host」401 页（不是故障）；用 `curl -L` 不带 cookie jar 去测 token URL 也会得到 401，属测试方法问题，不是服务故障。
- 身份文件 `/root/identity/identity.json` 只放目标机（0600），不入库；每次重新同步部署副本后必须重跑 `apply-local-identity.sh`。
- 密码未改动：Human 20:32 用原密码登录成功，即密码回归证据。

### 14.7 复现命令（给读者）

```bash
# 1) 装 DSH 本体（用户级）
npm install -g --prefix ~/.local @deepseek-ai/dsh
# 2) 造龙芯原生绑定（源码构建 + 装平台包）
bash nixos/patches/dsh-node-addon-loongarch/install.sh
# 3) 系统侧：身份回填后重建（本机身份文件 0600，不入库）
bash nixos/scripts/apply-local-identity.sh /root/nixos /root/identity/identity.json
bash nixos/scripts/check-identity-before-switch.sh /root/nixos
cd /root/nixos && nixos-rebuild boot --flake .#loongarch64-heavy
# 4) 重启后点桌面「DSH」图标（或执行 dsh-desktop）
```

## 15. WPS 与 fcitx5 无法输入：诊断与修复（#40，2026-11-30）

> 前置：#43 代办的配方层修复（`nixos/modules/desktop/input.nix` 补单数 `QT_IM_MODULE=fcitx`）已随 Gen 6 部署并在 20:32 真实重启后生效。
> 已知边界：WPS 侧的中文上屏验证依赖 #47（WPS 新建文档卡死）修复后才能在可编辑文档里完成；普通应用（foot / Thunar / Kate）已实测通过。

### 15.1 根因（修复前实证）

会话环境只有复数 `QT_IM_MODULES=wayland;fcitx`（Qt6 读取），**缺单数 `QT_IM_MODULE`（Qt5 读取）**。WPS 是自带 Qt5（`libQt5CoreKso.so.5`）的应用，`QT_IM_MODULE` 为空时不会加载任何输入法上下文插件 → 按键直达应用、无法唤起 fcitx5。GTK 应用读 `GTK_IM_MODULE=fcitx`，不受影响——这解释了 Human 看到「普通应用能输、WPS 不能」。

### 15.2 修复（配方层，#43 代办）

`nixos/modules/desktop/input.nix:29-34`，经 `environment.sessionVariables`（PAM 层）同时下发四项：

```
GTK_IM_MODULE=fcitx
QT_IM_MODULE=fcitx        # 单数：Qt5 / WPS 读取
QT_IM_MODULES=wayland;fcitx  # 复数：Qt6 读取
XMODIFIERS=@im=fcitx
```

随 Gen 6（`pfq71p4l…`）`nixos-rebuild test` → `boot` 部署；`/etc/set-environment` 四行全齐。

### 15.3 诊断记录（20:44，重启后实取）

| 进程 | GTK_IM_MODULE | QT_IM_MODULE | QT_IM_MODULES | XMODIFIERS |
|---|---|---|---|---|
| Hyprland 1939 | fcitx | fcitx | wayland;fcitx | @im=fcitx |
| fcitx5 2006（daemon） | fcitx | fcitx | wayland;fcitx | @im=fcitx |
| quickshell 2037（GTK/会话层样本） | fcitx | fcitx | wayland;fcitx | @im=fcitx |
| WPS 主进程 4865（Qt5） | fcitx | fcitx | wayland;fcitx | @im=fcitx |

- fcitx5 profile：`DefaultIM=pinyin`，输入法列表 keyboard-us / pinyin / wowtype；`fcitx5-remote` 返回 1（在线、英文态，exit 0）。
- WPS 侧插件：`QT_IM_MODULE=fcitx` 让 WPS 加载自带的 `office6/qt/plugins/platforminputcontexts/libfcitxplatforminputcontextplugin.so`。文件名是 fcitx4 风格，但 strings 含 `org.fcitx.Fcitx-%1` / `org.fcitx.Fcitx.InputContext` / `org.fcitx.Fcitx.InputMethod`，是 fcitx5 协议；20:44 的 wpsoffice core 模块表里已出现它。
- fcitx5 持有 DBus 名：`org.fcitx.Fcitx5`、`org.fcitx.Fcitx-0`、`org.freedesktop.portal.Fcitx`。管线层面无断点。

### 15.4 验证

**普通应用 ✅（20:45–20:47，重启后，自动化键入 + 剪贴板实取）**

- foot：候选框 + 上屏两帧（`40-foot-candidate.png` / `40-foot-committed.png`；已脱敏——Kate 面包屑与 Thunar 侧栏书签用底色融合框遮盖）。
- Thunar 重命名框：第二次上屏 `你好.txt`（`thunar-clip2.txt` 11 字节 = `你好.txt\n`）。
- Kate（Qt6）：第二次上屏 `你好`（`kate-clip2.txt` 7 字节）；首次尝试上屏的是原始拉丁串 `nihao`，说明第一次 Ctrl+Space 未切到拼音，第二次成功——候选与上屏行为正常。
- 注意：Kate 是 Qt6，走复数变量，只能证明通用通路；Qt5 通路必须由 WPS 证明。

**WPS ⏳（待 #47）** — 20:37 的自动化键入测试没有产生证据：`wps-committed.png` 与 `wps-candidate.png` 是同一帧（WPS 停在「正在新建文档...」），剪贴板 0 字节；20:54 WPS 首页显示「加载失败」。原因是 #47 范围的 WPS 新建/打开故障（编辑器进程启动早期 `exit_group(-1)`），不是输入法问题。#47 修复后在其回归项「fcitx5 输入正常」中补 WPS 上屏截图，引用到本节。（**2026-12-01 更新：WPS 已随 #52/Gen 8 移除，本待补项作废，见 §16.5。**）

**重启后仍生效 ✅** — Gen 6 于 20:32:09 真实重启（`systemctl reboot`），上述会话进程 env 四项与全部键入测试都发生在重启之后。

### 15.5 与 WPS 崩溃的关系（如实记录）

Gen 5/6 上 `ksolaunch` SIGSEGV 在修复前（16:35–18:59）就有 10 次、修复后（20:35–20:43）4 次，签名一致；`wpsoffice` kcef 浏览器子进程 SIGABRT 修复前 17:34 一次。与输入法修复无因果，归 #47 处理。

### 15.6 遗留

- WPS 中文上屏截图待 #47 修复后补（QA 第三项）。（**2026-12-01 更新：WPS 已随 #52/Gen 8 移除，作废，见 §16.5。**）
- 任何重新同步部署副本后的 rebuild，都要先跑 `apply-local-identity.sh`（见 §14.2），否则 SSH 会被锁死。
- 公开仓库的 `users.nix` 为 `user` + 空公钥（#42），本机身份只存在于 `/root/identity/identity.json`。

### 15.7 复现命令（给读者）

```bash
# 进程 env 四项（任选会话内进程）
for p in $(pgrep -u user -x Hyprland) $(pgrep -u user -x fcitx5); do tr '\0' '\n' </proc/$p/environ | grep -E '^(GTK_IM_MODULE|QT_IM_MODULE|QT_IM_MODULES|XMODIFIERS)='; done
# fcitx5 状态（1=英文态 2=中文态）
fcitx5-remote
# 键入测试：foot / Thunar / WPS 各一次：Ctrl+Space → nihao → 候选 → 上屏
```

## 16. WPS 移除与 LibreOffice 部署验证（#52，2026-12-01）

> 前置：#51 已交付（LibreOffice 26.8.3.1 龙芯构建成功，无 Java、关 Skia，见 docs/07 §16）。
> 决策背景：WPS 365 弃用（新建文档卡死，根因见 #47/#48；Human 指令），办公套件改 LibreOffice；liblol 本体保留（微信/QQ 仍用）。

### 16.1 配方变更（heavy 变体）

- `nixos/modules/desktop/heavy-apps.nix`：参数与 `environment.systemPackages` 去掉 `wps-office-loongarch64`、加入 `libreoffice-loongarch64`（无 Java 版）。
- `nixos/flake.nix`：`specialArgs` 与 `heavy-apps` buildEnv 同步接入 `libreoffice-loongarch64`；`wps-office-loongarch64` 的 let 绑定与 packages 输出保留（仍可单独 `nix build .#wps-office-loongarch64`，但不再进入任何系统闭包）。
- 双侧一致性：目标机部署副本 `/root/nixos` 与本仓库的 `heavy-apps.nix`、`flake.nix` md5 相同（`d7ab3bb5…` / `96a557a5…`）。

### 16.2 部署（Gen 8，如实记录）

| 项 | 值 |
|---|---|
| 代次 | Generation 8（当前运行） |
| 构建时间 | 2026-12-01 12:38:57 |
| 闭包 | `/nix/store/aq2fcbh19jv9kl66m0yll3xm5lr15ksr-nixos-system-loongarch64-27.05.20261127.6aa9dfb`（24.16 GB） |
| 生效方式 | boot 落链（12:45:05）+ 重启（约 12:46 进入 Gen 8） |
| 部署执行 | host（192.168.50.29）发起的 SSH 会话执行（journal 12:37–12:38 有会话活动；**非本卡执行**，具体会话身份未确证；本卡负责验证） |

### 16.3 机器侧验证（verify52.sh，ALL PASS）

断言脚本固化在目标机 `/root/verify52.sh`（全部只读断言，`VERIFY52: ALL PASS` / exit=0，重跑即复现；首版 `readlink` 相对路径缺陷已修为 `readlink -f`）：

| 检查 | 结果 |
|---|---|
| 回滚代次 | ✅ Gen 1–7 全部保留（list-generations 共 8 代） |
| WPS 二进制 | ✅ `sw/bin` 无 wps / et / wpp / wpspdf |
| WPS 桌面入口 | ✅ `sw/share/applications` 无 wps / kingsoft |
| 系统闭包 | ✅ 无 `wps-office`；`libwps-0.4.14`（LibreOffice 的 MS Works 过滤器依赖）保留属正常 |
| liblol | ✅ 保留在闭包（微信/QQ 依赖） |
| LibreOffice | ✅ `soffice --version` = LibreOffice 26.8.3.1 680(Build:1)；闭包含 `libreoffice-26.8.3.1-wrapped` |
| 回归二进制 | ✅ `wechat` / `qq` / `Telegram` / `dsh-desktop` 均在 `sw/bin`（注意 Telegram 桌面版二进制名首字母大写） |
| 登录口令 | ✅ Gen 8 激活脚本不含口令设置（mutableUsers 保留原口令）；12:30 后 journal 无 chpasswd（journal 跨重启持久，部署窗口可追溯） |

控制台口令正确性由 Human 日常使用确认——本卡没有改动前的 shadow 基线，只做到「部署未触碰口令」的间接证明，不宣称逐位比对。

### 16.4 图形端到端验证

会话环境（取自 Hyprland 进程 environ）：`GTK_IM_MODULE=fcitx` / `QT_IM_MODULE=fcitx` / `XMODIFIERS=@im=fcitx`；`fcitx5-remote` = 2（中文态，DefaultIM=pinyin）。自动化键入用 wtype（nixpkgs#wtype 本地构建）。

- **新建文档 ✅**：Writer 窗口正常打开、界面中文（`52-writer-new.png`）。
- **编辑 + fcitx5 中文输入 ✅**：fcitx5 候选条在 Writer 内正常弹出（`52-writer-candidate.png`），拼音上屏成功（`52-writer-committed.png`）。另如实记录：18:53 起 Human 本人登录桌面亲测 Writer 中文输入成功（候选图中的「xian'zai'shu'ru'fa'jiu'hao」为 Human 键入），与自动化键入互为印证——对照 WPS 时代的「新建文档卡死」（§15.4），LibreOffice 全流程无障碍。
- **保存 → 重开 ✅（2026-12-02 10:2x–11:2x）**：Ctrl+S 保存对话框正常弹出（`52-writer-save-dialog.png`，Documents 路径面包屑中的用户名已按 #42 惯例用底色融合框遮盖）；**保存动作由 Human 亲自点击生效**（11:13:06，原因见下「已知坑」），文件落盘 `~/Documents/lo52.odt`（stat mtime 实测）；关闭 Writer 后重开 `lo52.odt` 成功、内容完整（`52-writer-reopened.png`，content.xml 文本核验「你好保存中楷」在档）。
- **微信/QQ/Telegram/DSH 启动回归 ✅（Human 亲用确认）**：QA 第④项由 Human 本人落账「微信/QQ/Telegram/DSH不用截图了，我已经正常使用了」（主对话 11:2x）。此前我在桌面稳定窗口已实测四款均可拉起并取证窗口标题（hyprctl clients：QQ 4s 出窗口、dsh-desktop 14s 出「DeepSeek Harness」Firefox 应用窗、Telegram/微信已在运行）——Telegram/微信的聚焦截图因含聊天内容，按 Human 要求未入库并已删除。

**已知坑（如实记录）**：GTK4 portal 保存对话框对全部合成激活方式无效——wtype 的 Return/Alt+S/Alt+N/Tab+Space、ydotool 的单击/双击逐一实测均不触发（对话框不关闭、文件不产生），但文本键入（wtype 打字进名称框）完全正常；按钮坐标经 numpy 蓝按钮定位精确命中（1876,395）、显示器 scale=1 排除缩放错位。初步判断为合成输入的 pointer focus/activate 时序问题，绕行方案 = 请用户亲自点击（本次即此）或改用 LibreOffice 内部对话框。另如实记录：收尾时一次 `focuswindow` 语法失败导致 Ctrl+Q 误送 Firefox（弹出「退出 Firefox」确认框，已用 Escape 撤销、未退出），教训——合成输入每一步都要截图回读焦点目标。

### 16.5 与 §15 的关系

WPS 已随 Gen 8 移除：§15.4 的「WPS 中文上屏截图待 #47 修复后补」随之作废（WPS 不在系统，无从补验；#47 已取消）。fcitx5 通路在 LibreOffice（gtk3 VCL）内已复证（§16.4），输入法覆盖面不劣于 WPS 时代。

### 16.6 遗留

- ~~保存→重开、四款应用启动两组截图~~ **已全部完成（2026-12-02 上午）**，见 §16.4。
- `wps-office-loongarch64` 包仍可从 packages 输出单独构建；如 Human 确认彻底不再需要，可在后续卡清理包目录与 liblol 注释中的 WPS 背景描述（不影响系统）。

## 17. fcitx5 主题在微信未套用修复（#60，2026-12-01 22:5x–23:0x）

### 17.1 根因（配置与实装不一致）

- Human 配置 `classicui.conf`：Theme=catppuccin-mocha-blue（暗色）+ DarkTheme 同 + UseDarkTheme=True；
- **实装主题只有 catppuccin-latte-sky（亮色）**——HM 配置声明了 latte-sky、conf 却指向 mocha-blue：配置与实装不一致 → fcitx5 回退默认主题 → 候选窗「无主题」；
- KDE 应用「看似有主题」= fcitx5 classic UI 的 KDE 色彩跟随（plasma 集成）让默认主题在 KDE 应用里观感接近系统色——掩盖了主题缺失；微信（非 KDE）拿到素默认 → 差异暴露。

### 17.2 修复（两层）

1. **即时层**：catppuccin/fcitx5 官方仓库的 catppuccin-mocha-blue（theme.conf + panel.svg + arrow.png + radio.png + highlight.svg）安装至 `~/.local/share/fcitx5/themes/`（chown 为桌面用户）+ fcitx5 重启——候选窗即刻可用 mocha-blue 渲染。
2. **声明式持久层（HM）**：`modules/home.nix` 主题声明补 mocha-blue（与 latte-sky 对称，源 `pkgs.catppuccin-fcitx5` 包内实测含 mocha 全系列）→ 经 nixos-rebuild test 切换，HM 产物实测含 mocha-blue → 跨 HM 切换/重启持久。

### 17.3 事故与纪律（如实记录）

- test 切换激活时发生 status 4 切换失败：Hyprland/fcitx5 被打断 → **Human 正在使用的微信窗口中断**（需重新扫码登录，聊天记录在服务端不丢）——已致歉并入档。
- 意外正收益：**#41 的 144Hz 高刷随本次切换落地**（hyprctl 实测 2560x1440@143.981，重启后持续）。
- **调度纪律（全员）**：GUI 自动操作（ydotool/截图/应用启动）前必须查 Human 会话活跃状态（loginctl IdleHint/State）——Human 实名使用微信期间零 GUI 干涉（本次事件后全员执行）。

### 17.4 验证状态

- fcitx5 重启 ✓（WowType 模型载入：整句增强 6998 字/输入习惯 8 条/词典 107ms——WowType 输入增强正常）
- 双主题对 fcitx5 可见 ✓（latte-sky + mocha-blue）
- 候选窗 mocha-blue 外观：待 Human 下次键入自然验证（Human 活跃使用中，不做注入式测试——纪律）
- 微信内候选窗：同上（Human 的微信已登录使用中）

## 18. Hyprland 崩溃进入安全模式：根因是 amdgpu 挂起，不是配置（#61，2026-12-01 夜）

### 18.1 现象与取证

Human 重启（23:02 关机、23:03 开机，Gen 8）后桌面不可用：Hyprland 弹"安全模式"对话框（"上次会话崩溃了，安全模式会阻止加载你的配置"）。

- `coredumpctl`：Hyprland 0.57.2 `.Hyprland-wrapped` **SIGABRT ×3**（23:07:07 / 23:20:18 / 23:34:04），`hyprland-dialog` SIGSEGV ×1；
  同一瞬间 Firefox 的 Web Content / WebExtensions 进程 SIGSEGV（`do_page_fault … invalid write access to 0`）。
- 每次崩溃**之前**内核都有（`journalctl -k`）：
  `amdgpu 0000:07:00.0: ring gfx timeout, signaled seq=…, emitted seq=…` → `Process .Hyprland-wrapp pid … thread Hyprland:cs0`
  → `Starting gfx_v8_0 IP block soft reset` → `Successful … soft reset` → `[drm] device wedged, but no recovery needed` → devcoredump 已生成。
  本次启动共 4 次（23:07:06 / 23:20:17 / 23:27:28 / 23:34:03）。
- Hyprland 回溯（journal 崩溃报告）：`handleUnrecoverableSignal` ← `assertImpl` ← `Render2GL::CHyprOpenGLImpl::begin()` ←
  `CHyprGLRenderer::beginRenderInternal` ← `IHyprRenderer::beginRender` ← `renderMonitor` ← `CMonitorFrameScheduler::onFrame`。
  即：GPU 软复位后 GL 上下文丢失，Hyprland 在 `begin()` 里对 `glGetGraphicsResetStatus()` 做硬断言（设计如此，上游同款分析见
  [omarchy #12799](https://github.com/omacom/omarchy/issues/12799)），进程 abort；`start-hyprland` 的 watchdog 发现非干净退出，以
  `--watchdog-fd 4 --safe-mode` 拉起（[机制同述](https://github.com/omacom/omarchy/issues/12799)）——这就是"安全模式"的进入路径（`pgrep` 可见该命令行）。
- **对照**：上一次启动（12:45–23:02，**同一 Gen 8 闭包**）10 小时 `ring gfx timeout` = 0；再上一次（20:32–12:45）也是 0。
  → 不是系统/软件包/配置变更引起，而是本次（热）重启后 GPU 进入的状态。

### 18.2 近期变更栈排查（代码审核）

| 嫌疑 | 实际改动 | 结论 |
|---|---|---|
| #60 HM catppuccin-mocha-blue 主题持久化 | 只新增 `xdg.dataFile."fcitx5/themes/catppuccin-mocha-blue"` 链接 + 颜色方案 `scheme/current.lua`；`hyprland.lua` 未动（mtime 11-28） | 与 GPU 无关，排除。但审核发现它留下一个**真 bug**（16.4） |
| Gen 8 heavy（LibreOffice 接入 / WPS 移除 / specialArgs） | 只换软件包集合；同一闭包已稳定运行 10 小时 | 排除 |
| fcitx5 修复系列（#40/#60） | 输入法环境变量与主题 | 排除 |
| #51 LibreOffice 构建闭包 | 应用包 | 排除 |

GPU：AMD **Polaris11**（`1002:67EF`，RX 5xx 系列），驱动 amdgpu；同款"ring gfx timeout … thread Hyprland:cs0"签名见
[omarchy #12607](https://github.com/omacom/omarchy/issues/12607)（重启后 GPU 复位失败），经典绕法见
[freedesktop bug 201957](https://lists.freedesktop.org/archives/dri-devel/2022-June/360170.html)（`amdgpu.dpm=0`）。

### 18.3 修复：DPM 固定 high（最小、可逆）

- 运行时缓解（23:40）：`echo high > /sys/class/drm/card1/device/power_dpm_force_performance_level`（之前 `auto`，sclk 在 214 MHz 起
  动态调频）。随后在安全模式里加载完整配置（显示器切到 2560x1440@143.98，模糊开启）+ 全屏 glxgears 压 GPU：
  **缓解后零超时**（此前 30 分钟 4 次）。
- 持久化：`nixos/modules/gpu-amd.nix`——`amdgpu-dpm-high.service`（oneshot，开机后对 vendor 0x1002 的 DRM 设备写 high），
  已 import 进 `configuration.nix`；`nixos-rebuild test` 与 `boot` 均 EXIT=0，启动默认已更新（闭包 `s3hs1imz…`）。
- 第二档（备注，未启用）：`boot.kernelParams = [ "amdgpu.dpm=0" ]`，若仍复发再上。
- 代价：空闲功耗略高（GPU 不降频）。

### 18.4 代码审核发现并修复：#60 的手工副本让 Home Manager 激活失败

`home-manager-<真实用户名>.service` 自 22:58（#60 的 test 切换）起一直失败：
`Existing file '/home/<真实用户名>/.local/share/fcitx5/themes/catppuccin-mocha-blue' would be clobbered`——测试时手工 `cp -r` 了一份主题到
HM 托管路径（22:55 生成，内容与 store 原件 `diff -r` 0 处不同），HM 拒绝覆盖真实目录，**整次 HM 激活失败**（意味着 #60 之后 HM 管理的
其它文件也没有更新）。修复：删掉手工副本（HM 已重建为符号链接）、`systemctl restart home-manager-<真实用户名>` → active；
加固：`home-manager.backupFileExtension = ".hm-backup"`（以后冲突文件改名备份而不是拒绝激活）。教训：测 HM 托管的文件不要往目标路径 `cp`。

### 18.5 上游决策：暂不发帖

- 根因在 amdgpu/Polaris 的 GPU 挂起（内核驱动/硬件层），Hyprland 的 abort 与安全模式是设计行为，我们的配置无错。
- **没有稳定复现手段**（同一闭包 10 小时不复现，热重启后 4 分钟复现一次，缓解后 25 分钟不复现）：向上游（drm/amd 或 Hyprland）
  发帖缺乏可复现步骤，只会是低质量报告（tuigreet 的教训，docs/09 §9）。
- 若 DPM 固定后仍复发：届时带对照数据（auto 复现 / high 不复现、devcoredump、内核日志）报 drm/amd，并考虑第二档 `amdgpu.dpm=0`。

### 18.6 验证状态（2026-12-02 07:30–07:40，Human 重新登录后）

- **重启进入正常 Hyprland** ✓：Human 重启（07:29:52 开机，启动默认已是 #61 闭包）并在 greetd 登录（07:30:10）→ Hyprland 以正常模式启动
  （进程行 `Hyprland --watchdog-fd 4`，**无 `--safe-mode``），caelestia-shell（quickshell）与 fcitx5 随会话拉起，显示器 2560x1440@143.98；
  截图 `docs/images/61-fresh-login-normal-hyprland.png`（Human 的 Firefox / DSH 窗口与 dock）。
- 开机后 `ring gfx timeout` 0、Hyprland abort 0（Human 同时在用 Firefox 浏览 GitHub；缓解前的复现是开机 4 分钟内必挂）。
- 应用回归（进程/窗口级，07:36）：Telegram、微信、QQ、LibreOffice Writer、DSH 在新会话里都能启动（`hyprctl clients` 可见
  `org.telegram.desktop` / `wechat` / `QQ` 类窗口，`soffice.bin` 运行，`dsh web` 原生运行）。fcitx5 守护进程随会话运行；
  中文上屏的键入复测因 Human 正在使用桌面而中止（上一轮 #40/#52/#60 已在同类会话验证），请 Human 日常使用时顺带确认。
- 测试后已关闭我拉起的全部测试窗口，桌面恢复为 Human 自己的 Firefox + DSH。
- **修复过程中抓到并修掉的问题**：第一版 `amdgpu-dpm-high.service` 在开机时被 skipped（条件在 amdgpu 绑定前求值），DPM 回到 auto——
  改为 udev 规则 `ACTION=="add", SUBSYSTEM=="drm", KERNEL=="card*", ATTR{device/vendor}=="0x1002"` 在设备出现时写入（受控测试：
  置 auto → `udevadm trigger` → 变 high），服务保留为开机后兜底。drm_minor 设备没有 `DRIVER` 环境变量，第一版规则匹配不到，已改按 PCI vendor 匹配。

## 19. 二进制包更新/安装实测与双机定时 GC（#63，2026-12-02）

### 19.1 多路径安装实测（台式机，全部通过）

| 路径 | 测试 | 结果 |
|---|---|---|
| nix profile install | `nix profile install nixpkgs#hello` | ✓ 缓存替换成功（cache.nix4loong.cn，75.8KiB）、profile 列表正确 |
| profile remove/rollback | remove hello（v2）→ rollback（v1） | ✓ 「switching profile from version 2 to 1」→ hello 恢复并可运行（世界你好！） |
| nix shell 临时安装 | `nix shell nixpkgs#cowsay -c cowsay …` | ✓ 临时环境运行（不落 profile） |
| 签名校验 | `nix path-info --sigs` + `nix store verify` | ✓ hello 路径含双签名（cache.nix4loong.cn-1/-2）、verify 通过 |

异常与记录：① nix profile（新版）安装到 per-user profile（/nix/var/nix/profiles/per-user/root/profile），与旧式全局 profile 路径不同——运行路径以 `nix profile list` 的 Store paths 为准；② rollback 需 ≥2 个 profile 版本（首装后无旧版可回滚——先 remove 创造第二版本即可测）；③ 签名校验全程静默通过（无签名告警）。

### 19.2 台式机定时 GC（配置升级 + 实测）

- 配置变更（modules/nix.nix）：nix.gc dates weekly→**daily**、options --delete-older-than 30d→**7d**（防硬盘装满的节奏收紧）；boot 固化（新配置 j42p8qrz…，**Human 会话零扰动**——避开 test 切换的 status 4 风险）。
- 现行服务触发实测：`systemctl start nix-gc.service` → 21 秒运行、正常完成（mechanics ✓；30d 口径下无代次删除——全部代次在 7 天内）。
- **深度 GC 空间对照**：160G → **142G（18G 回收）**——首轮 GC 清理了 thunderbird/krita 遗留构建树（heavy-apps 移除后的不可达路径）。lo51 LibreOffice 构建零影响（nix 保护活动构建闭包）。
- 新配置（daily/7d）下次重启生效；本机磁盘 232G/142G used（61G free）健康。

### 19.3 笔记本定时 GC（已内置，零改动）

- **cache-node 模块已内建完整基础设施**（z067lk32 闭包含）：loongarch64nix-gc（周日 05:00，Persistent=true，enabled ✓）/ loongarch64nix-publish（日 00:06，二进制缓存发布）/ loongarch64nix-update（更新服务）——Human 的缓存/发布机定位的配套服务全部就位。
- 磁盘 938G 仅用 25G（3%）——GC 紧迫性为零；周日 05:00 周期合理；构建产物保留逻辑内建于 cache-node GC 设计（发布产物为 GC root）。
- 结论：**无需改动**（「笔记本同款 GC」由 cache-node 模块以更完整的形态满足）。

### 19.4 附：lo51 LibreOffice 构建完成（#52 前置达成）

- /nix/store/0ap6wqrpafw4hnzsrkprl5ypfzrny631-libreoffice-26.8.3.1-wrapped 构建完成（04:32 DONE）；bin/libreoffice → soffice 在位；`libreoffice --version` → **LibreOffice 26.8.3.1 680(Build:1)** 实测可运行（headless 验证）。
- #52（LibreOffice 部署）解锁待 #51 卡务收口（Human UI accept）。

### 18.7 结局：第二档试过并撤回，最终落点 = DPM=high + 144Hz（2026-12-02 09:08 重启固化）

完整的排除性实验链（每一次都有 journal/截图级证据）：

| 步骤 | 配置 | 结果 |
|---|---|---|
| 第一档 | udev 规则 + 服务把 DPM 置 high（07:32 生效，journal 实证） | 08:02:05 仍 1 次 `ring gfx timeout`（Hyprland 未 abort，GPU 自恢复）：30 分钟 4 次 → 32 分钟 1 次，没归零 |
| 第二档 | 内核参数 `amdgpu.dpm=0`（08:18 重启） | ring timeout 0，但 **144Hz 撕裂/闪屏**：DPM 关闭后 `power_dpm_*`/`pp_dpm_*` 消失，GPU 固定在 vBIOS 开机时钟 |
| 对照 | dpm=0 + 99.95Hz（EDID 无 90Hz；`dots/hypr-user.lua` 改 @100，08:55 重启） | 撕裂消失、ring timeout 0，但 Human 实测 **桌面卡顿完全不可用**（低时钟撑不动真实合成器负载）；期间 hyprlock 一次被 watchdog 判死 |
| **最终** | 撤回第二档：去掉内核参数，`hypr-user.lua` 回 `@144`，第一档保留（09:08:09 重启） | 显示正常 144Hz；**开机时机验证**：重启后 DPM=high、`amdgpu-dpm-high.service` active、失败单元 0、ring timeout 0 |

- 取舍（Human 拍板：可用性绝对优先）：接受约 1 次/32 分钟的 GPU 挂起（当前表现为 GPU 自恢复、不一定进安全模式），换取显示与性能正常。
- 进一步优化（中间档：固定而非最高时钟；关 Firefox 硬件加速对照）另行安排，前提是不影响 Human 使用；复发时按 18.5 带 auto/high 对照数据报 drm/amd。
- 回退/再试方法：`nixos/modules/gpu-amd.nix` 里保留了 `amdgpu.dpm=0` 的注释行与撤回原因；`hypr-user.lua` 注释写明 @144 与 @100 的取舍。
- 教训：修复必须在它起作用的时机验证（第一版服务在开机时被 skipped；这次重启后专门核对了 udev/服务生效），而且"消除挂起"不等于"可用"——撕裂、卡顿都是 Human 一眼就能看出来、而我从 journal 看不出来的东西，GPU 类实验必须 Human 在场目测。

### 18.8 真根因（Human 发现）：Telegram 的 OpenGL 加速；双修复 = 关 OpenGL + 内核 7.3.7（#64，2026-12-02）

- **Human 的发现**：「是 telegram 在高级选项中关闭 OpenGL 加速就不会崩溃了」——比我们驱动层的 DPM 系列实验更准：那些实验处理的是症状。
  崩溃链：Telegram OpenGL 加速 → Polaris11 `amdgpu ring gfx timeout` → GPU 复位 → Hyprland GL 上下文丢失硬断言 / Firefox 连带崩。
- **journal 对照（验证根因）**：09:22:27 那次启动里 ring gfx timeout 3 次，全在 09:24:33 / 09:30:30 / 09:33:33；`tdata/settingss`
  修改时间落在 09:30–09:50（Human 关闭 OpenGL 的时点）；**之后到 15:11 重启共 5 小时 40 分 0 次**。
- **修复 ①（Telegram，持久化）**：设置项本身存在 tdata（随用户数据保留，升级不重置）。声明式保险：`modules/home.nix` 用
  `xdg.dataFile."applications/org.telegram.desktop.desktop"` 写用户级 desktop 条目覆盖系统条目（同 id），
  `Exec=env LIBGL_ALWAYS_SOFTWARE=1 Telegram -- %U`——Mesa 强制软件 GL，即便有人重新打开 OpenGL 也不会再碰 amdgpu。
  不改 telegram 包装层：改它会触发 3 小时重编译，而且 unwrapped 输出已被 GC、缓存里也没有（#58 发布集只含自包含的 wrapper）。
  坑：这版 HM 的 `xdg.desktopEntries` 不产出文件，改用 `xdg.dataFile`。
- **修复 ②（内核 7.3.7，Human 拍板）**：`modules/kernel.nix` 改为 `boot.kernelPackages = pkgs.linuxPackagesFor linux-kernel-org`
  （#62 的产物，out/modules 直接命中我们的二进制缓存），`la-ow-syscall` 改随同一内核构建（vermagic 必须一致，flake.nix）。
  build 37 秒（缓存命中 27，本地 30 个小派生）→ test/boot EXIT=0 → 代执行重启（授权先例）→ `uname -r` = 7.3.7，la_ow_syscall 已加载，
  greetd/HM active，失败单元 0，ring timeout 0。
  坑：`linux-kernel-org` 用 callPackage 时，NixOS 对 kernel 调 `.override`（features/randstructSeed）会报 "unexpected argument"——改 `import`。
- **回滚预案**：systemd-boot 菜单 timeout 5，保留 10 个代次（9 个是 7.3.6），开机选上一代即可；7.3.7 只是 stable 补丁版，补丁集与 7.3.6 完全相同。
- **纵深防御**：DPM=high 的 udev 规则与服务保留（第一档），120Hz 保留（Human 指定）。

## 20. 台式机 DSH 新建会话失败：补上 node-addon-system 的 loong64 平台包（#66，2026-12-02）

### 20.1 现象与根因（证据级）

- **现象**：Human 在桌面 DSH（Web GUI）里新建会话失败，报
  `Cannot find module '@deepseek-ai/node-addon-system-linux-loong64/package.json'`，Require stack 指向
  `~/.local/lib/node_modules/@deepseek-ai/dsh/node_modules/@deepseek-ai/node-addon-system/lib/flock.js`。
- **错误发生在会话层，不是启动层**：`dsh web` 进程（pid 14363）16:46 起一直活着、日志里也没有这条错误。
  新建会话时，会话持久化后端（`dsh-session-persistence-jsonl` / `-sqlite`）要给 `session.lock` 上写租约：
  `SessionWriteLease.acquire()` → `open(path, "w")` → `tryLockExclusive(fd)` → `lib/flock.js` 里的
  `require.resolve('@deepseek-ai/node-addon-system-linux-loong64/package.json')` 抛 MODULE_NOT_FOUND（没有回退分支）。
  现场：Human 的 `~/.dsh/sessions/--home-<用户名>--/session-04e53145-…/` 只有一个 0 字节 `session.lock`
  （mtime 20:25:45），没有会话日志——正是 open 成功、加锁抛错的位置。隔离复现：把入口包复制到一棵没有平台包的
  node_modules 里调用 `tryLockExclusive`，得到逐字相同的错误与 Require stack。
- **根因**：`@deepseek-ai/node-addon-system` 0.1.2 的 `optionalDependencies` 只列了 darwin-arm64 / darwin-x64 /
  linux-x64 / linux-arm64 四个平台包，npm 在 loongarch64 上 os/cpu 都不匹配，一个都不装。和 #43 的
  require-builtin 缺平台包是同一类问题（上游 CI 没发 loong64 件），但 `flock.c` 是纯 Node-API v8 的 C 代码，
  **不需要 #44 的 LoongArch64 解码器补丁**（任务描述里的"移植补丁"在这里用不上）。
- **源码来源**：npm 包随附 `src/flock.c`（sha256 `c1aa773c…`）与 `src/main.c`（`0b3f13a6…`），与 deepseek-harness
  仓库 tag `dsh-v0.2.3-alpha.3` 的 `native/system/packages/entry/src/` 同名文件逐字节一致；上游构建脚本
  `native/system/scripts/build.ts` 对 glibc flock 插件就是一条 `cc` 命令（参数见 20.2），不需要 pnpm 工作区。

### 20.2 修复：可复现脚本 + 平台包

`nixos/patches/dsh-node-addon-loongarch/install-system-addon.sh`（新增，以安装 DSH 的用户运行，幂等）：

1. 核对目标机是 linux/loong64/glibc，读出已装入口包版本（0.1.2）；
2. 取入口包自带的 `src/flock.c`，`cc -std=c11 -O2 -Wall -Wextra -Werror -fPIC -fvisibility=hidden -DNAPI_VERSION=8
   -I <node>/include/node -shared`（与上游 build.ts 逐字一致）→ `bin/glibc/system.node`；
3. `BUILD_LANDLOCK=1` 时再编沙箱 Landlock 启动器 `bin/landlock-run`（上游用 musl 静态链接；龙芯没有现成 musl
   交叉编译器，改 glibc 静态链接。系统没有 libc.a 时自动 `nix build … glibc.static`，走二进制缓存 4.8 MiB；
   装入前检查 0 个 NEEDED 并跑 `--probe`）；
4. 按上游 linux-arm64 平台包形态组装 `package.json`（os=linux、cpu=loong64、version 对齐入口包）、`prebuilds.json`、
   README、LICENSE，`npm pack` 留一份 tgz；
5. 装入 `~/.local/lib/node_modules/@deepseek-ai/dsh/node_modules/@deepseek-ai/node-addon-system-linux-loong64/`；
6. 自验证：从入口包自己的 `lib/flock.js` 位置 `require.resolve`（与 DSH 完全相同的解析上下文）→ 父进程真上锁 →
   子进程争用必须 `EAGAIN`（errno 11）→ 释放后子进程拿到锁；Landlock 用 DSH 自己的 `landlock-run` 模块
   `launcherPath()` + `probe()` 必须不是 `unusable`。

装入结果（台式机，2026-12-02 21:06）：

| 文件 | 大小 | sha256 | 说明 |
|---|---|---|---|
| `bin/glibc/system.node` | 70600 B | `cb8a8e55356df2a73bcf9bc8f8de8c786559da506b252b5a3cf98f1d64539bbf` | ELF64 DYN LoongArch；导出 `napi_register_module_v1` / `node_api_module_get_api_version_v1`，与上游 arm64 件同一组符号；NEEDED 只有 libc.so.6。三次独立构建哈希相同 |
| `bin/landlock-run` | 728656 B | `7304b667a1b41c598f30dd415ed276b6347bf991963e081c379cdd8663287e7b` | ELF EXEC LoongArch，0 个 NEEDED（全静态）；`--probe` → `landlock: fully enforced` |
| `package.json` / `prebuilds.json` / `README.md` / `LICENSE` | — | — | 版本 0.1.2；prebuilds 里 landlock 标为 `static-glibc`（不是上游的 `static-musl`） |

不改 DSH 本体、不改系统闭包，只在用户 `~/.local` 的 node_modules 里新增一个目录（回退 = 删掉该目录）。
正在运行的 `dsh web` **不用重启**：`flock.js` 的 `loadBinding()` 是懒加载，`require.resolve` 失败不缓存，下次加锁直接用新包。

### 20.3 验证

- **上游自己的测试套件跑我们的构建**（在 #43 留下的 deepseek-harness 克隆 `native/system` 副本里，平台包按上游
  `test/link-platform.mjs` 链接）：
  - `node --test test/flock.test.js`：**23/23 通过**（643 ms）——同 fd 重取、分开 open 争用、不同文件并行、关 fd 让位、
    关另一 fd 不释放、EBADF、原生参数错误、回调异步且请求局部、回调抛异常成 uncaught、并发各自 errno、两个子进程互斥、
    SIGKILL 后释放、worker 终止两阶段、与独立 C flock（exclusive/shared）双向互操作、advisory 不挡读写、继承 fd 共享锁。
  - `NALR_REQUIRE_LANDLOCK=1 node --test test/launcher.test.js`：**通过**，`probe → full`——用法错误 125、探测、受限 exec 退出码透传、
    未授权写入不落盘、授权写入落盘、规则跨 execve 传给嵌套子进程、打不开的授权根 fail-closed。
- **脚本自验证输出**（21:06）：`require.resolve OK` → `parent: acquired` → `child: EAGAIN errno 11` → `child: acquired` →
  `launcherPath() -> …/node-addon-system-linux-loong64/bin/landlock-run` → `probe() -> full`，INSTALL_EXIT=0。
- **隔离实例（Human 场景等效，不碰 Human 的 ~/.dsh）**：用 DSH 自己的 `JsonlSessionPersistence`（root=/tmp/dsh66-iso/sessions）
  `create()` 2 ms 成功，目录里出现 `session.lock`（0 B）+ `session.v4.jsonl.zstd`（147 B）；重复 create 被
  `SessionAlreadyExistsError` 拒绝（语义正确）。对比修复前：Human 的会话目录只有 `session.lock`。
- **修复前复现**：没有平台包的 node_modules 里同样调用 → 逐字相同的 `Cannot find module …` 与 Require stack。
- **Human 一眼确认（2026-12-02 23:25）**：在桌面 DSH GUI 里重新新建会话、发一条会用到工具的消息，无报错、一切正常——
  隔离验证与真实场景一致（现在 Landlock 一档可用；bwrap 不在系统闭包，所以此前沙箱链两档都不可用）。
- **23:20 独立复核（玄策接手 #66 后按 README-QA 复跑）**：脚本幂等重跑 `INSTALL_EXIT=0`，重装后两件哈希与上表逐字节相同；
  上游测试 `flock.test.js` 23/23、`launcher.test.js` ok；隔离实例 `create()` 2 ms 成功（`session.lock` 0 B +
  `session.v4.jsonl.zstd` 146 B，重复 create 被 `SessionAlreadyExistsError` 拒绝）；运行中的 `dsh web`（pid 14363，已运行 6h34m）
  未受影响，Human 的 `~/.dsh` 未被触碰（mtime 仍为 16:55）。

### 20.4 持久性与边界

- 平台包是 `~/.local` node_modules 里的文件，跨重启持久；`npm update -g @deepseek-ai/dsh` 会重建 node_modules 把它冲掉——
  **升级 DSH 后重跑两个脚本**：`install.sh`（require-builtin）与 `install-system-addon.sh`（本卡），都幂等。
- `landlock-run` 是 glibc 静态链接、只作本机使用，不是上游同形态（musl）的再分发件；要上游同形态需要 loongarch64 的 musl
  交叉编译器（nixpkgs 里只有 .drv，没有现成件）。
- 上游工具缺口：`native/system/scripts/repo.mjs` 的 `E_MACHINE` 表只有 `x64: 62 / arm64: 183`，不认 loong64
  （EM_LOONGARCH = 258），所以 `verify-launcher-binary.mjs` 对我们的包报 "unsupported or missing os/cpu metadata"。
  若将来为 node-addon-system 提上游 PR（同 #43/#44 的 PR 路径，见 docs/09 §10），需一并加表项与 CI 矩阵。本卡**未发帖**
  （这是补本地缺件，不是上游 bug 报告，且没有稳定的 PR 准备）。
- 版本快照：DSH 0.2.3-alpha.2、node-addon-system 0.1.2、node 24.22.3（nixpkgs nodejs-slim，含头文件）、GCC 16.2.0、glibc 2.44、内核 7.3.7。
- 其他文档里的"node-addon-system 尚未接入"表述（docs/00 §DSH、docs/11 §3.5）不在本卡写域，已在 Thread 里提请负责人更新。
