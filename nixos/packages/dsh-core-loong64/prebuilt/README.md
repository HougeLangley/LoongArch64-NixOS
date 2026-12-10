# 龙芯原生平台包（预编译件）

这两个目录是 npm 包 `@deepseek-ai/dsh` 在 LoongArch64 上运行所需、但 npm 上没有发布的原生平台包。
桌面包（`../deepseek-harness-desktop`）通过 `../default.nix` 把它们放进内核的 `node_modules`。

| 目录 | 作用 | 产物 |
|---|---|---|
| `node-addon-require-builtin-linux-loong64-gnu/` | 内核启动必需的 require-builtin 原生插件（N-API v9） | `prebuilt/linux-loong64-gnu-napi-v9.node`（384288 字节） |
| `@deepseek-ai/node-addon-system-linux-loong64/` | 会话写租约的 flock 插件 + 沙箱 Landlock 启动器 | `bin/glibc/system.node`（70600 字节）、`bin/landlock-run`（728656 字节） |

## 来源与构建方法（都是在这台龙芯台式机上从公开源码编出来的）

### require-builtin

- 源码：`github.com/deepseek-ai/dsh-node-addon-require-builtin`，提交 `a58d3599a2e551d7d706d1ff796c9fd4bbaff63c`。
- 补丁：`nixos/patches/dsh-node-addon-loongarch/` 下的 `0001`（龙芯运行时探测，上游 PR 内容）、
  `0002`（接受 Electron 43.7.7 的运行时指纹）、`0003`（龙芯解码器支持 clang 编出的内核函数形状）。
- 构建：打补丁后 `NARB_PRODUCT=require-builtin NARB_BACKEND=napi npx -y pnpm@9.15.9 build:native`
  （需要 node 头文件与 python3；`nixos/patches/dsh-node-addon-loongarch/install.sh` 是同一条流程的脚本版，
  这里多了两个补丁）。2026-12-10 构建，产物 sha256
  `0c2064ea8cbc81755ba0c1f37bf2b81c7c239d573aedba04d3fa504a91e92bd5`，`../default.nix` 会核对。
- 平台包里的 `index.js` / `package.json` / `prebuilds.json` 与上游 x64 包同构（包名、os/cpu 改成 loong64）。

### node-addon-system（flock / Landlock）

- 源码就在 npm 包 `@deepseek-ai/node-addon-system` 里（`src/flock.c`、`src/main.c`，BSD-3-Clause），上游构建参数照搬。
- 构建脚本：`nixos/patches/dsh-node-addon-loongarch/install-system-addon.sh`（`BUILD_LANDLOCK=1`）。
  flock 用 Node-API v8 编译，Node 与 Electron 的 Node 模式通用；landlock-run 是 glibc 静态链接
  （上游用 musl，龙芯上没有现成的 musl 交叉编译器，只用于本机）。

## 待办

- 把这两步也写成 Nix 派生项（源码 + 补丁 + 工具链，可离线重建），替换掉这里入库的二进制。
  目前入库二进制是为了先把桌面包跑通；它们都有固定哈希，被改动会被 `../default.nix` 的校验拦下。
