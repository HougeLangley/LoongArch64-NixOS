# chromium 子 flake

- `chromiumLoong`：带 LoongArch 补丁的 Chromium。默认沙箱构建必成功（`ccache-guard.sh` 在缓存目录不可写时自动禁用 ccache）；关沙箱构建只允许有人值守并跑前跑后核对 `/dev/null` 等核心设备节点，细节见 `docs/18-chromium.md` §18.11。
