#!/usr/bin/env bash
# #82 第二项：原生 DSH 桌面（dsh-tauri v0.34.0）的 Rust 宿主构建 —— 台式机 .14，低优先级（nice 19），
# 与 #83 的内核构建（nice 10）并行但不抢 CPU。青岚 agent-17，2026-12-10。
# 只做编译（增量，沿用 /root/dsh-target），日志追加到 /root/dsh-cargo.log，结束标记 DSH_CARGO_EXIT=<rc>。
#
# 2026-12-10 14:05 起改走「正规流程」：
#   - electron-rs 打了 LoongArch64 支持补丁（nixos/patches/dsh-electron-loongarch/0001-*.patch）；
#   - tauri-runtime-electron/build.rs 恢复上游原逻辑，只多一个 ELECTRON_RS_VERSION 环境变量
#     （0002-*.patch），构建期从本地缓存取 Electron 43.7.7（龙芯社区预编译包），完成品牌化与
#     桥接脚本（main.cjs 等）的落盘，产物在 /root/dsh-target/electron/linux-loong64/；
#   - Electron 缓存预置在 /root/dsh-cache/electron/linux-loong64/43.7.7（XDG_CACHE_HOME=/root/dsh-cache），
#     命中缓存就不会联网下载。
set -u
cd /root/dsh-src/src/apps/desktop/src-tauri || { echo "DSH_CARGO_EXIT=97 (no src dir)" >> /root/dsh-cargo.log; exit 97; }
export CARGO_TARGET_DIR=/root/dsh-target
export XDG_CACHE_HOME=/root/dsh-cache
export ELECTRON_RS_VERSION="${ELECTRON_RS_VERSION:-43.7.7}"
echo "=== DSH_CARGO_RESTART $(date '+%F %T') nice 19; ELECTRON_RS_VERSION=$ELECTRON_RS_VERSION; electron-rs loong64 patch applied" >> /root/dsh-cargo.log
nix-shell -p cargo rustc pkg-config gtk3 webkitgtk_4_1 libsoup_3 openssl nodejs --run \
  'nice -n 19 cargo build --release' >> /root/dsh-cargo.log 2>&1
rc=$?
echo "DSH_CARGO_EXIT=$rc $(date '+%F %T')" >> /root/dsh-cargo.log
exit "$rc"
