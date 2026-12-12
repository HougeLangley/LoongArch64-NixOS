# chromium：带 Google 凭证版已摒弃

> **已摒弃（2026-12-12 Human 决定）**：不再维护带 Google 凭证的 chromium（带凭证也达不到 Chrome 的登录体验）。
> 本目录只保留**撤销凭据类产物的安全闸** `revoke-google-artifacts.sh`；三处发布脚本里的凭证类产物拒绝名单照旧生效。
> 纯 Chromium 的构建与分发见 `docs/18-chromium.md` §18.6 与 `docs/20-instant-update.md` §20.6（笔记本构建、
> 经二进制分发服务器分发）；旧方案的历史记录在 `docs/24-chromium-google-desktop.md` 与 `docs/18` §18.8–18.9。
>
> 原来的 `google-env-launcher.sh`、`tighten-google-secrets.sh`、`apply-local-chromium-google-entry.sh` 及其测试
> 已于 2026-12-12 退役为**占位脚本**：运行即打印「已摒弃」说明并以非零退出；原功能与用法只作历史记录
> （`docs/18` §18.8–18.9 有当时的设计与操作记录），不要再用它们。

## revoke-google-artifacts.sh（保留的安全闸）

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

## 已退役工具（历史）

| 脚本 | 原用途（历史） | 现在 |
|---|---|---|
| `google-env-launcher.sh` | 用无凭证版 + 环境变量注入 Google client id/secret 启动浏览器 | 占位脚本，运行即打印「已摒弃」并退出非零 |
| `tighten-google-secrets.sh` | 收紧凭证 JSON 与含 client_secret 派生项/输出的权限 | 占位脚本，同上 |
| `apply-local-chromium-google-entry.sh` | 给台式机加「Chromium（Google 登录）」菜单入口并设默认浏览器 | 占位脚本，同上 |
| `test-apply-local-chromium-google-entry.sh` | 上面入口脚本的自测（曾有偶发失败） | 占位脚本，同上 |

> 这几件工具的完整操作说明已随方案退役，只在 `docs/18-chromium.md` §18.8–18.9 与
> `docs/24-chromium-google-desktop.md` 的历史记录里保留；本目录不再保留可用版本。
