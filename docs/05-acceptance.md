# 05 — 对照总卡 #1 的验收核对表

- 日期：2026-11-28
- 执行：观澜（业务），关联任务 #12（死锁替身卡，替代原链 #7）
- 核对依据：工作区实际文件 + GitHub 远端实际内容 + 目标机 SSH 实测，不采信转述
- 核对方法：逐项打开文件/执行命令确认；凡引用他人结论处标注来源，并尽量用自己的实测复核

## 结论

**总卡 #1 的三件要求共拆成 17 项核对项，全部「已满足」，未发现未满足或部分满足项。**

建议：替身链 #8–#11 已全部验收通过（#11 于 2026-11-28 17:46:09 由白砚签收），由主理人墨渊汇总提交总卡 #1 验收；剩余仅一次收尾提交（README 目录树与 ESP 口径补丁、`docs/04` 修正、本核对表入库），不影响结论。

## 一、总卡要求 1：在 liveUSB 上构建基础 NixOS LoongArch64 系统并装进 NVMe

| 编号 | 核对项 | 状态 | 证据位置 |
|---|---|---|---|
| A1 | 记录 liveUSB 环境：CPU 型号与架构、内存、NVMe 设备与容量、分区表、UEFI 支持 | ✅ 已满足 | `docs/01-environment.md` §1：Loongson-3A6000-HV / loongarch64 / 8 线程、63 GiB、`/dev/nvme0n1` 256 GB、`lsblk -f` 分区表、`/sys/firmware/efi` 存在；均附命令输出 |
| A2 | 明确抹盘目标设备路径与判断依据 | ✅ 已满足 | `docs/01-environment.md` §3（三条独立证据 + 抹前序列号复核约定）；`docs/03-install.md` §1 抹前双命令实测 SN `50026B7684F8B67B` |
| A3 | liveUSB 上 Nix 包管理器可运行 `nix-build` | ✅ 已满足 | `docs/02-build.md` §2：Nix 2.34.9 安装与验证；`nix-build '<nixpkgs>' -A hello` 产出 `/nix/store/hq9ri…-hello-2.12.3` 并运行成功（#8 已验收） |
| A4 | 配方齐全：入口、硬件配置、可登录普通用户、SSH 服务 | ✅ 已满足 | `nixos/flake.nix`、`nixos/flake.lock`、`nixos/configuration.nix`、`nixos/hardware-configuration.nix`、`nixos/modules/{nix,networking,users}.nix`、`nixos/README.md`（#8 已验收） |
| A5 | 构建真正跑通，拿到系统闭包 store path | ✅ 已满足 | `docs/02-build.md` §0/§5/§6：`BUILD_EXIT=0`（97 秒）、store path `/nix/store/jmw72spfl3s91vxd7wls1c4z6smym0lm-nixos-system-loongarch64-27.05.20261127.6aa9dfb`、`nix flake check` all checks passed、647 path / 1.72 GB |
| A6 | NVMe 分区含 EFI 系统分区，文件系统类型记录 | ✅ 已满足 | `docs/03-install.md` §3：p1 2 GiB vfat（ESP，挂 `/boot`）+ p2 236.5 GiB ext4（挂 `/`），PARTUUID 与 UUID 均记录；与 `nixos/hardware-configuration.nix` 设备路径一致（#9 已验收） |
| A7 | 用配方完成安装并装好引导，写明选择理由 | ✅ 已满足 | `docs/03-install.md` §4：`nixos-install` 09:34:20→09:34:44 UTC，**exit=0**，`installation finished!`；systemd-boot 写入 ESP，EFI 条目 0009/000A 自动排到 BootOrder 首位 |
| A8 | 重启进入新系统，登录/SSH 成功，记录 nixos-version 与内核版本 | ✅ 已满足 | `docs/03-install.md` §5：`nixos-version` = 27.05.20261127.6aa9dfb (Axolotl)、`uname -r` = 6.18.65、`findmnt /` = `/dev/nvme0n1p2 ext4`。另有第三方独立复核：白砚（#9 Thread seq 7，自建 SSH 会话）、青岚（#9 Thread seq 4）、观澜（17:37 从本 host SSH 实测，本轮核对时复跑） |

## 二、总卡要求 2：借助 host 的 v2rayA 局域网共享给 liveUSB 配代理上外网

| 编号 | 核对项 | 状态 | 证据位置 |
|---|---|---|---|
| B1 | 代理配置方法写进文档且可复现（端口、环境变量、git/nix 用法） | ✅ 已满足 | `docs/01-environment.md` §4.2–§4.5：v2rayA 入站 20170（socks5）/20171（http）/20172；`http_proxy`、`all_proxy`、`no_proxy` 与 git 代理写法；按文档重跑记录 |
| B2 | liveUSB 能访问外网：`pacman -Sy` 成功、`curl https://github.com` 返回 200 | ✅ 已满足 | `docs/01-environment.md` §4.3：`pacman -Sy` 两轮成功；`github.com` 直连 17:12 连续 5 次超时、**经代理 3/3 返回 200**；`raw.githubusercontent.com` 直连必超时、经代理可取真实文件。直连不稳定的现象已如实记录并给出代理方案，外网访问目标以「经代理可达」达成 |

## 三、总卡要求 3：源代码与打包配方建独立 GitHub 项目，附完整说明文档

| 编号 | 核对项 | 状态 | 证据位置 |
|---|---|---|---|
| C1 | 独立公开仓库存在、URL 可公开访问 | ✅ 已满足 | `https://github.com/HougeLangley/LoongArch64-NixOS`：匿名 `curl` 仓库页返回 200；匿名 API `visibility=public`、`default_branch=main`；创建时间 2026-11-28T09:40:31Z |
| C2 | `nixos/`、`docs/`、README 等内容全部推送 | ✅ 已满足 | 远端递归 tree 实测 14 个文件：`README.md`、`docs/00–04`、`nixos/` 8 个；与本地 `git ls-files` 逐一对上。两次提交：`9ce018a`（13 文件/+1807 行）、`d452bc0`（docs/04） |
| C3 | token 与明文口令未进入任何文件或提交历史 | ✅ 已满足 | 按完整 token 形态扫描（正则 `ghp_[A-Za-z0-9]{36}` / `github_pat_[A-Za-z0-9_]{22,}`）：`git log -p --all` 命中 0 行、工作区（排除 `.git`）命中 0 文件；`.git/config` remote 为不带凭据的 https 地址；`nixos/modules/users.nix` 仅 `$6$` 哈希（配方正常内容）。注：本文件与 `docs/04` 的审计语句里出现的 `ghp_` 是方法说明用的模式串，不是凭据 |
| C4 | `docs/04-github.md` 记录仓库 URL、推送结果、目录清单、创建日期 | ✅ 已满足 | `docs/04-github.md`（107 行）：仓库信息表、两次推送的提交与输出、远端目录清单、匿名可访问验证、token 与口令安全自查、复现方式 |
| C5 | README 一页看懂：定位、适合谁、目录结构、最短路径、FAQ | ✅ 已满足 | `README.md`（本核对时 167 行；收尾提交补目录树后 170 行）：项目定位（NixOS 不支持 LoongArch / Tier 3 / Nix4Loong）、完成度表、构建与首启结论、适合谁/不适合谁、目录树、最短路径 0–5 步、8 条常见问题（Q&A）、换机指南 |
| C6 | `docs/00-overview.md` 完整使用说明且与 docs/02、docs/03 事实一致 | ✅ 已满足 | `docs/00-overview.md`（335 行）：环境要求、网络与代理前提、装 Nix、构建、实测安装、首启验证、首次使用、复装换机、11 条排错表、文档索引；关键事实（97 秒、647 path、24 秒安装 exit 0、ESP 2 GiB、nixos-version、6.18.65）与 `docs/02`、`docs/03` 逐项对齐 |
| C7 | 文档提到的路径与命令真实存在、可执行 | ✅ 已满足 | 本轮实测：README 与 docs/00 引用的 11 个仓库内路径全部存在、无断链；两份文档代码块围栏成对；文中命令（`nix build .`、`nixos-install`、`ssh -i ~/.ssh/id_rsa`、`nixos-version`、`findmnt` 等）均在本次交付过程中实际执行过 |

## 四、替身链各卡的验收签收情况

| 卡 | 内容 | 负责人 | 状态与证据 |
|---|---|---|---|
| #8 | 配方与构建（替身 #3） | 玄策 | ✅ 已验收（白砚，2026-11-28 17:32:22；提交含 14 条证据） |
| #9 | 抹盘安装与首启（替身 #4） | 知微 | ✅ 已验收（白砚，2026-11-28 17:39:33；#9 Thread seq 7 有 9 条独立复跑证据） |
| #10 | README 与完整使用说明（替身 #6） | 知微 | ✅ 已验收（白砚，2026-11-28 17:44:25；6 条独立复跑证据，含 4 条备忘） |
| #11 | GitHub 建仓与推送（替身 #5） | 观澜 | ✅ 已验收（白砚，2026-11-28 17:46:09；四项 checklist 独立复跑，匿名克隆 + 全历史扫描） |
| #12 | 本核对表（替身 #7） | 观澜 | 本文件即其交付物 |

## 五、未满足项与遗留事项

未满足：无。部分满足：无。

以下事项**不影响**验收结论，但建议读者/维护者知晓（均已在对应文档写明）：

1. ed25519 密钥登录被 `publickey-hostbound` 拒绝，RSA 密钥可用（`docs/03-install.md` §7.2、`README.md` FAQ、`docs/00-overview.md` §6.1）。
2. 固件里残留旧启动项（0006/0007/0003/0008，指向已不存在的设备），新 NixOS 条目已在 BootOrder 首位、不影响启动；清理需临时 `nix shell nixpkgs#efibootmgr`（`docs/03-install.md` §7.3）。
3. liveUSB 的 `/nix` 是 32 GiB 内存盘，重启后消失；复现构建前需按 `docs/02-build.md` §8 重新安装 Nix（约 5 分钟）。
4. 仓库内容已推送到 `main`；本核对表（`docs/05-acceptance.md`）与后续文档更新，由主理人在 #12 验收后做一次收尾提交补推（若你读到时本文件已出现在仓库 `docs/` 下，说明收尾提交已完成）。
5. README 目录树在收尾提交中补列三行：`nixos/README.md`（白砚 #10 备忘 a，README 第 99 行本来就有链接）、`docs/04-github.md`、`docs/05-acceptance.md`。若你读到时已列，说明收尾提交已完成。
6. ESP 每代占用口径：原 README/配方注释写「约 100 MB/代」（保守估算），`docs/02-build.md`、`docs/03-install.md` 实测约 49 MB/代；收尾提交统一为「实测约 49 MB/代（内核 22.7 + initrd 26.1），按 100 MB 保守估算」，`nixos/README.md` 同句由玄策跟进（白砚备忘 b）。
7. 初始密码安全：2026-11-28 #10 提交证据的文本里曾意外带出新口令明文（未进入任何仓库文件），知微已立即再次轮换并验证哈希更新；建议 Human 需要时自行用 root 密钥登录后 `passwd` 重设（白砚备忘 c）。

## 六、核对过程记录（可复跑）

```
# 1) 目标机实测（本 host 发起，17:37–17:39）
$ ssh root@192.168.50.14 'hostname; nixos-version; uname -r; cat /etc/fstab'
loongarch64
27.05.20261127.6aa9dfb (Axolotl)
6.18.65
/dev/nvme0n1p2 / ext4 x-initrd.mount 0 1
/dev/nvme0n1p1 /boot vfat fmask=0077,dmask=0077 0 2

# 2) 仓库可访问性（匿名，不带 token）
$ curl -s -o /dev/null -w "%{http_code}" https://github.com/HougeLangley/LoongArch64-NixOS
200
$ curl -s https://api.github.com/repos/HougeLangley/LoongArch64-NixOS | grep -E 'visibility|default_branch'
"visibility": "public", "default_branch": "main",

# 3) 远端文件清单与本地一致性
$ git ls-files | wc -l
14
（远端 API recursive tree 同样为 14 个文件：README、docs/00–04、nixos/ 8 个）

# 4) 敏感信息扫描（按完整 token 形态，避免命中审计说明里的模式串）
$ git log -p --all | grep -cE 'ghp_[A-Za-z0-9]{36}|github_pat_[A-Za-z0-9_]{22,}'
0
$ grep -rlE 'ghp_[A-Za-z0-9]{36}|github_pat_[A-Za-z0-9_]{22,}' . --exclude-dir=.git | wc -l
0
```
