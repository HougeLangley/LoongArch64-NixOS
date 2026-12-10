# @deepseek-ai/node-addon-system-linux-loong64

Locally built platform package for LoongArch64 (glibc) Linux, assembled the same
way as the upstream `linux-x64` / `linux-arm64` packages but from the sources that
ship inside `@deepseek-ai/node-addon-system` (`src/flock.c`, `src/main.c`).

- `bin/glibc/system.node` — the Node-API v8 flock addon `lib/flock.js` loads.
- `bin/landlock-run` — only present when built with `BUILD_LANDLOCK=1`; statically
  linked against glibc instead of upstream's musl (see `install-system-addon.sh`).

Rebuild with `nixos/patches/dsh-node-addon-loongarch/install-system-addon.sh` after
`npm update -g @deepseek-ai/dsh` (npm replaces `node_modules` and drops this package).
