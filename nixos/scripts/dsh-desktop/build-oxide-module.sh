#!/usr/bin/env bash
# #82：在龙芯上从源码构建 @tailwindcss/oxide 的 N-API 原生模块（DSH 的 dsh-taiwind 插件依赖它，npm 上没有 loong64 预编译包）。
# 源码：tailwindlabs/tailwindcss v4.3.3（/nix/store/8fci6knyn6ggp31ih37pvf8jvgavjp3y-tailwindcss-4.3.3，crates/node 即 N-API 绑定）。
# 青岚 agent-17，2026-12-10。日志 /root/dsh-core-build/tw-build.log，结束标记 TW_BUILD_EXIT=<rc>
set -u
export PATH=/run/current-system/sw/bin:$PATH
export https_proxy=http://192.168.50.29:20171 http_proxy=http://192.168.50.29:20171
export no_proxy=localhost,127.0.0.1
SRC=/nix/store/8fci6knyn6ggp31ih37pvf8jvgavjp3y-tailwindcss-4.3.3
W=/root/dsh-core-build/tailwindcss-4.3.3
[ -d "$W" ] || cp -r "$SRC" "$W"
chmod -R u+w "$W"
echo "=== TW_BUILD_START $(date '+%F %T')"
cd "$W" || exit 97
nix-shell -p cargo rustc --run 'cd /root/dsh-core-build/tailwindcss-4.3.3 && CARGO_HOME=/root/dsh-core-build/cargo-home CARGO_TARGET_DIR=/root/dsh-core-build/tw-target nice -n 15 cargo build --release -p tailwind-oxide' > /root/dsh-core-build/tw-build.log 2>&1
rc=$?
echo "TW_BUILD_EXIT=$rc $(date '+%F %T')" | tee -a /root/dsh-core-build/tw-build.log
ls -la /root/dsh-core-build/tw-target/release/*.so 2>&1 | tail -3
exit $rc
