#!/usr/bin/env bash
# #82：在龙芯上从源码重建 dsh 的 require-builtin 原生插件（带「接受 Electron 43.7.7 运行时指纹」补丁）。
# 源码副本：/root/dsh-core-build/repo（deepseek-ai/dsh-node-addon-require-builtin @ a58d359 + 龙芯运行时探测补丁）。
# 青岚 agent-17，2026-12-10。日志 /root/dsh-core-build/build.log
set -u
export PATH=/run/current-system/sw/bin:$PATH
export npm_config_nodedir=/nix/store/907dz4bqxwcnszvvk7mnaadl1idvs6i6-nodejs-24.22.3
export npm_config_python=/nix/store/k85d8d33p5c5z9gxq9vwwz809gj65f8l-python3-minimal-3.14.10/bin/python3
export https_proxy=http://192.168.50.29:20171 http_proxy=http://192.168.50.29:20171
export no_proxy=localhost,127.0.0.1
cd /root/dsh-core-build/repo || exit 97
echo "=== ADDON_BUILD_START $(date '+%F %T')"
nice -n 15 npx -y pnpm@9.15.9 --version || { echo "ADDON_BUILD_EXIT=98 (npx pnpm failed)"; exit 98; }
NARB_PRODUCT=require-builtin NARB_BACKEND=napi nice -n 15 npx -y pnpm@9.15.9 build:native
rc=$?
echo "ADDON_BUILD_EXIT=$rc $(date '+%F %T')"
ls -la packages/require-builtin/entry/build/napi/napi-v9-linux-loong64-gnu/ 2>&1
exit $rc
