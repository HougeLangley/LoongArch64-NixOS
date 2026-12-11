# chromium Google 登录版：凭证处置脚本

配合 `docs/18-chromium.md` §18.9 使用。三个脚本**默认都只演练**，真正执行必须显式加参数。

| 脚本 | 干什么 | 在哪台机器上跑 | 真正执行的参数 |
|---|---|---|---|
| `revoke-google-artifacts.sh` | 把带凭证的 chromium 产物从两套二进制缓存（stable / unstable）里删掉：笔记本上的缓存目录和分发服务器上的目录 | 笔记本（两套缓存目录和到服务器的 ssh 密钥都在它上面） | `--apply-local`（笔记本）、`--apply-vps`（服务器，必须和 `--apply-local` 一起）、`--verify`（公网复核） |
| `tighten-google-secrets.sh` | 把凭证 JSON 和明文含 client_secret 的 .drv 改成仅 root 可读；再检查这些 .drv 的**输出**：含 secret 的一次性 `nix develop` 环境输出直接删（没有别的引用者时），有引用者则改 0600，带凭证产物本体只报告；报告保留构建树里 args.gn 的情况 | 笔记本，root | `--apply` |
| `google-env-launcher.sh` | 撤回带凭证版之后，用无凭证版 + 环境变量启动的参考启动器 | 任何要用 Google 登录的机器（需要无凭证版 chromium 和一份 0600 的凭证 JSON） | `--run` |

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

## 测试记录（#92，2026-12-11）

- `revoke-google-artifacts.sh`：在假缓存目录 + 假 ssh 上测过演练、`--apply-vps` 单独被拒、`--apply-local --apply-vps` 真删、共用 NAR 保留、`--verify`；在笔记本真实数据上演练过（只列不删）。
- `tighten-google-secrets.sh`：假凭证 + 假 store + 假 nix-store 上测过分类（产物本体只报告 / 无引用者的环境输出计划删除 / 有引用者的计划 chmod）与非 root 拒绝；在笔记本上以 root `--apply` 过（两个 .drv 改 0600，一次性环境输出已删除），改动前后 `ls -l` 见 docs/18 §18.9.6。
- `google-env-launcher.sh`：假凭证 + 假二进制上测过演练、`--run`、缺文件报错。
