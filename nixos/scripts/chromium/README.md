# chromium Google 登录版：凭证处置脚本

配合 `docs/18-chromium.md` §18.9 使用。三个脚本**默认都只演练**，真正执行必须显式加参数。

> **本项目已不使用带凭证版本**（Human 2026-12-11 决定彻底放弃，带凭据的构建与凭证已从两台机器删除）。
> 下面的脚本保留作参考：别人要用自己的凭证时可以照着用。脚本本身不含任何凭证值。

| 脚本 | 干什么 | 在哪台机器上跑 | 真正执行的参数 |
|---|---|---|---|
| `revoke-google-artifacts.sh` | 把带凭证的 chromium 产物从两套二进制缓存（stable / unstable）里删掉：笔记本上的缓存目录和分发服务器上的目录 | 笔记本（两套缓存目录和到服务器的 ssh 密钥都在它上面） | `--apply-local`（笔记本）、`--apply-vps`（服务器，必须和 `--apply-local` 一起）、`--verify`（公网复核） |
| `tighten-google-secrets.sh` | 把凭证 JSON 和明文含 client_secret 的 .drv 改成仅 root 可读；再检查这些 .drv 的**输出**：含 secret 的一次性 `nix develop` 环境输出直接删（没有别的引用者时），有引用者则改 0600，带凭证产物本体只报告；报告保留构建树里 args.gn 的情况 | 笔记本，root | `--apply` |
| `google-env-launcher.sh` | 撤回带凭证版之后，用无凭证版 + 环境变量启动的参考启动器 | 任何要用 Google 登录的机器（需要无凭证版 chromium 和一份 0600 的凭证 JSON） | `--run` |
| `apply-local-chromium-google-entry.sh` | 给台式机加「Chromium（Google 登录）」的菜单入口并设成默认浏览器；入口配置放在部署树里不入库的本地模块，带凭证包由回收根保护、不会被垃圾回收；带 setuid 沙箱助手 | 台式机（root），部署树上 | 不带选项（回收根、生成模块、加导入、防提交）；`--check`；切换之后 `--set-user-default` |

## revoke-google-artifacts.sh

```bash
# 演练：列出两套缓存里将要删除的文件（笔记本 + 服务器），不删任何东西
bash revoke-google-artifacts.sh --drv /nix/store/<…>-chromium-unwrapped-<ver>.drv
# 或者只指定某几个产物
bash revoke-google-artifacts.sh /nix/store/<path> [/nix/store/<path> …]
# 确认清单无误后真正删除并做公网复核
bash revoke-google-artifacts.sh --drv /nix/store/<…>.drv --apply-local --apply-vps --verify
```

- `--drv` 会把这个派生项的全部输出和派生项本身都算进去；sandbox 输出与无凭证版共用同一个 NAR 文件时，脚本保留 NAR、只删 narinfo。
- 只删服务器不删笔记本会被拒绝（下一次 `publish-artifact.sh` 的 rsync 会把文件传回去）；确实需要时加 `--allow-vps-only`。
- 只会删两套缓存目录（及其 `nar/` 子目录）里文件名只含安全字符的文件，路径对不上就拒绝。
- `--cache stable|unstable|both` 选缓存；环境变量 `STABLE_CACHE`、`UNSTABLE_CACHE`、`VPS`、`STABLE_VPS_DIR`、`UNSTABLE_VPS_DIR`、`STABLE_URL`、`UNSTABLE_URL`、`SSH` 与 `nixos/cache-node/publish-artifact.sh` 同名，便于在假目录上测试。

## tighten-google-secrets.sh

```bash
bash tighten-google-secrets.sh            # 演练：凭证文件权限、哪些 .drv 含 secret（只报命中数）、它们的输出里哪些文件含 secret、各打算怎么处置
bash tighten-google-secrets.sh --apply    # 真正执行：.drv 与有引用者的输出 chmod 0600，无引用者的一次性环境输出 nix-store --delete；打印改动前后
```

- 读 client_secret 用 python3（其次 node），值只在内存里比较，不打印。
- NixOS 的 `/nix/store` 对普通进程只读：直接 `chmod` 失败后自动 `nsenter` 进 nix-daemon 的挂载名字空间改。
- 它不处理的三件事（见脚本头注释）：`nix store verify --repair` 或重新实例化会把权限改回 0444；再跑 `nix develop` 会重新生成 0444 的环境输出（重跑脚本即删）；带凭证产物本体本身含 secret（按 docs/18 §18.9.2/§18.9.3 处理）。
- 环境变量 `CREDS_FILE`、`STORE_DIR`、`DRV_GLOB`、`NIX_STORE`、`RETAINED_ARGS_GN` 供在假目录上测试。

## google-env-launcher.sh

```bash
bash google-env-launcher.sh <chromium 可执行文件> [参数…]        # 演练：打印会设置哪些变量（长度）和最终命令
bash google-env-launcher.sh --run <chromium 可执行文件> [参数…]  # 启动
```

- 凭证文件默认 `~/.config/chromium/google-api.json`（`CREDS_FILE` 可改），JSON 至少有 `client_id`、`client_secret`，`api_key` 可选。
- 设置 `GOOGLE_DEFAULT_CLIENT_ID`、`GOOGLE_DEFAULT_CLIENT_SECRET`（有 `api_key` 才设 `GOOGLE_API_KEY`）。依据是 Chromium 非品牌构建允许环境变量覆盖内置值（`google_apis/api_key_cache.cc`）。
- 第一次用请登录一次 Google 账户确认。

## apply-local-chromium-google-entry.sh（#100：台式机上的菜单入口与默认浏览器）

Human 的决定：带 Google 凭证的 chromium 只装在他自己的龙芯台式机上，不发布到分发服务器，并且是台式机的默认浏览器。
所以带凭证包的商店路径和入口配置都不能进公开仓库——它们只放在台式机部署树里一个**不入库的本地模块**里，
做法参照本地身份回填（`nixos/scripts/apply-local-identity.sh`）：每次同步部署树之后重跑一次本脚本即可恢复。

```bash
# 在台式机上（root）。两个商店路径按当时的构建填：
bash apply-local-chromium-google-entry.sh /root/nixos-git/nixos \
     /nix/store/<哈希>-chromium-unwrapped-158.0.8127.107 \
     /nix/store/<哈希>-chromium-unwrapped-158.0.8127.107-sandbox
bash apply-local-chromium-google-entry.sh … --check              # 切换前确认：回收根、模块、导入、防提交都在
# 然后照常：试启动 → 登记放行 → 切换（docs/22-deploy-gate.md）
bash apply-local-chromium-google-entry.sh … --set-user-default   # 切换之后：把使用者自己那一层的默认浏览器也指过去
```

它做五件事（前四件不带选项时执行，都可以重复执行）：

1. 给带凭证包和配套 sandbox 输出各加一个回收根（`/nix/var/nix/gcroots/chromium-google`、`chromium-google-sandbox`），
   垃圾回收不会清掉它们；sandbox 输出不在本机商店里时先从二进制缓存拉取（只是下载）。不靠「被系统闭包引用」是因为
   `nixos-rebuild` 和部署门槛的核对都是纯求值，纯求值不允许在 Nix 文件里写商店路径的路径字面量。
2. 写 `nixos/modules/local-chromium-google.nix`（不入库）：一个很小的入口包（`chromium-google` 启动脚本 +
   `chromium-google.desktop`，菜单里叫「Chromium（Google 登录）」）、一个 setuid 沙箱助手（见下面的已知问题）、
   系统级的默认应用设置。路径都按字符串写；脚本本身不含任何商店路径，更不含凭证值。
3. 在 `nixos/configuration.nix` 的 imports 里加一行（对已跟踪文件的本地修改，和身份回填一样）。
4. 让 Nix 看得见这个模块，同时防止它被提交出去：在 git 里记一个「打算添加」的空条目（`git add -N`；`git status` 里
   显示成「 A」，这是有意的），并装两个本地钩子（`.git/hooks/pre-commit`、`pre-push`，不入库）：模块一旦被暂存、
   或出现在待推送的提交里，就拒绝并说明怎么撤销。实测：`git commit -a` 被拒、无关提交照常、绕过 pre-commit 强行提交后
   `git push` 被拒。
5. `--set-user-default`：使用者自己 `~/.config/mimeapps.list` 里的设置优先于系统级，所以切换之后要以使用者身份把
   网页地址与网页文件（http、https、text/html）指到这个入口。只用 `xdg-mime default` 改这三类，别的关联不动（会先备份原文件）；
   特意不用 home-manager 接管整个文件，那会把 Telegram、Kate、DSH 等已有关联冲掉。使用者是谁从部署树 `modules/users.nix`
   的 `userName` 读（本地身份回填后的值）。

### 已知问题：带沙箱启动会崩，入口关掉了 seccomp-BPF 这一层（2026-12-11 实测）

- 现象：这份构建（以及无凭证的那份）只要带沙箱启动就崩——退出码 132（SIGILL），崩在
  `sandbox::SetuidSandboxHost::GetSandboxBinaryPath()`（从 `content::ZygoteHostImpl::Init` 调进去）；`--no-sandbox` 能起，
  但等于没有浏览器沙箱。给它 setuid 沙箱助手（`CHROME_DEVEL_SANDBOX`）之后能起，但沙箱子进程被它自己的 seccomp-BPF
  策略杀掉（`seccomp-bpf failure in syscall nr=0xde`，即 mmap）。对照：无凭证版 `k02vl0k5…` 在笔记本上同样带沙箱即崩、
  `--no-sandbox` 能起——所以这是龙芯移植版的问题，不是带凭证这一份特有的。
- 现在的做法（知情取舍，PMO 2026-12-11 同意）：模块里声明一个 setuid 沙箱助手（`security.wrappers`，root 所有），启动脚本
  设 `CHROME_DEVEL_SANDBOX` 指向它，并加 `--disable-seccomp-filter-sandbox`。效果：第一层沙箱保留（实测渲染进程
  `NoNewPrivs=1`，网络、进程命名空间都与主系统不同），只关掉有缺陷的 seccomp-BPF 这一层（渲染进程 `Seccomp: 0`）。
- 真正的修法：在龙芯移植版的 seccomp 策略（`sandbox/linux/seccomp-bpf` 对 loongarch64 的系统调用规则）里补上被拦的调用；
  修好之后把启动脚本里的 `--disable-seccomp-filter-sandbox` 去掉（重跑本脚本即可）。
- 去掉入口和沙箱助手时记得同时删两个回收根，否则带凭证的 chromium 会一直留在商店里：
  `rm /nix/var/nix/gcroots/chromium-google /nix/var/nix/gcroots/chromium-google-sandbox`（先去掉 imports 里那一行并切换）。

自测：`bash test-apply-local-chromium-google-entry.sh`（在一棵假的 git 部署树里跑，不需要 nix；2026-12-11：74 项全过）。

## 测试记录（#92，2026-12-11）

- `revoke-google-artifacts.sh`：在假缓存目录 + 假 ssh 上测过演练、`--apply-vps` 单独被拒、`--apply-local --apply-vps` 真删、共用 NAR 保留、`--verify`；在笔记本真实数据上演练过（只列不删）。
- `tighten-google-secrets.sh`：假凭证 + 假 store + 假 nix-store 上测过分类（产物本体只报告 / 无引用者的环境输出计划删除 / 有引用者的计划 chmod）与非 root 拒绝；在笔记本上以 root `--apply` 过（两个 .drv 改 0600，一次性环境输出已删除），改动前后 `ls -l` 见 docs/18 §18.9.6。
- `google-env-launcher.sh`：假凭证 + 假二进制上测过演练、`--run`、缺文件报错。
