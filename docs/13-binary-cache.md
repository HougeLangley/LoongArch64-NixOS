# 13. 龙芯笔记本 3A6000：NixOS 二进制缓存打包机与分发（2026-12-01 起）

> 目标（Human 原话）：把龙芯笔记本 3A6000 变成 LoongArch64-NixOS 的**打包机**，持续构建二进制包并按 NixOS 官方方式
> 签名分发；台式机直接用预编译包安装；分发站点页面易懂；仓库文档同步 GitHub。

## 13.1 架构（三台机器，各管一段）

```
笔记本 192.168.50.244（loongarch64，8 线程，/nix 余 871G）        分发服务器 43.132.149.98（Arch x86_64，nginx）
  nix build → nix copy --to file:///srv/loongarch64nix-cache          /srv/http/cache/  ←  rsync
            ?secret-key=/etc/nix/loongarch64nix.secret（签名）  ───►  https://loongarch64nix.homebrewloongarch64.site/cache
																			          │
台式机 192.168.50.14（loongarch64）：substituters += 上面的 URL，trusted-public-keys += 公钥  ◄──┘
```

- **签名**：缓存私钥 `loongarch64nix-cache-1` 只存在于笔记本 `/etc/nix/loongarch64nix.secret`（600），
  公钥 `loongarch64nix-cache-1:dyh4+oDJs84HY7t3oK6erXfg1BSZtdQORzBTeFDgs5I=` 公开在落地页、README、本文件。
  这就是 NixOS 的标准二进制缓存形态：`nix-cache-info` + `<hash>.narinfo`（含签名）+ `nar/*.nar.xz`，客户端用公钥校验。
- **为什么是文件缓存 + rsync，而不是 nix-serve/harmonia**：分发服务器只有 1G 内存且是 x86_64，不装 nix；
  文件缓存是纯静态目录，nginx 直接服务，签名在打包机完成；依赖闭包由 `nix copy --to file://` 整体写入，不会漏依赖。
- **发布范围（Human 2026-12-01 拍板：free 与 unfree 全部发布）**：台式机当前系统闭包 1883 条路径里，464 条是上游两个缓存
  （cache.nixos.org、cache.nix4loong.cn）都没有、只有我们构建的（LibreOffice、telegram、rustc 文档、工具链、系统装配、liblol、字体图标，
  以及腾讯 QQ / 微信、金山 WPS 的官方二进制重打包）。`nix copy --to file://` 按**完整闭包**写入，所以缓存里是全部 1883 条
  （含上游已有的依赖）——这正是"相互依赖的软件要同时发布"的要求：客户端只配这一个缓存也不会缺依赖。
  unfree 包的再分发许可以各自厂商条款为准，落地页与 docs 如实标注。
- **压缩**：`file://…?compression=zstd&compression-level=5`（cache.nixos.org 同款；客户端 Nix ≥ 2.17）。默认 xz 单线程只有 ~1 MB/s，
  4.6 GB 要一小时；zstd 2 分钟写完 1883 条 narinfo / 1861 个 NAR，共 6.5 GB。

## 13.2 一次完整的发布流程（可重复）

```sh
# ① 笔记本：把要发布的 store 路径签名写入文件缓存（路径来自构建或从台式机 nix copy 过来）
nix copy --to 'file:///srv/loongarch64nix-cache?compression=zstd&compression-level=5&secret-key=/etc/nix/loongarch64nix.secret' $(cat /srv/publish-list.txt)
# ② 笔记本 → 分发服务器（只增不删；--delete 留给人工清理）
rsync -aW --partial /srv/loongarch64nix-cache/ root@43.132.149.98:/srv/http/cache/
# ③ 验证：从台式机看缓存能查到并命中
nix path-info --store https://loongarch64nix.homebrewloongarch64.site/cache /nix/store/<hash>-…
```

发布完成后在笔记本上跑 `nixos/cache-node/check-desktop-closure.sh` 校验台式机目标闭包的完整性（逐个 store 路径查分发服务器 narinfo；缺产物列出「本周因缺产物未更新」，分发服务器不通则报「无法判断」）。

### 13.2.1 两份身份与台式机闭包（2026-12-13 修）

发布作业每天构建两份闭包：台式机实际部署的配置（属性由 `nixos/deploy-attr.txt` 唯一给出，当前是 `loongarch64`）与笔记本。闭包哈希包含 `users.nix` 的身份内容，所以两份身份必须各用各的，不能拿笔记本的身份去构建台式机闭包（否则分发服务器上的「台式机闭包」带的是笔记本的公钥集，台式机视角有大量派生要本地构建，周更会被可替代性闸拒绝）。

- **台式机身份文件**：默认笔记本上的 `/root/identity/desktop-identity.json`（可用 `PUBLISH_DESKTOP_IDENTITY` 改）。root 专用、权限 600；只放两台机器本地，**不进仓库、不进证据、不在日志里回显内容**。
- **笔记本身份文件**：`/root/identity/identity.json`（`IDENTITY` 可改），只用于笔记本自己的闭包。
- **构建机的两棵源码树（别混）**：**部署树**是放行脚本 `gate.env` 的 `DEPLOY_FLAKE`（构建机 `/root/nixos/nixos`，台式机 `/root/nixos-git/nixos`），每次切换前的 sync/对齐更新它；**发布树** `/srv/loongarch64nix-src` 只在发布作业运行时对齐。两棵提交不同是正常的（发布树停在上一次发布的提交，下次发布前进）；台式机只有一棵部署树。预检会同时列出三棵树的 HEAD、是否等于 origin/main 与工作区改动数。
- **发布顺序**（`cache-node/publish.sh`）：对齐源码树 → 恢复身份相关文件到 origin/main（断言恢复后无本地改动）→ 套台式机身份并断言用户名/公钥条数一致 → 构建台式机配置（`loongarch64`，由 `nixos/deploy-attr.txt` 给出）→ 再恢复主线 → 套笔记本身份并校验 → 构建 laptop → 签名 → rsync → 发布后完整性断言。套台式机身份时不允许残留笔记本的公钥；发布结束前断言源码树是笔记本身份。
- **台式机闭包产物断言**：构建完台式机闭包后检查 `etc/ssh/authorized_keys.d/<用户>` 存在且公钥条数等于台式机身份文件里的条数，并拒绝残留占位用户 `user` 的公钥文件；不符则不签名、不发布（退出码 3）。**不用 `etc/passwd` 判断用户名**——NixOS 的 `/etc/passwd` 由激活脚本在切换时生成，不在系统闭包里；用户名是否进了用户表以源码树 `users.nix` 的断言为准（发布脚本里已做）。
- **属性名的唯一出处**：`nixos/deploy-attr.txt`（内容 `loongarch64`）。发布脚本、完整性校验、放行脚本的 `DEPLOY_ATTR` 默认值、周更单元的 `FLAKE_ATTR`、文档都以它为准；发布作业在构建前断言「放行脚本默认值」「周更脚本默认值」与它一致，周更单元文件落地后还必须引用同一个文件，不一致直接失败并说明是谁不一致。`loongarch64-heavy` 是 Hyprland/Caelestia 的并存备选（台式机不部署它）；从 2026-12-13 起发布作业只发布 `loongarch64`，不再更新 heavy 的产物（旧产物留在缓存里，理由：台式机实际装的是 `loongarch64`，继续构建并存备选会每天多花构建时间且没人消费）。
- **发布后完整性断言**：调用 `check-desktop-closure.sh --src <源码树> --identity <台式机身份文件>`。它会临时套用台式机身份、按 `nixos/deploy-attr.txt` 给出的属性求值台式机闭包、求值后恢复笔记本身份，并逐个路径查分发服务器。退出码 1（有缺失）→ 单元以「台式机闭包不完整」失败（退出码 4），台式机周更不得采用这批产物；退出码 2（无法判断/通路抖动）→ 只发「无法判断」告警、不判成不完整，避免把分发服务器抖动误报成缺产物。
- **求值输入（2026-12-19 加）**：发布一个闭包时，除了 `nix-store -qR` 的运行时闭包，还要发布闭包内各派生的固定输出输入（`inputDrvs` 中 `outputHash` 类派生、当前为若干源码 FOD）。这些输出不在运行时闭包里（IFD 如 `cargoLock` 从源码读文件时需要它），漏发会让台式机在求值阶段尝试从远端克隆/构建 FOD。`publish-artifact.sh` 已把求值输入随稳定缓存一起签名、同步并做 narinfo 校验；可单独运行 `publish-artifact.sh --cache stable --eval-inputs-only --closure <toplevel>` 补发。台式机周更前用 `readiness-check.sh` 的求值输入检查（`--eval-inputs-only` 供周更预检调用）确认每条求值输入都能从缓存取到。求值输入的收集只有一处实现：`readiness-check.sh` 预检也调用 `publish-artifact.sh --list-eval-inputs --closure <toplevel>`（可用 `READINESS_EVAL_COLLECT` 覆盖收集器路径）。
- **夜间管线告警分类**：`unstable-build/publish.sh` 的数据步/索引步同步耗尽重试用退出码 3 表示「构建已成功、分发失败」；模块的收尾告警按退出码分类，exit 3 会报「夜间管线发布失败（已构建已签名、未分发）」而不是「构建失败」，不再产生假告警。
- **「台式机视角 0 个待建」的端到端验证**：前提是台式机部署树与发布源码树在同一提交（周日的对齐步骤会把两者拉到同一提交；不一致时会把提交差异误判成身份差异，先核对两边的 `git rev-parse HEAD`）。台式机上只读验证：`nixos-rebuild dry-build --flake /root/nixos-git/nixos#loongarch64` 必须报告 0 个待构建。笔记本上的等价复现就是上一条的 `check-desktop-closure.sh`（同一身份口径 + 分发服务器逐路径查询）。
- **注意**：`check-desktop-closure.sh` 求值时会临时改动源码树上的身份文件（求值后恢复），不要与发布/更新作业同时运行，避免两份身份互相踩踏。

## 13.3 客户端接入（台式机与任何龙芯 NixOS 用户）

```nix
nix.settings = {
  substituters = [ "https://cache.nixos.org/" "https://cache.nix4loong.cn" "https://loongarch64nix.homebrewloongarch64.site/cache" ];
  trusted-public-keys = [
    "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
    "cache.nix4loong.cn-2:ezZrinY0iBgG5wY+KJOATVPjtNQnQI3skCWrur4rnPk="
    "loongarch64nix-cache-1:dyh4+oDJs84HY7t3oK6erXfg1BSZtdQORzBTeFDgs5I="
  ];
};
```

台式机仓库里对应 `nixos/modules/nix.nix`（本卡已加，优先级排在 nix4loong 之后：先问上游，再问我们）。

## 13.4 分发服务器（43.132.149.98）做了什么

- Arch x86_64，2 核 / 1G / 48G；`pacman -S nginx certbot rsync`；nginx 主配置精简为 `include /etc/nginx/sites-enabled/*.conf`。
- 站点 `/etc/nginx/sites-available/loongarch64nix.conf`：80 端口只做 ACME 验证 + 301 到 https；443 提供 `/srv/http`
  （落地页 `index.html`）与 `/cache/`（alias `/srv/http/cache/`）。证书：`certbot certonly --webroot -w /var/lib/letsencrypt -d loongarch64nix.homebrewloongarch64.site`，
  `certbot-renew.timer` 已启用（Arch 的 certbot 包没有 nginx 插件，所以用 webroot 而不是 `--nginx`）。
- 容量与带宽边界（实测）：48G 盘（首批 6.5 GB）；**入站带宽约 0.4–0.5 MB/s（≈4 Mbps）**——本机与笔记本到 VPS 的 scp 都是 ~400–540 KB/s，
  出站下载 ~1.4 MB/s。首批 6.5 GB 的 rsync 要 4–10 小时，是当前最大的瓶颈；日常增量（几十到几百 MB）可接受。
  若要缩短，需要 Human 换更高入站带宽的套餐，或在 VPS 前加对象存储/CDN。超过 35G 时按 13.6 的清理策略处理。

## 13.5 笔记本打包机状态（2026-12-01）

- NixOS 27.05.20261127.6aa9dfb（docs/12），内核 7.3.6；`/nix` 871G 空闲；Wi-Fi 信号 -40 dBm / 1200 Mbit/s（复制实测跑满）。
- 缓存密钥、文件缓存目录 `/srv/loongarch64nix-cache`（`nix-cache-info`：Priority 40，高于 nix4loong 的默认）。
- `systemctl is-system-running` 之前是 degraded：`greetd.service` 在无显示器下启动失败。`reset-failed` 后为 running，
  但它是系统单元（只读），**永久关闭要在笔记本的 NixOS 配置里做**（`services.greetd.enable = false` 或加显示器后自然恢复）。
- 第二块盘 sda（Kingston SNV2S 250G，SN 50026B738305AAAE，USB 桥接）：原为 AOSC 的 EFI + exfat "DATA"（26 GB Homebrew bottles 与备份）。
  Human 2026-12-01 拍板格式化：已整盘 mkfs.ext4（label LOONGARCH64NIX-C，229G，-m 1），挂在 `/srv/loongarch64nix-cache` 作为文件缓存主副本。
  挂载已进 NixOS 配置（`modules/cache-node.nix` 的 `fileSystems`，按 label），重启自动挂。

## 13.6 长期机制（待办，按 Human 需要逐步落地）

| 事项 | 做法 | 状态 |
|---|---|---|
| 定时构建 | `loongarch64nix-publish.timer`（每日，Persistent）→ `cache-node/publish.sh`：跟随公开仓库 main（**不自动 `nix flake update`**，版本以仓库锁定的 nixpkgs 为准）→ 身份回填（笔记本与台式机各自的身份文件，台式机为 `/root/identity/desktop-identity.json`）→ 构建台式机（部署属性取自 `nixos/deploy-attr.txt`，2026-12-13 起不再构建并存备选 loongarch64-heavy）与笔记本两套闭包 → 签名写入文件缓存 → rsync 到 VPS（先数据后索引；有限次重试与指数退避，瞬时抖动不再让整晚发布失败） | 已上线（笔记本，2026-12-01 22:50） |
| 垃圾回收 | `loongarch64nix-gc.timer`（每周日 05:00，Persistent=yes，补跑同样受守卫约束）→ `gc.sh`：store `--delete-older-than 30d`；夜间构建进行中（锁被持有或任一夜间段单元 active/activating/reloading）会跳过并留日志，回收前把最近 48 小时成功的输出注册为 GC 根；缓存盘 > 35G 时按时间删最旧的 narinfo 与只被它引用的 NAR，再 `rsync --delete` 让 VPS 一致 | 已上线 |
| 更新 / 重启 | `loongarch64nix-update.timer`（每周日 18:00、不补跑，2026-12-12 由 04:00 改，避开夜间构建窗口）→ `update.sh`：先把源码树对齐到 origin/main（与每日发布作业共用 align_src）并重新套用本地身份（apply-local-identity）后再检查，含克隆引导、部署树领先时跳过并告警、构建在跑（含重包实例）拒绝；切换失败经 OnFailure 接告警链路（2026-12-12 起，见 12-06 退出 4 教训）（源码即 publish 拉下来的仓库 + 身份回填），**只有内核变了才重启**；重启后 Wi-Fi（iwd）自动重连（docs/12 已验证） | **已停用（2026-12-12）**：周日 04:00 会与夜间构建第 1 段相撞（切换会重载单元、可能打断正在跑的构建段）；恢复办法见 `nixos/modules/cache-node.nix` 配置注释（注意 Persistent=true：错过触发时刻后重新启用会立刻补跑一次）；长期时段待定。机制描述保留（恢复后即为此行为） |
| 安全门槛 | publish 在 `git reset --hard origin/main` 之前用 `git cat-file` 确认远端已含 `modules/laptop.nix` 等文件，update 在切换前做同样检查——公开仓库未推送笔记本模块前，两者都会中止（exit 2），避免切到没有 Wi-Fi 的系统 | 已上线；**公开仓库推送前夜间 publish 会安全中止** |
| 依赖完整性 | 发布永远以闭包为单位（`nix copy` 自动带上依赖），`nix path-info --store https://… --all` 可抽检 | 由流程保证 |
| unfree 包 | QQ / 微信 / WPS 全部发布（Human 2026-12-01 拍板）；再分发许可以厂商条款为准，落地页与本文如实标注 | 已发布（首批 3 条） |

笔记本模块与脚本都在公开仓库里：`nixos/modules/laptop.nix`（主机名、Wi-Fi、rtw89、关 greetd）、`nixos/modules/cache-node.nix`、`nixos/cache-node/{publish,gc,update}.sh`，
flake 输出 `nixosConfigurations.loongarch64-laptop`。脚本用 `builtins.readFile` 内联进 store——flake 的 git 复制对意向添加（`git add -N`）的文件不稳定，引用源码树路径会拿到旧内容（实测）。
笔记本当前运行 `ypishk6q…`（2026-12-01 22:50 切换，SSH 不断、缓存盘挂载、greetd 移除、三个 timer 就位、`is-system-running` = running）。

## 13.6b 构建机的两棵源码树（不要混）

构建机（笔记本）上有两棵：**部署树** `/root/nixos/nixos`（放行脚本 gate.env 的 DEPLOY_FLAKE）每次切换/对齐时更新到最新主线；**发布树** `/srv/loongarch64nix-src` 只在每日发布作业运行时对齐。两棵提交不同属预期——发布树停在上一次发布的提交，预检 H 段会分别显示并注明。台式机只有一棵部署树（`/root/nixos-git`）。

## 13.7 验证记录

首轮（2026-12-01 21:40–22:20）：

| 步骤 | 结果 |
|---|---|
| 台式机 → 笔记本 store（`nix copy --no-check-sigs --to ssh-ng://`，agent 转发） | 464 条（含 3 条 unfree）COPY_EXIT=0，各约 1–2 分钟（Wi-Fi 1200 Mbit/s） |
| 笔记本签名写入文件缓存（zstd） | SIGN_EXIT=0：1883 narinfo / 1861 NAR / 6.5 GB，2 分钟；narinfo 同时带上游与 `loongarch64nix-cache-1` 三个签名 |
| HTTPS 服务 | `/cache/nix-cache-info` 200（修过一次权限：600 → 644）；narinfo 200；`Sig: loongarch64nix-cache-1:…` 可见 |
| **台式机 substituter 实测命中** | throwaway store：`nix copy --from https://loongarch64nix.homebrewloongarch64.site/cache --to 'local?root=/tmp/cachetest' --option trusted-public-keys loongarch64nix-cache-1:… bzip2-1.0.8-man` → COPY_EXIT=0（签名校验通过，路径落盘） |
| 笔记本 → VPS rsync | 进行中（14:04 UTC 起）：VPS 入站 ~0.2–0.5 MB/s，首批 6.5 GB 预计数小时至 10 小时；narinfo 先到，NAR 陆续补齐——同步完成前，未到 NAR 的包客户端会"ignored, not in cache"并回退上游，不影响正确性 |

## 13.8 扩展：上游版本自动巡检接入发布流程（2026-12-02）

发布管线前面加了一道巡检：`loongarch64nix-check-updates.timer`（每日 02:30，先于 publish）用 nvchecker 2.22 检查 7 个上游源
（我们自钉版本的 liblol / la_ow_syscall / kernel.org stable，nixpkgs 龙芯分支 HEAD，以及 libreoffice / telegram / caelestia 的对照源），
产出 `/srv/loongarch64nix-cache/status/{updates,status}.json` 并 rsync 到分发服务器 `/srv/http/status/`（告警路径：落地页可读、`journalctl -u loongarch64nix-check-updates`）。
分层：内核 / 内核模块 / 兼容层 / 工具链类只检出告警，不自动构建（半自动：人工补丁适配审核 → 笔记本 Canary 构建 → 验证 → 放行）；
nixpkgs 提供的包随每日 publish 跟随分支 HEAD 自动更新。架构、配置与端到端用例（内核 7.3.7）见 `docs/14-autoupdate.md`。


## 13.9 源设计：NixOS-Unstable 独立分发源（2026-12-02 设计稿）

按 Human 要求「在 VPS 专门创建一个源是 NixOS-Unstable 的，不要与目前的相混」，独立源设计如下
（完整评估与规划见 `docs/15-unstable.md`；本阶段是设计稿，尚未在 VPS 落地）：

| 项 | stable（现有，§13.1） | unstable（设计） |
|---|---|---|
| 文件缓存目录（笔记本） | `/srv/loongarch64nix-cache` | `/srv/loongarch64nix-cache-unstable` |
| VPS 目录 | `/srv/http/cache` | `/srv/http/cache-unstable` |
| 公网 URL | `https://…/cache` | `https://…/cache-unstable` |
| 签名密钥 | `loongarch64nix-cache-1` | **新密钥** `loongarch64nix-unstable-cache-1`（单独生成/单独吊销） |
| 状态页 | `/status/status.json` | `/status/unstable.json` |
| 客户端 | substituter + 公钥（现有） | 可选追加（用户主动加入，不影响只加 stable 的机器） |

**隔离保证**：目录、URL、密钥、状态文件四者都分开；stable 的 `publish.sh` 不写 `cache-unstable`，unstable
的发布脚本不写 `cache`（每次发布前 grep 自检）；`rsync --delete` 只作用于各自目录。

**发布形态**：与 stable 相同——`nix copy --to 'file://…?compression=zstd&compression-level=5&secret-key=…'`
按完整闭包签名写入，再 `rsync` 到 VPS；客户端用新公钥校验。构建在笔记本上用 tmux 队列脚本（断点续跑、
失败分类、`state.jsonl` 台账）进行，`loongarch64nix-unstable-build.timer` 每日 01:30（stable publish 之后）
触发，进度与失败摘要经 `status.json` 回传 VPS。

**容量约束（实测，2026-12-02）**：VPS 盘 49G、已用 8.3G（余 41G）、入站 0.4–0.5 MB/s；stable cache 已占
7.0G（2,005 narinfo）。因此 unstable 源**先只放首批试点集与系统闭包**（预计 GB 级），目录配额 20G，
超过按「最旧 narinfo → 只被它引用的 NAR」清理。全量 28,895 包的闭包是 TB 级，VPS 现配置装不下——
是否扩到全量（升级带宽/加对象存储或 CDN）待 Human 拍板（`docs/15-unstable.md` §15.10）。

**回滚**：客户端删掉 unstable 的 substituter 与公钥即可；服务器注释 nginx `location /cache-unstable/`；
笔记本停用 unstable timer 并删除其文件缓存。stable 全程不受影响。

## 13.10 发布后一小时内拉不到新包：负缓存与发布顺序（2026-12-11）

**现象**：产物刚发布完，谁先去拉新包，谁就提示「路径无效（path is not valid）」——重试、换网络都没用，
看着完全不像网络问题。过大约一小时自己又好了。

**原因**：Nix 把「缓存里查不到这个路径」的结果记在本地一小时（`narinfo-cache-negative-ttl`，默认 3600 秒，
存在 `~/.cache/nix/binary-cache-v8.sqlite`）。发布前查过这个路径的机器，在这一小时里一直用本地记的「查不到」。

**遇到怎么办**（一次性自救）：先确认没有 nix 命令正在跑（正在跑的构建会重新写这个文件），然后删掉
`~/.cache/nix/binary-cache-v8.sqlite` 再重试。还拉不到再来找我们——那才可能是真问题。

**我们现在怎么避免**：
1. 本项目的机器（台式机/笔记本）在 `nixos/modules/nix.nix` 声明式设置 `narinfo-cache-negative-ttl = 60`
   ——「查不到」只记 60 秒。不取 0 的理由：本机每次构建都会拿上游没有的路径问我们的缓存，负缓存把这些
   询问留在本地；设 0 会让每次本地构建都为这批路径付出 VPS 往返。60 秒把陈旧窗口压到一分钟以内。
   **生效时点**：配置已入库；两台均已切换生效并实测（独立进程与守护进程两条路径都只缓存约 60 秒）——
   **其他机器（外部用户）一直是默认 1 小时**，60 秒救不到他们。
2. 三个发布脚本统一改成「**先推数据文件（nar/）、最后推索引文件（narinfo）**」（cache-node/publish.sh、
   cache-node/publish-artifact.sh、unstable-build/publish.sh）。这消除的是「拿到索引却拉不到数据」的
   报错窗口；**代价是新产物的索引要等数据全部传完才出现**——按脚本限速 450 KB/s，chromium 级（约 200 MB）
   的索引要晚到约 7 分钟，GiB 级闭包要数十分钟。**所以请以发布脚本末尾的「✓ …narinfo HTTP 200，签名 …」
   作为发布完成标志，看到之后再拉**；在那之前查到的人（我们的机器 60 秒后自愈；其他机器按上面删缓存文件）。

## 13.11 公网缓存不得包含带个人凭证的产物（2026-12-11）

**规定（Human 决定，全员须知）**：分发服务器的两套公网二进制缓存（`/cache/` 与 `/cache-unstable/`）里，
只允许存在**不带 Human 个人凭证**的 chromium；任何带个人凭证的产物都不得发布到公网缓存，也不得手工推上去。

**分工（Human 2026-12-11 调整）**：带 Google 凭证的 chromium（`chromiumGoogle`）只在龙芯**台式机**上编译和维护，
永不发布到分发服务器；龙芯**笔记本**只维护并发布不含凭证的 chromium（`chromiumLoong`）。笔记本的两套队列
（`nixos/unstable-build/queue.jsonl` 与运行时队列）和构建台账里都没有 chromiumGoogle——它只经
`publish-artifact.sh` 手工发布过。

**更正（2026-12-12）**：Human 决定彻底摒弃带 Google 凭证的 chromium——不再维护、不再在台式机编译；笔记本只维护并发布不带凭证的纯 Chromium（`chromiumLoong`）；台式机默认浏览器是 Firefox。上面「分工」段与下面「遇到了怎么办」里涉及带凭证产物的做法保留为历史记录。

**拒绝名单**：三处发布脚本各带一份同样的 `PUBLISH_DENY=(…)`（只有 store 路径，没有凭证值）——
`nixos/cache-node/publish-artifact.sh`、`nixos/cache-node/publish.sh`、`nixos/unstable-build/publish.sh`。
比对按路径的 32 位哈希（narinfo 文件名就是它），所以不怕前缀不同：

| 脚本 | 怎么发布 | 名单怎么起作用 |
|---|---|---|
| `publish-artifact.sh` | 按给定的 store 路径签名写入 | 收集完路径后逐个比对，命中就退出码 2、不签名不同步；`--dry-run` 也查 |
| `cache-node/publish.sh`（每日） | 把缓存源目录整个 rsync 到服务器 | 同步之前查缓存源目录里有没有名单里的 `<hash>.narinfo`，有就退出码 1 |
| `unstable-build/publish.sh`（夜间） | 同上（unstable 目录） | 同上 |

三份名单必须一致，`nixos/cache-node/test-publish-artifact.sh` 会校验（夹具 49 项全过，含名单的 15 项）。
增删条目时三处同改。名单之外的两遍同步顺序（§13.10）、签名、配额逻辑不受影响。

**遇到了怎么办**：
- 手工发布被拒（提示「拒绝发布：… 在拒绝名单里」）：这个产物带个人凭证，不能上公网。要给 Human 自己用，
  走内网 `nix copy` 到台式机，或按 docs/18 §18.9.3 的 B 路用启动器注入环境变量。
- 每日/夜间发布被拒（提示「缓存源目录里有拒绝名单中的产物」）：先用
  `nixos/scripts/chromium/revoke-google-artifacts.sh --drv <其派生项> --apply-local` 把它从缓存源目录移除，再发布。
- 发现公网上已经有了带凭证的产物：按 docs/18 §18.9.3 撤回（`--apply-local --apply-vps --verify`），并检查它怎么上去的。

**执行记录**：带凭证版 chromium 158（`qf3px2hy…` 与配套 `rzvfq9fz…`）已于 2026-12-11 从两套公网缓存撤下——两套缓存里
narinfo 与 NAR 均 404，无凭证版仍 200；缓存源目录已移除；带凭证版只保留在龙芯台式机与笔记本私有备份（细节见 docs/18 §18.9.3）。
每日发布脚本在签名之后、同步之前还有一道名单检查（闭包将来若带进带凭证产物，发布会被拒绝并以非零退出，告警链路会报）。
