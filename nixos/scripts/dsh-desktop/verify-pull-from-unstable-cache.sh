#!/usr/bin/env bash
# #82：从 unstable 缓存把 deepseek-harness-desktop 的整个闭包拉进一个一次性商店，并校验签名与内容。
# 相当于外部用户 `nix run github:…#deepseek-harness-desktop` 时的取包路径（前提：配方已推送、客户端信任 unstable 公钥）。
set -u
PKG=/nix/store/wzagrnwp41vbnf7vlh0hjadhfww2apql-deepseek-harness-desktop-0.34.0

# 在构建机自己上验证前，清掉 nix 的二进制缓存查询缓存（Nix ≥ 2.3x：~/.cache/nix/binary-cache-v*.sqlite，
# negative-ttl 默认 3600 秒）。构建时 nix 已经查过这个还不存在的输出路径，404 被缓存一小时，
# 不清掉的话查询直接用缓存回答、不联网，表现是「path … is not valid」。只是缓存，没有 nix 进程在跑时删掉是安全的。
if pgrep -x nix >/dev/null; then
  echo "注意：有 nix 进程在跑，没有清 narinfo 缓存；若下面第 ① 步报 not valid，等它结束再跑" >&2
else
  rm -f "${HOME:-/root}"/.cache/nix/binary-cache-v*.sqlite "${HOME:-/root}"/.cache/nix/binary-cache-v*.sqlite-wal "${HOME:-/root}"/.cache/nix/binary-cache-v*.sqlite-shm
fi
URL=https://loongarch64nix.homebrewloongarch64.site/cache-unstable
export NIX_CONFIG="experimental-features = nix-command flakes
extra-trusted-public-keys = loongarch64nix-unstable-cache-1:wzKt23uxvFjCmuJZ+6FiH35iMsEd5BCZOGUYybheX2U="
T="local?root=/tmp/dsh-cachetest"
date +%T
echo "== ① 源里能查到"; nix path-info --store "$URL" "$PKG"; echo "LOOKUP_RC=$?"
echo "== ② 整个闭包拉进一次性商店（不带 --no-check-sigs：签名不对就会失败）"
rm -rf /tmp/dsh-cachetest
nice -n 10 nix copy --from "$URL" --to "$T" "$PKG"; echo "PULL_EXIT=$?"
echo "== ③ 校验内容与签名"
nix store verify --store "$T" "$PKG"; echo "VERIFY_RC=$?"
echo "== ④ 抽查：商店里有 $(ls /tmp/dsh-cachetest/nix/store | wc -l) 个路径；包内主程序在位：$(ls "/tmp/dsh-cachetest$PKG/bin" 2>/dev/null | tr '\n' ' ')"
rm -rf /tmp/dsh-cachetest
date +%T
