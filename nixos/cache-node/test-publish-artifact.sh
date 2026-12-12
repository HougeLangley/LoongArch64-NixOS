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
n=1
if [ -n "${FIXTURE_RSYNC_COUNT:-}" ]; then
  n=$(( $(cat "$FIXTURE_RSYNC_COUNT" 2>/dev/null || echo 0) + 1 ))
  echo "$n" > "$FIXTURE_RSYNC_COUNT"
fi
if [ -n "${FIXTURE_RSYNC_FAIL_UNTIL:-}" ] && [ "$n" -le "$FIXTURE_RSYNC_FAIL_UNTIL" ]; then
  echo "rsync: connection unexpectedly closed (fixture failure $n)" >&2
  exit 255
fi
if [ -n "${FIXTURE_RSYNC_FAIL_MATCH:-}" ] && [[ "$*" == *"$FIXTURE_RSYNC_FAIL_MATCH"* ]]; then
  echo "rsync: connection unexpectedly closed (fixture match failure)" >&2
  exit 255
fi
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
chk "先数据后索引：每腿先 nar/ 后 --exclude" "python3 -c \"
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
chk "配额闸门触发告警钩子（真 notify 脚本写台账）" "[ -s $T/base/failures.jsonl ] && grep -q '\"stage\":\"publish\"' $T/base/failures.jsonl && grep -q 'publish-artifact' $T/base/failures.jsonl"
chk "UNSTABLE_FORCE=1 越过配额" ": > $FIXTURE_CALLS; env $BASEENV UNSTABLE_MAX_BYTES=1 UNSTABLE_FORCE=1 $PUB --cache unstable $P1 >/dev/null 2>&1 && grep -q '^RSYNC' $FIXTURE_CALLS"

# 5. 签名行不符
chk "签名行错误 rc=14" ": > $FIXTURE_CALLS; env $BASEENV FIXTURE_BAD_SIG=1 $PUB --cache stable $P1 >/dev/null 2>&1; [ \$? = 14 ]"

# 5b. 手工台账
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
chk "dry-run 末行写明「（演练）核对完成，未发布」，不再说「已发布并验证」（预检提醒）" ": > $FIXTURE_CALLS; env $BASEENV $PUB --cache both --dry-run $P1 > $T/dry2.out 2>&1 && grep -q '（演练）核对完成，未发布' $T/dry2.out && ! grep -q '已发布并验证' $T/dry2.out"
chk "真发布末行仍是「已发布并验证」" "env $BASEENV $PUB --cache stable $P1 > $T/real.out 2>&1 && grep -q '已发布并验证' $T/real.out"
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

# 7. 拒绝名单：公网两套缓存不得包含带个人凭证的产物；三处发布脚本各带一份同样的名单
DENA=$REPO/nixos/cache-node/publish-artifact.sh; DENB=$REPO/nixos/cache-node/publish.sh; DENC=$REPO/nixos/unstable-build/publish.sh
extract() { sed -n '/^PUBLISH_DENY=(/,/^)/p' "$1"; }
chk "三处发布脚本的拒绝名单逐字一致" "diff <(extract $DENA) <(extract $DENB) && diff <(extract $DENA) <(extract $DENC)"
chk "名单里只有 store 路径与注释，没有别的形态的内容" "! grep -vE '^\s*(#|$|PUBLISH_DENY=\(|\)|\"/nix/store/[a-z0-9]{32}-[A-Za-z0-9._+\-]*\")' <(extract $DENA)"
mkdir -p "$T/store/qf3px2hywhi0gdfldvljwpdz1ssby134-chromium-unwrapped-158.0.8127.107"
P3="$T/store/qf3px2hywhi0gdfldvljwpdz1ssby134-chromium-unwrapped-158.0.8127.107"
chk "publish-artifact.sh：名单路径 dry-run 拒绝 rc=2、报「拒绝名单」、不调 nix" ": > $FIXTURE_CALLS; env $BASEENV $PUB --cache stable --dry-run $P3 > $T/deny1.out 2>&1; [ \$? = 2 ] && grep -q '拒绝名单' $T/deny1.out && ! grep -q '^NIX' $FIXTURE_CALLS"
chk "publish-artifact.sh：名单路径真发布同样拒绝、不 rsync、不写台账" "rm -f $L; : > $FIXTURE_CALLS; env $BASEENV $PUB --cache both $P3 > $T/deny2.out 2>&1; [ \$? = 2 ] && ! grep -qE '^(NIX|RSYNC)' $FIXTURE_CALLS && [ ! -e $L ]"
chk "publish-artifact.sh：--paths-file 里混入名单路径也拒绝" "printf '%s\n' $P1 $P3 > $T/paths.txt; env $BASEENV $PUB --cache stable --dry-run --paths-file $T/paths.txt > $T/deny3.out 2>&1; [ \$? = 2 ] && grep -q '拒绝名单' $T/deny3.out"
chk "publish-artifact.sh：不在名单里的路径照常（dry-run rc=0）" "env $BASEENV $PUB --cache stable --dry-run $P2 > $T/deny4.out 2>&1 && ! grep -q '拒绝名单' $T/deny4.out"
# unstable-build/publish.sh（整目录 rsync；用假缓存目录 + 夹具的 rsync 桩）
UP=$REPO/nixos/unstable-build/publish.sh; U=$T/ucache; mkdir -p "$U/nar"
printf 'StoreDir: /nix/store\n' > "$U/nix-cache-info"
printf 'StorePath: /nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-linux-7.3.8\nURL: nar/x.nar.zst\nSig: k:s\n' > "$U/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa.narinfo"
UPENV="PATH=$T/bin:/usr/bin:/bin UNSTABLE_CACHE=$U UNSTABLE_VPS=example.test UNSTABLE_VPS_CACHE=/x/ UNSTABLE_VPS_STATUS=/y/"
chk "unstable publish.sh：目录里有名单 narinfo → rc=1、报拒绝、未 rsync" ": > $FIXTURE_CALLS; cp $U/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa.narinfo $U/qf3px2hywhi0gdfldvljwpdz1ssby134.narinfo; env $UPENV bash $UP > $T/up1.out 2>&1; [ \$? = 1 ] && grep -q '拒绝发布' $T/up1.out && grep -q 'qf3px2hy' $T/up1.out && ! grep -q '^RSYNC' $FIXTURE_CALLS"
chk "unstable publish.sh：没有名单 narinfo → 照常发布，且仍是原定的两遍同步（先 nar 后索引）" "rm $U/qf3px2hywhi0gdfldvljwpdz1ssby134.narinfo; : > $FIXTURE_CALLS; env $UPENV bash $UP > $T/up2.out 2>&1 && [ \$? = 0 ] && [ \$(grep -c '^RSYNC' $FIXTURE_CALLS) -eq 2 ] && grep -q '^RSYNC -aW --partial --bwlimit=450 .*ucache/nar/ example.test:/x/nar/' $FIXTURE_CALLS && grep -q -- '--exclude nar/' $FIXTURE_CALLS"
# cache-node/publish.sh（路径写死：拷一份到临时目录，把缓存目录/私钥/身份文件/挂载检查换成临时的，只验证拒绝发生在任何 git/nix 之前）
cat > "$T/bin/mountpoint" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
cat > "$T/bin/git" <<'EOF'
#!/usr/bin/env bash
echo "GIT $*" >> "$FIXTURE_CALLS"
exit 0
EOF
chmod +x "$T/bin/mountpoint" "$T/bin/git"
CP=$T/publish-cn.sh; C=$T/cncache; mkdir -p "$C/nar" "$T/cnsrc"
sed -e "s#^CACHE=/srv/loongarch64nix-cache\$#CACHE=$C#" -e "s#^SRC=/srv/loongarch64nix-src\$#SRC=$T/cnsrc#" \
    -e "s#^KEY=/etc/nix/loongarch64nix.secret\$#KEY=$T/stable.secret#" -e "s#^IDENTITY=/root/identity/identity.json\$#IDENTITY=$T/stable.secret#" \
    "$DENB" > "$CP"
grep -q "^CACHE=$C\$" "$CP" && grep -q "^SRC=$T/cnsrc\$" "$CP" || bad "cache-node/publish.sh 临时副本的路径替换没生效"
printf 'StorePath: /nix/store/x\n' > "$C/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa.narinfo"
CPENV="PATH=$T/bin:/usr/bin:/bin FIXTURE_CALLS=$T/calls.log"
chk "cache-node/publish.sh：缓存源目录里有名单 narinfo → rc=1、报拒绝、未到 git/nix" ": > $FIXTURE_CALLS; cp $C/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa.narinfo $C/qf3px2hywhi0gdfldvljwpdz1ssby134.narinfo; env $CPENV bash -c 'source "$REPO/nixos/cache-node/align-common.sh"; export -f align_src; export REPO_URL="$T/cnorigin.git"; bash "$CP"' > $T/cn1.out 2>&1; [ \$? = 1 ] && grep -q '拒绝发布' $T/cn1.out && ! grep -qE '^(GIT|NIX|RSYNC)' $FIXTURE_CALLS"
# 签名之后、同步之前的第二道闸：让 nix 桩在 copy 时把名单里的 narinfo 写进缓存源目录（模拟某个闭包把它带了进来），
# 脚本必须在 rsync 前拒绝。要让临时副本走到 nix copy，还需补上身份脚本的桩与 nix-cache-info。
mkdir -p "$T/cnsrc/nixos/scripts" "$T/cnsrc/nixos/modules" "$T/cnsrc/nixos/cache-node"
for f in apply-local-identity.sh check-identity-before-switch.sh; do printf '#!/usr/bin/env bash\nexit 0\n' > "$T/cnsrc/nixos/scripts/$f"; chmod +x "$T/cnsrc/nixos/scripts/$f"; done
# cnsrc 构造为含笔记本模块的 git 仓库 + 本地裸仓库 origin（共享对齐逻辑 align_src 可对齐成功）
for f in nixos/modules/laptop.nix nixos/modules/cache-node.nix nixos/cache-node/publish.sh; do echo fixture > "$T/cnsrc/$f"; done
git -C "$T/cnsrc" init -q
git -C "$T/cnsrc" add -A && git -C "$T/cnsrc" -c user.email=t@t -c user.name=t commit -qm base
git init -q --bare "$T/cnorigin.git"
git -C "$T/cnsrc" push -q "$T/cnorigin.git" HEAD:refs/heads/main
git -C "$T/cnsrc" remote add origin "$T/cnorigin.git" 2>/dev/null || true
cat > "$T/bin/nix" <<'EOF'
#!/usr/bin/env bash
echo "NIX $*" >> "$FIXTURE_CALLS"
if [[ "$*" == *"copy --to"* ]]; then
  printf 'StoreDir: /nix/store\nWantMassQuery: 1\nPriority: 40\n' > "$CP_CACHE_DIR/nix-cache-info"
  [ -n "${CP_CACHE_PLANT:-}" ] && printf 'StorePath: /nix/store/x\nURL: nar/x.nar.zst\nSig: k:s\n' > "$CP_CACHE_PLANT"
fi
exit 0
EOF
chmod +x "$T/bin/nix"
CPENV2="PATH=$T/bin:/usr/bin:/bin FIXTURE_CALLS=$T/calls.log CP_CACHE_DIR=$C"
chk "cache-node/publish.sh：签名后缓存源目录出现名单 narinfo（闭包带进来的）→ rsync 前拒绝 rc=1、未 rsync" ": > $FIXTURE_CALLS; rm -f $C/qf3px2hy*.narinfo $C/rzvfq9fz*.narinfo; env $CPENV2 CP_CACHE_PLANT=$C/qf3px2hywhi0gdfldvljwpdz1ssby134.narinfo bash -c 'source "$REPO/nixos/cache-node/align-common.sh"; export -f align_src; export REPO_URL="$T/cnorigin.git"; bash "$CP"' > $T/cn4.out 2>&1; [ \$? = 1 ] && grep -q '签名后缓存源目录里出现拒绝名单' $T/cn4.out && ! grep -q '^RSYNC' $FIXTURE_CALLS && grep -q '^NIX copy' $FIXTURE_CALLS"
chk "cache-node/publish.sh：签名后没有名单 narinfo → 走到 rsync（名单未误拦）" ": > $FIXTURE_CALLS; rm -f $C/qf3px2hy*.narinfo $C/rzvfq9fz*.narinfo; env $CPENV2 CP_CACHE_PLANT=$T/never-planted.narinfo bash -c 'source "$REPO/nixos/cache-node/align-common.sh"; export -f align_src; export REPO_URL="$T/cnorigin.git"; bash "$CP"' > $T/cn5.out 2>&1; ! grep -q '拒绝发布' $T/cn5.out && grep -q '^RSYNC' $FIXTURE_CALLS"
chk "cache-node/publish.sh：名单里的 sandbox 路径同样被拦" "rm $C/qf3px2hywhi0gdfldvljwpdz1ssby134.narinfo; cp $C/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa.narinfo $C/rzvfq9fz63jkcxp80k9mvj83vnyfqg4v.narinfo; env $CPENV bash -c 'source "$REPO/nixos/cache-node/align-common.sh"; export -f align_src; export REPO_URL="$T/cnorigin.git"; bash "$CP"' > $T/cn2.out 2>&1; [ \$? = 1 ] && grep -q 'rzvfq9fz' $T/cn2.out"
chk "cache-node/publish.sh：没有名单 narinfo 时放行到后续步骤（走到 git 即证名单未误拦）" "rm $C/rzvfq9fz63jkcxp80k9mvj83vnyfqg4v.narinfo; : > $FIXTURE_CALLS; env $CPENV bash -c 'source "$REPO/nixos/cache-node/align-common.sh"; export -f align_src; export REPO_URL="$T/cnorigin.git"; bash "$CP"' > $T/cn3.out 2>&1; ! grep -q '拒绝发布' $T/cn3.out && grep -q '^GIT' $FIXTURE_CALLS"
# rsync 有限次重试与退避（2026-12-12 加）：替身 rsync 记调用次数，可按次数/参数模拟失败。
chk "cache-node/publish.sh：rsync 前两次失败第三次成功 → 最终成功且恰好重试 2 次" ": > $FIXTURE_CALLS; rm -f $C/qf3px2hy*.narinfo $C/rzvfq9fz*.narinfo $T/rsync-count; env $CPENV2 RSYNC_MAX_ATTEMPTS=4 RSYNC_BACKOFF_START=0 FIXTURE_RSYNC_FAIL_UNTIL=2 FIXTURE_RSYNC_COUNT=$T/rsync-count bash -c 'source "$REPO/nixos/cache-node/align-common.sh"; export -f align_src; export REPO_URL="$T/cnorigin.git"; bash "$CP"' > $T/cn6.out 2>&1; [ \$? = 0 ] && [ \$(grep -c '^RSYNC' $FIXTURE_CALLS) -eq 4 ] && grep -q '第 1 次失败，0 秒后重试' $T/cn6.out && grep -q '第 2 次失败，0 秒后重试' $T/cn6.out && grep -q 'published:' $T/cn6.out"
chk "cache-node/publish.sh：rsync 一直失败 → 重试到上限后非零退出、不执行索引步、留「已构建并签名、未分发」" ": > $FIXTURE_CALLS; rm -f $T/rsync-count; env $CPENV2 RSYNC_MAX_ATTEMPTS=4 RSYNC_BACKOFF_START=0 FIXTURE_RSYNC_FAIL_MATCH=nar/ FIXTURE_RSYNC_COUNT=$T/rsync-count bash -c 'source "$REPO/nixos/cache-node/align-common.sh"; export -f align_src; export REPO_URL="$T/cnorigin.git"; bash "$CP"' > $T/cn7.out 2>&1; [ \$? != 0 ] && [ \$(grep -c '^RSYNC' $FIXTURE_CALLS) -eq 4 ] && ! grep -q 'exclude nar/' $FIXTURE_CALLS && grep -q '第 3 次失败，0 秒后重试' $T/cn7.out && grep -q '已构建并签名、未分发' $T/cn7.out"
chk "cache-node/publish.sh：数据步成功、索引步一直失败 → 索引重试到上限后非零、留「索引未分发」" ": > $FIXTURE_CALLS; rm -f $T/rsync-count; env $CPENV2 RSYNC_MAX_ATTEMPTS=3 RSYNC_BACKOFF_START=0 FIXTURE_RSYNC_FAIL_MATCH=--exclude FIXTURE_RSYNC_COUNT=$T/rsync-count bash -c 'source "$REPO/nixos/cache-node/align-common.sh"; export -f align_src; export REPO_URL="$T/cnorigin.git"; bash "$CP"' > $T/cn8.out 2>&1; [ \$? != 0 ] && [ \$(grep -c '^RSYNC' $FIXTURE_CALLS) -eq 4 ] && [ \$(grep -c 'exclude nar/' $FIXTURE_CALLS) -eq 3 ] && grep -q '索引未分发' $T/cn8.out"

echo
echo "===== 夹具结果：$PASS 过 / $FAIL 失败 ====="
[ "$FAIL" = "0" ]
