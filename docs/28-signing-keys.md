# 28. 二进制缓存的签名密钥：离线备份、保管与换钥流程

> 状态（2026-12-11）：两把签名私钥（stable 与 unstable）各有一份离开笔记本的离线副本，放在宿主机上一个由 Human
> 本人掌握的目录（目录 0700、文件 0600，附 SHA-256 校验值与保管说明），由 Human 保管；建议再复制到移动硬盘等
> 离线介质。离线副本已用「对同一个产物重签 + 公钥验签」核对可用；笔记本上的原件没有动。本文只写密钥的用途、
> 位置类别与操作步骤，不出现任何密钥内容。

## 28.1 这两把钥匙是干什么的

本项目有两个公网二进制缓存，各用一把独立的签名私钥（NixOS 标准的「私钥签名、公钥校验」）：

| 缓存 | 私钥（只在龙芯笔记本上） | 公钥（公开，客户端用来校验） | 用途 |
|---|---|---|---|
| stable `…/cache` | `/etc/nix/loongarch64nix.secret`（0600 root） | `loongarch64nix-cache-1:dyh4+oDJs84HY7t3oK6erXfg1BSZtdQORzBTeFDgs5I=` | 每日构建的稳定包、内核、桌面系统闭包 |
| unstable `…/cache-unstable` | `/etc/nix/loongarch64nix-unstable.secret`（0600 root） | `loongarch64nix-unstable-cache-1:wzKt23uxvFjCmuJZ+6FiH35iMsEd5BCZOGUYybheX2U=` | 滚动包与先行产物（docs/15） |

私钥丢了会怎样：已经发出去的缓存签名没法重新生成，客户端会认为缓存里的东西「没有可信签名」；只能换一把新钥匙、
让所有客户端先信任新公钥、再把全部产物重新签一遍。私钥泄露了会怎样：别人可以往我们的缓存里塞伪造签名，必须立刻
换钥并撤旧公钥。所以私钥必须有离开笔记本的副本，而且副本本身也要能验证可用。

## 28.2 备份怎么做（可重跑）

在龙芯笔记本（打包机）上，用仓库里的脚本生成备份包（默认只演练，不复制任何东西）：

```sh
# ① 演练：只看会复制哪些文件、大小、SHA-256 与目标位置，不动私钥
bash nixos/cache-node/backup-signing-keys.sh --out /root/signing-key-backup

# ② 真做：生成备份包（目录 0700，两份副本 0600，附 SHA256SUMS 与 README.txt 保管说明）
bash nixos/cache-node/backup-signing-keys.sh --out /root/signing-key-backup --apply
```

然后把备份包复制到宿主机上 Human 本人掌握的目录（0700），并在那边当场核对：

```sh
# 从笔记本拉到目标目录（目标目录先建成 0700）
mkdir -p ~/signing-keys-backup-YYYYMMDD && chmod 700 ~/signing-keys-backup-YYYYMMDD
scp root@<笔记本地址>:/root/signing-key-backup/* ~/signing-keys-backup-YYYYMMDD/
chmod 600 ~/signing-keys-backup-YYYYMMDD/*
cd ~/signing-keys-backup-YYYYMMDD && sha256sum -c SHA256SUMS
```

保管约定：目录只给 Human 本人读写；两份私钥文件 0600；SHA256SUMS 与 README.txt 随目录一起保存；建议把同一个目录
再复制一份到移动硬盘或其他离线介质，两份介质分开放。密钥内容不贴聊天、不进仓库、不写进任何文档。
复制到宿主机并核对通过后，删除笔记本上的备份包目录（里面是两把私钥的副本）：`rm -rf /root/signing-key-backup`，
只保留宿主机上 Human 保管的那一份，避免同一份私钥在笔记本上多留一处副本。

备份包生成后要证明「副本能用」：在笔记本上把副本复制到临时目录（0600），用它对一个缓存产物重新签名到临时文件缓存，
再用对应公钥验签通过，最后删掉临时缓存与临时副本。命令形态（以 stable 为例，产物与路径按实际替换）：

```sh
T=$(mktemp -d); mkdir -p "$T"; chmod 700 "$T"   # 把副本放进 $T，chmod 600
nix copy --to "file://$T/cache?secret-key=$T/loongarch64nix.secret" /nix/store/<某个产物>
nix store verify --store "file://$T/cache" \
  --trusted-public-keys 'loongarch64nix-cache-1:dyh4+oDJs84HY7t3oK6erXfg1BSZtdQORzBTeFDgs5I=' /nix/store/<同一个产物>
rm -rf "$T"                                      # 验完即删临时签名结果与副本
```

确认：`nix store verify` 返回 0；把公钥换成另一把缓存（比如 unstable）的公钥时验证应当失败——说明两把钥匙各自独立。

## 28.3 什么时候换钥

满足任意一条就换：

- 怀疑私钥泄露（文件被拷走、权限被改、介质丢失、有人拿到过 root 或备份）。
- 私钥丢失或损坏，且没有可用备份（有备份就按 28.5 找回，不必换）。
- 定期换：建议每 12 个月一次，或者打包机的 root 权限交给过别人之后。
- 两把钥匙分开评估：stable 与 unstable 独立，一把出事不必同时换另一把。

## 28.4 换钥步骤（每步写清在哪台机器、执行什么、怎么确认）

**第 1 步：生成新钥匙（笔记本）**

```sh
umask 077   # 先收紧 umask：重定向落盘的那一瞬间就是 0600，不留按默认权限存在的窗口
nix key generate-secret --key-name loongarch64nix-cache-2 > /etc/nix/loongarch64nix-cache-2.secret
chmod 600 /etc/nix/loongarch64nix-cache-2.secret
nix key convert-secret-to-public < /etc/nix/loongarch64nix-cache-2.secret   # 得到新公钥
```
确认：新私钥 0600、属主 root；新公钥以 `loongarch64nix-cache-2:` 开头。

**第 2 步：客户端先信任新旧两把公钥（仓库与所有机器）**

- 改 `nixos/modules/nix.nix` 的 `extra-trusted-public-keys`：**保留旧公钥**，加上新公钥。
- 同步到台式机等使用方并切换（走 `/root/deploy/deploy-gate.sh`）。
确认：`nix show-config | grep trusted-public-keys` 里同时有新旧两把；此时旧签名仍然有效，客户端不会因为换钥而断粮。

**第 3 步：用新钥匙重签/重发（笔记本）**

- stable 缓存：`nixos/cache-node/publish.sh` 里的 `KEY` 是写死的（文件开头 `KEY=/etc/nix/loongarch64nix.secret`），
  换钥时改这一行，然后跑一遍全量发布（`systemctl start loongarch64nix-publish.service` 或按 docs/13 §13.2 手动跑）。
- unstable 缓存：夜间管线不用环境变量，密钥路径来自 NixOS 模块选项（`nixos/modules/unstable-build.nix` 的 `keyFile`，
  默认 `/etc/nix/loongarch64nix-unstable.secret`）；换钥时改这个选项，在笔记本上走一次切换让单元生成新的
  `UNSTABLE_KEY=` 环境，再跑 `nixos/unstable-build/` 的发布流程。手工单独运行 `run.py` 时可以用 `UNSTABLE_KEY=` 覆盖。
- 手工发布的产物（chromium、内核、DSH 等）：用 `publish-artifact.sh` 按缓存重发一遍；这个脚本支持
  `STABLE_KEY=` / `UNSTABLE_KEY=` 环境变量覆盖。
确认：缓存里抽几个路径看 narinfo 的 `Sig:` 行（NixOS 的签名字段名是 `Sig:`，不是 `Signatures:`），
同时出现旧名字与新名字（或只剩新名字，取决于是否重签旧路径）。

**第 4 步：确认全网都是新签名（分发服务器与客户端）**

```sh
# 公网缓存的 narinfo 里能看到新签名
curl -s https://loongarch64nix.homebrewloongarch64.site/cache/<32位哈希>.narinfo | grep Sig:
# 客户端：只带新公钥也能验过（说明新签名齐全）
nix store verify --store https://…/cache --trusted-public-keys 'loongarch64nix-cache-2:…' -r <某个闭包>
```
确认：只带新公钥时校验通过；抽 10 条以上新旧路径都通过。

**第 5 步：撤掉旧公钥（仓库与所有机器）**

- 从 `nixos/modules/nix.nix` 删掉旧公钥，同步切换；从落地页、README、本文件里删掉旧公钥。
- 旧私钥：确认已无脚本引用后 `shred -u` 销毁笔记本上的原件，并销毁所有旧副本（包括 Human 手里的离线副本，由 Human 处理）。
确认：任何客户端都只信任新公钥；用旧公钥单独验签应当失败。

## 28.5 备份副本怎么找回使用

1. 从 Human 保管的离线目录里取出 `loongarch64nix.secret`（或 unstable 那份）。
2. 在笔记本上核对校验值：`sha256sum loongarch64nix.secret` 与 `SHA256SUMS` 里那一行一致。
3. 放回：`install -o root -g root -m 600 loongarch64nix.secret /etc/nix/loongarch64nix.secret`（unstable 同理）。
4. 验证可用：按 28.2 最后一节的临时缓存重签 + 验签办法跑一遍（验完删临时结果）。
5. 恢复发布：`systemctl start loongarch64nix-publish.service` 或按 docs/13 §13.2 手动跑一遍发布，确认新 narinfo 带签名。

## 28.6 相关位置

- 发布脚本：`nixos/cache-node/publish.sh`（stable，`KEY` 写死）、`publish-artifact.sh`（手工产物，支持 `STABLE_KEY=`/`UNSTABLE_KEY=` 覆盖）、
  `nixos/unstable-build/`（unstable 夜间管线，密钥路径来自模块选项 `keyFile`）。
- 客户端信任配置：`nixos/modules/nix.nix` 的 `extra-trusted-public-keys`。
- 缓存架构与分发：docs/13；unstable 源：docs/15。
- 备份脚本：`nixos/cache-node/backup-signing-keys.sh`（默认演练，`--apply` 才复制）。
