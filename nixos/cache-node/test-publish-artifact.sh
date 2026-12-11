#!/usr/bin/env bash
# publish-artifact.sh / verify-pull.sh 的纯本地夹具测试（不访问网络、不需要 nix/VPS/私钥）。
set -uo pipefail

REPO=$(cd "$(dirname "$(readlink -f "$0")")/../.." && pwd)
PUB=$REPO/nixos/cache-node/publish-artifact.sh
VER=$REPO/nixos/cache-node/verify-pull.sh
T=$(mktemp -d /tmp/pubart-test.XXXXXX)
trap 'rm -rf "$T"' EXIT
PASS=0; FAIL=0
ok()  { PASS=$((PASS+1)); echo "ok $((PASS+FAIL)) - $1"; }
bad() { FAIL=$((FAIL+1)); echo "FAIL - $1"; }
run() { bash -c "$1" >/dev/null 2>&1; }
chk() { if run "$2"; then ok "$1"; else bad "$1"; fi; }

mkdir -p "$T/bin" "$T/cache-stable/nar" "$T/cache-unstable/nar" "$T/store" "$T/base"
printf 'StoreDir: /nix/store\nWantMassQuery: 1\nPriority: 40\n' > "$T/cache-stable/nix-cache-info"
cp "$T/cache-stable/nix-cache-info" "$T/cache-unstable/nix-cache-info"
echo "fake-stable-key" > "$T/stable.secret";   chmod 600 "$T/stable.secret"
echo "fake-unstable-key" > "$T/unstable.secret"; chmod 600 "$T/unstable.secret"
mkdir -p "$T/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-linux-7.3.8" "$T/store/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb-chromium-unwrapped-158"
P1="$T/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-linux-7.3.8"
P2="$T/store/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb-chromium-unwrapped-158"

cat > "$T/bin/nix" <<'EOF'
#!/usr/bin/env bash
echo "NIX $*" >> "$FIXTURE_CALLS"
# copy --to file://<缓存>…：模拟落盘——为每个路径在目标缓存写带 FileSize 的 narinfo（台账口径用）
if [[ "$*" == *"copy --to"* ]]; then
  dest=""
  prev=""
  for a in "$@"; do
    if [ "$prev" = "--to" ]; then dest="$a"; fi
    prev="$a"
  done
  dir=$(echo "$dest" | sed -n 's|^file://\([^?]*\).*|\1|p')
  if [ -n "$dir" ]; then
    mkdir -p "$dir"
    for a in "$@"; do
      case "$a" in /nix/store/*|$STORE_PREFIX/*)
        h=$(basename "$a" | cut -d- -f1)
        printf 'StorePath: %s\nURL: nar/x.nar.zst\nFileSize: 1048576\nSig: k:s\n' "$a" > "$dir/$h.narinfo" ;;
      esac
    done
  fi
fi
exit 0
EOF
cat > "$T/bin/rsync" <<'EOF'
#!/usr/bin/env bash
echo "RSYNC $*" >> "$FIXTURE_CALLS"
exit 0
EOF
cat > "$T/bin/curl" <<'EOF'
#!/usr/bin/env bash
out=""; code="200"; url=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    -o) out="$2"; shift 2 ;;
    -w) shift 2 ;;
    --max-time) shift 2 ;;
    -sS|-fsS|-s) shift ;;
    *) url="$1"; shift ;;
  esac
done
echo "CURL $url" >> "$FIXTURE_CALLS"
[ "${FIXTURE_CURL_404:-0}" = "1" ] && code="404"
if [ -n "$out" ]; then
  if [[ "$url" == *cache-unstable* ]]; then sig="loongarch64nix-unstable-cache-1"; else sig="loongarch64nix-cache-1"; fi
  printf 'StorePath: /nix/store/x\nURL: nar/x.nar.zst\nSig: %s:fake\n' "$sig" > "$out"
  [ "${FIXTURE_BAD_SIG:-0}" = "1" ] && printf 'Sig: wrong-key-1:fake\n' > "$out"
fi
echo "$code"
exit 0
EOF
chmod +x "$T/bin/"*

export FIXTURE_CALLS="$T/calls.log"
BASEENV="PATH=$T/bin:/usr/bin:/bin STORE_PREFIX=$T/store \
STABLE_CACHE=$T/cache-stable UNSTABLE_CACHE=$T/cache-unstable \
STABLE_KEY=$T/stable.secret UNSTABLE_KEY=$T/unstable.secret \
VPS=fakevps STABLE_VPS_DIR=/srv/http/cache/ UNSTABLE_VPS_DIR=/srv/http/cache-unstable/ \
STABLE_URL=https://example.test/cache UNSTABLE_URL=https://example.test/cache-unstable \
UNSTABLE_BASE=$T/base FIXTURE_CALLS=$T/calls.log"

# 1. 参数校验
chk "--cache 非法值 rc=2" "env $BASEENV $PUB --cache bogus $P1; [ \$? = 2 ]"
chk "无路径 rc=2" "env $BASEENV $PUB; [ \$? = 2 ]"
chk "非 store 路径 rc=2" "env $BASEENV $PUB /etc/hostname; [ \$? = 2 ]"
chk "不存在路径 rc=2" "env $BASEENV $PUB $T/store/cccccccccccccccccccccccccccccccc-missing; [ \$? = 2 ]"

# 2. dry-run
chk "dry-run rc=0 且不调 nix/rsync/curl" ": > $FIXTURE_CALLS; env $BASEENV $PUB --cache both --dry-run $P1 $P2 > $T/dry.out 2>&1 && [ \$(grep -c 'dry-run.*rsync' $T/dry.out) -eq 2 ] && [ ! -s $FIXTURE_CALLS ]"

# 3. 全量夹具 both
chk "全量发布 both rc=0" ": > $FIXTURE_CALLS; env $BASEENV $PUB --cache both --bw 300 $P1 $P2 > $T/full.out 2>&1"
chk "nix copy 两条腿" "[ \$(grep -c '^NIX copy --to' $FIXTURE_CALLS) -eq 2 ]"
chk "stable 腿缓存+密钥" "grep -q 'file://$T/cache-stable?compression=zstd&compression-level=5&secret-key=$T/stable.secret' $FIXTURE_CALLS"
chk "unstable 腿缓存+密钥" "grep -q 'file://$T/cache-unstable?compression=zstd&compression-level=5&secret-key=$T/unstable.secret' $FIXTURE_CALLS"
chk "nix copy 带全部顶层路径" "grep '^NIX copy --to' $FIXTURE_CALLS | grep -q '$P1 $P2\$'"
chk "rsync stable 目标" "grep -q '^RSYNC -aW --partial --bwlimit=300 --exclude nar/ $T/cache-stable/ fakevps:/srv/http/cache/\$' $FIXTURE_CALLS"
chk "rsync unstable 目标" "grep -q '^RSYNC -aW --partial --bwlimit=300 --exclude nar/ $T/cache-unstable/ fakevps:/srv/http/cache-unstable/\$' $FIXTURE_CALLS"
chk "先数据后索引（#94）：每腿先 nar/ 后 --exclude" "python3 -c \"
lines = open('$FIXTURE_CALLS').read().splitlines()
r = [l for l in lines if l.startswith('RSYNC')]
ok = (len(r) == 4
      and '/nar/ fakevps:/srv/http/cache/nar/' in r[0] and '--exclude nar/' in r[1]
      and '/nar/ fakevps:/srv/http/cache-unstable/nar/' in r[2] and '--exclude nar/' in r[3])
import sys; sys.exit(0 if ok else 1)
\""
chk "验证日志 4 条签名核对" "[ \$(grep -c 'HTTP 200，签名' $T/full.out) -eq 4 ]"
chk "公网验证 4 次 curl（2 缓存×2 路径）" "[ \$(grep -c '^CURL ' $FIXTURE_CALLS) -eq 4 ]"
chk "narinfo hash 提取正确" "grep -q 'example.test/cache-unstable/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa.narinfo' $FIXTURE_CALLS && grep -q 'example.test/cache/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb.narinfo' $FIXTURE_CALLS"
chk "nar/ 目录不存在时只推索引 pass（不报错）" "mkdir -p $T/cache-nonar; cp $T/cache-stable/nix-cache-info $T/cache-nonar/; : > $FIXTURE_CALLS; env $BASEENV STABLE_CACHE=$T/cache-nonar $PUB --cache stable $P1 >/dev/null 2>&1 && [ \$(grep -c '^RSYNC' $FIXTURE_CALLS) -eq 1 ] && grep -q -- '--exclude nar/' $FIXTURE_CALLS"

# 4. 配额闸门
chk "超配额 rc=13 且未 rsync" ": > $FIXTURE_CALLS; env $BASEENV UNSTABLE_MAX_BYTES=1 $PUB --cache unstable $P1 > $T/quota.out 2>&1; [ \$? = 13 ] && ! grep -q '^RSYNC' $FIXTURE_CALLS"
chk "配额闸门触发 #81 告警钩子（真 notify 脚本写台账）" "[ -s $T/base/failures.jsonl ] && grep -q '\"stage\":\"publish\"' $T/base/failures.jsonl && grep -q 'publish-artifact' $T/base/failures.jsonl"
chk "UNSTABLE_FORCE=1 越过配额" ": > $FIXTURE_CALLS; env $BASEENV UNSTABLE_MAX_BYTES=1 UNSTABLE_FORCE=1 $PUB --cache unstable $P1 >/dev/null 2>&1 && grep -q '^RSYNC' $FIXTURE_CALLS"

# 5. 签名行不符
chk "签名行错误 rc=14" ": > $FIXTURE_CALLS; env $BASEENV FIXTURE_BAD_SIG=1 $PUB --cache stable $P1 >/dev/null 2>&1; [ \$? = 14 ]"

# 5b. 手工台账（#93）
L=$T/base/manual.jsonl
chk "成功发布后台账多一条（batch=manual/路径/版本解析/bytes 求和/keep_until=null）" ": > $FIXTURE_CALLS; rm -f $L; env $BASEENV $PUB --cache both $P2 >/dev/null 2>&1 && [ -s $L ] && python3 -c \"
import json
r=json.loads(open('$L').read().strip())
assert r['batch']=='manual' and r['caches']=='both'
assert r['paths']==['$P2'], r['paths']
assert r['versions']==['158'], r['versions']
assert r['bytes']==1048576, r['bytes']
assert r['keep_until'] is None
print('ledger-ok')
\" | grep -q ledger-ok"
chk "--keep-until 到期日形态入台账" "rm -f $L; env $BASEENV $PUB --cache stable --keep-until 2027-01-01 $P1 >/dev/null 2>&1 && grep -q '\"keep_until\": \"2027-01-01\"' $L"
chk "--keep-until 非法形态拒绝 rc=2" "env $BASEENV $PUB --cache stable --keep-until 明年 $P1 2>/dev/null; [ \$? = 2 ]"
chk "dry-run 不写台账" "rm -f $L; env $BASEENV $PUB --cache both --dry-run $P1 >/dev/null 2>&1 && [ ! -e $L ]"
chk "发布失败（超配额 rc=13）不写台账" "rm -f $L; env $BASEENV UNSTABLE_MAX_BYTES=1 $PUB --cache unstable $P1 >/dev/null 2>&1; [ ! -e $L ]"
chk "--version 覆盖版本解析" "rm -f $L; env $BASEENV $PUB --cache stable --version 9.9.9 $P1 >/dev/null 2>&1 && grep -q '\"9.9.9\"' $L"

# 6. verify-pull.sh
chk "verify-pull both --pull rc=0" ": > $FIXTURE_CALLS; env $BASEENV VERIFY_PULL_ROOT=$T/isostore $VER --cache both --pull $P1 > $T/ver.out 2>&1"
chk "默认带钥：path-info 带 trusted-public-keys" "grep -q '^NIX path-info --store https://example.test/cache --option trusted-public-keys ' $FIXTURE_CALLS"
chk "默认带钥：拉进隔离 store（--to local?root=，任何用户可用）" "grep -q '^NIX copy --from https://example.test/cache --to local?root=$T/isostore --option trusted-public-keys ' $FIXTURE_CALLS"
chk "默认带钥：verify 用同一隔离 store" "grep -q '^NIX store verify --store local?root=$T/isostore --no-trust' $FIXTURE_CALLS"
chk "--system-config：进 daemon store（无 --to 无 --option）" ": > $FIXTURE_CALLS; env $BASEENV $VER --cache stable --pull --system-config $P1 >/dev/null 2>&1 && grep -q '^NIX copy --from https://example.test/cache $P1\$' $FIXTURE_CALLS && ! grep '^NIX' $FIXTURE_CALLS | grep -q -- '--option' && grep -q '^NIX store verify --no-trust $P1\$' $FIXTURE_CALLS"
chk "两缓存 404 → FAIL rc=1" ": > $FIXTURE_CALLS; env $BASEENV FIXTURE_CURL_404=1 $VER --cache both $P1 > $T/ver404.out 2>&1; [ \$? = 1 ] && grep -q 'VERIFY-PULL FAIL' $T/ver404.out"
chk "verify-pull 无路径 rc=2" "env $BASEENV $VER; [ \$? = 2 ]"

echo
echo "===== 夹具结果：$PASS 过 / $FAIL 失败 ====="
[ "$FAIL" = "0" ]
