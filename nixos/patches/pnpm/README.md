# pnpm for LoongArch64 (glibc) NixOS

`pnpm` on a LoongArch64 NixOS box, built from the official npm release artifacts and
repacked so the prebuilt binary can run on NixOS (no `/lib64`, no `nix-ld`).

```
nix build .#pnpm            # ~20 s: fetch two npm tarballs, patchelf, `pnpm --version` as installCheck
nix run .#pnpm -- --version # 12.25.1
```

| 文件 | 作用 |
|---|---|
| `package.nix` | 配方：`pnpm-<ver>.tgz`（壳 + dist/ 负载）+ `@pnpm/exe.linux-loong64-<ver>.tgz`（官方龙芯原生二进制），按 npm 布局组装，patchelf 改 interpreter/RUNPATH 到 nixpkgs glibc + libgcc |
| `flake.nix` / `flake.lock` | 暴露 `packages.loongarch64-linux.pnpm`（`default`）、`checks`、`overlays.default`（`pnpm-loong64`）；nixpkgs 钉在 loongson-community/nixpkgs loong-master |
| `update.sh` | 升版：先核对上游该版本确实带 `@pnpm/exe.linux-loong64`，再取两个 tarball 的 SRI 哈希写回配方并构建验证 |
| `nixpkgs/` | 给 loongson-community/nixpkgs 的提案（`generic-exe.nix` 新增，`default.nix` 在 loongarch64 上改走原生包）；`nixpkgs-pnpm-loong64.patch` 是同一内容的 diff（对 loong-master 0ff1aae） |

## 用法

- 临时：`nix run <本目录>#pnpm -- add <pkg>`
- 用户级（DSH 的 `dsh plugin` 从 PATH 找 `pnpm`；`~/.local/state/nix/profile/bin` 在 NixOS 会话 PATH 里）：
  `nix profile add "$(nix build <本目录>#pnpm --print-out-paths)"`；回退 `nix profile remove pnpm`
- 系统闭包（声明式）：在主 flake 里 `pnpm = pkgs.callPackage ./patches/pnpm/package.nix {}`，
  然后 `environment.systemPackages = [ pnpm ]`（本目录只负责配方，接线由 nixos/modules 的负责人做）

## 为什么不是别的路

- `npm install -g pnpm@12.x`：装得上（npm 会按 os/cpu/libc 选到 `@pnpm/exe.linux-loong64`），但那个二进制
  要 `/lib64/ld-linux-loongarch-lp64d.so.1`，NixOS 没有 → exec 报 127。NixOS 的常规解 `nix-ld` 在龙芯编不过。
- nixpkgs `pnpm`（12.9.0）：Rust 源码构建（aws-lc、sqlite、内嵌 Node），龙芯无二进制缓存，极慢且有 aws-lc 风险。
- nixpkgs `pnpm_10` / `pnpm_11`：纯 JS、龙芯几秒可建，可用但是旧大版本（DSH 仓库自己钉 pnpm 11.x）。

完整调研、验证与维护计划：`docs/16-pnpm.md`。
