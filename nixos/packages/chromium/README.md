# chromium 子 flake

- `chromiumLoong`：带 LoongArch 补丁的 Chromium；编译缓存（ccache）只在构建机以 `--option sandbox false` 构建时生效，细节与安全边界见 `docs/18-chromium.md` §18.11。
