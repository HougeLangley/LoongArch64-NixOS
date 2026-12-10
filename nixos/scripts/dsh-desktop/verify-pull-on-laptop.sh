#!/usr/bin/env bash
# 在笔记本上验证 unstable 缓存里的新桌面包能被完整拉取并校验签名（一次性商店根 /tmp/dsh-ct-verify，与真商店无关）
export NIX_CONFIG="experimental-features = nix-command flakes
extra-trusted-public-keys = loongarch64nix-unstable-cache-1:wzKt23uxvFjCmuJZ+6FiH35iMsEd5BCZOGUYybheX2U="
U=https://loongarch64nix.homebrewloongarch64.site/cache-unstable
PKG=/nix/store/qzzdl9a1ikpm415w7xravxj95dwxkhci-deepseek-harness-desktop-0.34.0
T="local?root=/tmp/dsh-ct-verify"
rm -rf /tmp/dsh-ct-verify
echo "start $(date '+%F %T')"
echo "== ① 源里能查到"; nix path-info --store "$U" "$PKG" >/dev/null 2>&1; echo "LOOKUP_RC=$?"
echo "== ② 整个闭包拉进一次性商店（不跳过签名校验）"
nix --store "$T" copy --from "$U" "$PKG" > /tmp/verify-pull.log 2>&1; echo "PULL_EXIT=$?"
echo "copied: $(grep -c 'copying path' /tmp/verify-pull.log)"
echo "== ③ 校验内容与签名"
nix --store "$T" store verify "$PKG" 2>&1 | tail -2; echo "VERIFY_RC=${PIPESTATUS[0]}"
echo "== ④ 抽查：商店里 $(ls /tmp/dsh-ct-verify/nix/store | wc -l) 个路径；主程序: $(ls "/tmp/dsh-ct-verify$PKG/bin" 2>/dev/null | tr '\n' ' ')"
rm -rf /tmp/dsh-ct-verify
echo "done $(date '+%F %T')"
