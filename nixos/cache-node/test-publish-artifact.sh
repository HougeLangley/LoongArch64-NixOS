#!/usr/bin/env bash
# publish-artifact.sh / verify-pull.sh 的纯本地夹具测试（不访问网络、不需要 nix/VPS/私钥）。
set -uo pipefail

REPO=$(cd "$(dirname "$(readlink -f "$0")")/../.." && pwd)
PUB=$REPO/nixos/cache-node/publish-artifact.sh
VER=$REPO/nixos/cache-node/verify-pull.sh
T=$(mktemp -d /tmp/pubart-test.XXXXXX)
# trap-TEMP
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
if [[ "$*" == *"derivation show"* ]]; then
  [ -n "${FIXTURE_EVAL_JSON:-}" ] && cat "$FIXTURE_EVAL_JSON"
  exit 0
fi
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
cat > "$T/bin/nix-store" <<'EOF'
#!/usr/bin/env bash
if [ "${FIXTURE_EVAL:-0}" = 1 ]; then
  echo "NIXSTORE $*" >> "$FIXTURE_CALLS"
  case "$*" in
    *"-qR"*) echo "${FIXTURE_EVAL_RUNTIME:-$P1}"; exit 0 ;;
    *"--deriver"*) echo "${FIXTURE_EVAL_DRV}"; exit 0 ;;
    *"--outputs"*) echo "${FIXTURE_EVAL_FOD}"; exit 0 ;;
  esac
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

# 5c. 求值输入：闭包内派生的固定输出 inputDrvs（IFD 源码 FOD）随稳定缓存发布
FOD="$T/store/dddddddddddddddddddddddddddddddd-desktop-src"
mkdir -p "$FOD"
TOPDRV="$T/store/eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee-top.drv"
FODDRV="$T/store/ffffffffffffffffffffffffffffffff-fod.drv"
: > "$TOPDRV"; : > "$FODDRV"
python3 - "$T/eval.json" "$TOPDRV" "$FODDRV" "$FOD" <<'PY'
import json, sys
out, top, fod, src = sys.argv[1:5]
json.dump({
    top: {"env": {}, "outputs": {}, "inputDrvs": {fod: {"outputs": ["out"]}}},
    fod: {"env": {"outputHash": "sha256-fixture"}, "outputs": {"out": {"path": src}}},
}, open(out, "w"))
PY
EVALENV="FIXTURE_EVAL=1 FIXTURE_EVAL_RUNTIME=$P1 FIXTURE_EVAL_DRV=$TOPDRV FIXTURE_EVAL_FOD=$FOD FIXTURE_EVAL_JSON=$T/eval.json"
chk "求值输入单跑 --eval-inputs-only：只发布 FOD 到稳定缓存并核对它的 narinfo" ": > $FIXTURE_CALLS; rm -f $L; env $BASEENV $EVALENV $PUB --cache stable --eval-inputs-only --closure $P1 > $T/evalonly.out 2>&1; rc=\$?; [ \$rc = 0 ] && grep '^NIX copy --to' $FIXTURE_CALLS | grep -q ' $FOD\$' && ! grep '^NIX copy --to' $FIXTURE_CALLS | grep -q ' $P1\$' && grep -q '求值输入' $T/evalonly.out && grep -q 'CURL .*dddddddddddddddddddddddddddddddd.narinfo' $FIXTURE_CALLS"
chk "--list-eval-inputs：只把求值输入路径打印到 stdout，不签名/不同步" ": > $FIXTURE_CALLS; out=\$(env $BASEENV $EVALENV $PUB --list-eval-inputs --closure $P1 2>$T/list.err); rc=\$?; [ \$rc = 0 ] && [ \"\$out\" = \"$FOD\" ] && [ ! -s $T/list.err ] && ! grep -qE '^(NIX copy|RSYNC|CURL)' $FIXTURE_CALLS"
# --list-eval-inputs 与 --eval-inputs-only 用同一收集函数：两入口对同一夹具
# 列出/发布同一批求值输入（desktop-src）。eval-inputs-only 走到签名/同步阶段
# （测试环境无私钥），故只断言计划输出含该路径，不要求 rc=0。
ls_out="$T/list-out.txt"; on_out="$T/only-out.txt"
rm -f "$FIXTURE_CALLS" "$ls_out" "$on_out"
( env $EVALENV PATH="$T/bin:/run/current-system/sw/bin:/usr/bin:/bin" STORE_PREFIX="$T/store" bash "$PUB" \
    --list-eval-inputs --closure "$TOPDRV" ) > "$ls_out" 2>&1; r1=$?
rm -f "$FIXTURE_CALLS"
( env $BASEENV $EVALENV bash "$PUB" \
    --eval-inputs-only "$P1" ) > "$on_out" 2>&1; r2=$?
if [ "$r1" = 0 ] \
   && grep -qF "desktop-src" "$ls_out" \
   && grep -qF "desktop-src" "$on_out"; then
  ok "list-eval-inputs 与 eval-inputs-only 路径集合相同（含 desktop-src）"
else
  bad "集合相同：r1=$r1 r2=$r2 list=$(head -2 "$ls_out" 2>/dev/null | tr '\n' '|') on=$(head -3 "$on_out" 2>/dev/null | tr '\n' '|')"
fi


chk "正常发布 both：stable 腿带求值输入、unstable 腿不带，且 stable 核对 FOD narinfo" ": > $FIXTURE_CALLS; env $BASEENV $EVALENV $PUB --cache both $P1 > $T/evalfull.out 2>&1; rc=\$?; [ \$rc = 0 ] && python3 -c \"
calls = open('$FIXTURE_CALLS').read().splitlines()
copies = [l for l in calls if l.startswith('NIX copy --to')]
assert len(copies) == 2, copies
assert '$FOD' in copies[0] and '$P1' in copies[0], copies[0]
assert '$P1' in copies[1] and '$FOD' not in copies[1], copies[1]
curls = [l for l in calls if l.startswith('CURL ')]
assert sum('dddddddddddddddddddddddddddddddd.narinfo' in l for l in curls) == 1, curls
\""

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
# 夹具用替身 git：checkout 用于把身份回填文件恢复到主线版本（复制基线），diff --quiet 恒成功。
args=("$@"); i=0
while [ "$i" -lt "${#args[@]}" ]; do
  case "${args[$i]}" in -C) i=$((i + 2)) ;; *) break ;; esac
done
cmd="${args[$i]:-}"
case "$cmd" in
  checkout)
    if [ -n "${FIXTURE_USERS_MAIN:-}" ] && [ -n "${FIXTURE_USERS_TARGET:-}" ] && [ -f "$FIXTURE_USERS_MAIN" ]; then
      cp "$FIXTURE_USERS_MAIN" "$FIXTURE_USERS_TARGET" 2>/dev/null || true
    fi
    exit 0 ;;
  diff) exit 0 ;;
esac
exit 0
EOF
chmod +x "$T/bin/mountpoint" "$T/bin/git"
CP=$T/publish-cn.sh; C=$T/cncache; mkdir -p "$C/nar" "$T/cnsrc"
sed -e "s#^CACHE=/srv/loongarch64nix-cache\$#CACHE=$C#" -e "s#^SRC=/srv/loongarch64nix-src\$#SRC=$T/cnsrc#" \
    -e "s#^KEY=/etc/nix/loongarch64nix.secret\$#KEY=$T/stable.secret#" -e "s#^IDENTITY=/root/identity/identity.json\$#IDENTITY=$T/laptop-identity.json#" \
    "$DENB" > "$CP"
grep -q "^CACHE=$C\$" "$CP" && grep -q "^SRC=$T/cnsrc\$" "$CP" || bad "cache-node/publish.sh 临时副本的路径替换没生效"
printf 'StorePath: /nix/store/x\n' > "$C/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa.narinfo"
# 身份夹具先就位（publish.sh 在拒绝名单检查之前会先查身份文件存在）
printf '{"userName":"laptopuser","authorizedKeys":["ssh-ed25519 AAAAlaptopFixtKey laptop@fixture"]}\n' > "$T/laptop-identity.json"
printf '{"userName":"desktopuser","authorizedKeys":["ssh-ed25519 AAAADesktopFixtureKey01 desktop@fixture"]}\n' > "$T/desktop-identity.json"
CPENV="PATH=$T/bin:/usr/bin:/bin FIXTURE_CALLS=$T/calls.log"
chk "cache-node/publish.sh：缓存源目录里有名单 narinfo → rc=1、报拒绝、未到 git/nix" ": > $FIXTURE_CALLS; cp $C/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa.narinfo $C/qf3px2hywhi0gdfldvljwpdz1ssby134.narinfo; env $CPENV bash -c 'source "$REPO/nixos/cache-node/align-common.sh"; export -f align_src; export REPO_URL="$T/cnorigin.git"; bash "$CP"' > $T/cn1.out 2>&1; [ \$? = 1 ] && grep -q '拒绝发布' $T/cn1.out && ! grep -qE '^(GIT|NIX|RSYNC)' $FIXTURE_CALLS"
# 签名之后、同步之前的第二道闸：让 nix 桩在 copy 时把名单里的 narinfo 写进缓存源目录（模拟某个闭包把它带了进来），
# 脚本必须在 rsync 前拒绝。要让临时副本走到 nix copy，还需补上身份脚本的桩与 nix-cache-info。
mkdir -p "$T/cnsrc/nixos/scripts" "$T/cnsrc/nixos/modules" "$T/cnsrc/nixos/cache-node"
# 两份身份夹具（台式机 9 条公钥、笔记本 1 条；Content 是夹具，不含真实身份）
printf '{"userName":"laptopuser","authorizedKeys":["ssh-ed25519 AAAAlaptopFixtKey laptop@fixture"]}\n' > "$T/laptop-identity.json"
python3 - "$T/desktop-identity.json" <<'PY'
import json, sys
keys = ["ssh-ed25519 AAAADesktopFixtureKey%02d desktop@fixture" % i for i in range(1, 10)]
json.dump({"userName": "desktopuser", "authorizedKeys": keys}, open(sys.argv[1], "w"))
PY
# 身份回填桩：按身份文件写 users.nix（模拟 apply-local-identity.sh 的改动）；FIXTURE_APPLY_RESIDUE=1 时故意残留一条别的公钥
cat > "$T/cnsrc/nixos/scripts/apply-local-identity.sh" <<'EOF'
#!/usr/bin/env bash
echo "APPLY $2" >> "$FIXTURE_CALLS"
python3 - "$2" "$1/modules/users.nix" <<'PY'
import json, sys
idf, out = sys.argv[1:3]
d = json.load(open(idf))
lines = ['{ ... }:', '{', '  userName = "%s";' % d["userName"], '  adminKeys = [']
lines += ['    "%s"' % k for k in d.get("authorizedKeys", [])]
lines += ['  ];', '}', '']
open(out, "w").write("\n".join(lines))
PY
if [ "${FIXTURE_APPLY_RESIDUE:-0}" = 1 ]; then
  sed -i '/^  \];/i\    "ssh-ed25519 AAAALaptopResidueKey laptop@fixture"' "$1/modules/users.nix"
fi
exit 0
EOF
printf '#!/usr/bin/env bash\nexit 0\n' > "$T/cnsrc/nixos/scripts/check-identity-before-switch.sh"
printf '#!/usr/bin/env bash\necho "CHECK $*" >> "$FIXTURE_CALLS"\nexit "${FIXTURE_CHECK_RC:-0}"\n' > "$T/cnsrc/nixos/cache-node/check-desktop-closure.sh"
chmod +x "$T/cnsrc/nixos/scripts/"*.sh "$T/cnsrc/nixos/cache-node/check-desktop-closure.sh"
# users.nix 主线基线（替身 git 的 checkout 用它恢复）；发布结束后应回到这条基线再套回笔记本身份
printf '{ ... }:\n{\n  userName = "user";\n  adminKeys = [ ];\n}\n' > "$T/users-mainline.nix"
cp "$T/users-mainline.nix" "$T/cnsrc/nixos/modules/users.nix"
# 台式机构建产物夹具（按真实闭包布局）：etc/ssh/authorized_keys.d/<用户> 存在；**没有 etc/passwd**
#（真实闭包里 /etc/passwd 由激活脚本生成，不在系统闭包里；夹具也不造，防止旧写法被误放回）。
for variant in good bad nouser placeholder; do
  mkdir -p "$T/heavy-$variant/etc/ssh/authorized_keys.d"
done
for i in $(seq 1 9); do echo "ssh-ed25519 AAAADesktopFixtureKey$(printf '%02d' "$i") desktop@fixture" >> "$T/heavy-good/etc/ssh/authorized_keys.d/desktopuser"; done
echo "ssh-ed25519 AAAADesktopFixtureKey01 desktop@fixture" > "$T/heavy-bad/etc/ssh/authorized_keys.d/desktopuser"
# 真实格式：NixOS 生成的 authorized_keys 在密钥后面带一个空行——夹具照造，否则用 wc -l 数行数的旧写法测不出错
for f in "$T/heavy-good/etc/ssh/authorized_keys.d/desktopuser" "$T/heavy-bad/etc/ssh/authorized_keys.d/desktopuser" "$T/heavy-placeholder/etc/ssh/authorized_keys.d/user"; do echo >> "$f"; done
echo >> "$T/heavy-placeholder/etc/ssh/authorized_keys.d/desktopuser"
# nouser：没有 desktopuser 的公钥文件（应判失败）；placeholder：多一个占位用户 user 的文件（应判失败）
cp -a "$T/heavy-good/etc" "$T/heavy-placeholder/"
echo "ssh-ed25519 AAAAPlaceholderKey user@fixture" > "$T/heavy-placeholder/etc/ssh/authorized_keys.d/user"
mkdir -p "$T/laptop-result"
# cnsrc 构造为含笔记本模块的 git 仓库 + 本地裸仓库 origin（共享对齐逻辑 align_src 可对齐成功）
for f in nixos/modules/laptop.nix nixos/modules/cache-node.nix nixos/cache-node/publish.sh; do echo fixture > "$T/cnsrc/$f"; done
# 属性唯一出处与一致性断言用的文件
mkdir -p "$T/cnsrc/nixos/scripts/deploy" "$T/cnsrc/nixos/desktop-update" "$T/cnsrc/nixos/modules"
printf 'loongarch64\n' > "$T/cnsrc/nixos/deploy-attr.txt"
printf 'DEPLOY_ATTR="${DEPLOY_ATTR:-loongarch64}"\n' > "$T/cnsrc/nixos/scripts/deploy/deploy-gate.sh"
printf 'FLAKE_ATTR="${FLAKE_ATTR:-loongarch64}"\n' > "$T/cnsrc/nixos/desktop-update/weekly-update.sh"
printf 'FLAKE_ATTR = builtins.replaceStrings ["\n"] [""] (builtins.readFile ../deploy-attr.txt);\n' > "$T/cnsrc/nixos/modules/desktop-weekly-update.nix"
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
CPENV2="PATH=$T/bin:/usr/bin:/bin FIXTURE_CALLS=$T/calls.log CP_CACHE_DIR=$C \
PUBLISH_DESKTOP_IDENTITY=$T/desktop-identity.json PUBLISH_DESKTOP_LINK=$T/heavy-good \
PUBLISH_LAPTOP_LINK=$T/laptop-result FIXTURE_USERS_MAIN=$T/users-mainline.nix \
FIXTURE_USERS_TARGET=$T/cnsrc/nixos/modules/users.nix"
chk "cache-node/publish.sh：签名后缓存源目录出现名单 narinfo（闭包带进来的）→ rsync 前拒绝 rc=1、未 rsync" ": > $FIXTURE_CALLS; rm -f $C/qf3px2hy*.narinfo $C/rzvfq9fz*.narinfo; env $CPENV2 CP_CACHE_PLANT=$C/qf3px2hywhi0gdfldvljwpdz1ssby134.narinfo bash -c 'source "$REPO/nixos/cache-node/align-common.sh"; export -f align_src; export REPO_URL="$T/cnorigin.git"; bash "$CP"' > $T/cn4.out 2>&1; [ \$? = 1 ] && grep -q '签名后缓存源目录里出现拒绝名单' $T/cn4.out && ! grep -q '^RSYNC' $FIXTURE_CALLS && grep -q '^NIX copy' $FIXTURE_CALLS"
chk "cache-node/publish.sh：签名后没有名单 narinfo → 走到 rsync（名单未误拦）" ": > $FIXTURE_CALLS; rm -f $C/qf3px2hy*.narinfo $C/rzvfq9fz*.narinfo; env $CPENV2 CP_CACHE_PLANT=$T/never-planted.narinfo bash -c 'source "$REPO/nixos/cache-node/align-common.sh"; export -f align_src; export REPO_URL="$T/cnorigin.git"; bash "$CP"' > $T/cn5.out 2>&1; ! grep -q '拒绝发布' $T/cn5.out && grep -q '^RSYNC' $FIXTURE_CALLS"
chk "cache-node/publish.sh：名单里的 sandbox 路径同样被拦" "rm $C/qf3px2hywhi0gdfldvljwpdz1ssby134.narinfo; cp $C/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa.narinfo $C/rzvfq9fz63jkcxp80k9mvj83vnyfqg4v.narinfo; env $CPENV bash -c 'source "$REPO/nixos/cache-node/align-common.sh"; export -f align_src; export REPO_URL="$T/cnorigin.git"; bash "$CP"' > $T/cn2.out 2>&1; [ \$? = 1 ] && grep -q 'rzvfq9fz' $T/cn2.out"
chk "cache-node/publish.sh：没有名单 narinfo 时放行到后续步骤（走到 git 即证名单未误拦）" "rm $C/rzvfq9fz63jkcxp80k9mvj83vnyfqg4v.narinfo; : > $FIXTURE_CALLS; env $CPENV bash -c 'source "$REPO/nixos/cache-node/align-common.sh"; export -f align_src; export REPO_URL="$T/cnorigin.git"; bash "$CP"' > $T/cn3.out 2>&1; ! grep -q '拒绝发布' $T/cn3.out && grep -q '^GIT' $FIXTURE_CALLS"
# rsync 有限次重试与退避（2026-12-12 加）：替身 rsync 记调用次数，可按次数/参数模拟失败。
chk "cache-node/publish.sh：rsync 前两次失败第三次成功 → 最终成功且恰好重试 2 次" ": > $FIXTURE_CALLS; rm -f $C/qf3px2hy*.narinfo $C/rzvfq9fz*.narinfo $T/rsync-count; env $CPENV2 RSYNC_MAX_ATTEMPTS=4 RSYNC_BACKOFF_START=0 FIXTURE_RSYNC_FAIL_UNTIL=2 FIXTURE_RSYNC_COUNT=$T/rsync-count bash -c 'source "$REPO/nixos/cache-node/align-common.sh"; export -f align_src; export REPO_URL="$T/cnorigin.git"; bash "$CP"' > $T/cn6.out 2>&1; [ \$? = 0 ] && [ \$(grep -c '^RSYNC' $FIXTURE_CALLS) -eq 4 ] && grep -q '第 1 次失败，0 秒后重试' $T/cn6.out && grep -q '第 2 次失败，0 秒后重试' $T/cn6.out && grep -q 'published:' $T/cn6.out"
chk "cache-node/publish.sh：rsync 一直失败 → 重试到上限后非零退出、不执行索引步、留「已构建并签名、未分发」" ": > $FIXTURE_CALLS; rm -f $T/rsync-count; env $CPENV2 RSYNC_MAX_ATTEMPTS=4 RSYNC_BACKOFF_START=0 FIXTURE_RSYNC_FAIL_MATCH=nar/ FIXTURE_RSYNC_COUNT=$T/rsync-count bash -c 'source "$REPO/nixos/cache-node/align-common.sh"; export -f align_src; export REPO_URL="$T/cnorigin.git"; bash "$CP"' > $T/cn7.out 2>&1; [ \$? != 0 ] && [ \$(grep -c '^RSYNC' $FIXTURE_CALLS) -eq 4 ] && ! grep -q 'exclude nar/' $FIXTURE_CALLS && grep -q '第 3 次失败，0 秒后重试' $T/cn7.out && grep -q '已构建并签名、未分发' $T/cn7.out"
chk "cache-node/publish.sh：数据步成功、索引步一直失败 → 索引重试到上限后非零、留「索引未分发」" ": > $FIXTURE_CALLS; rm -f $T/rsync-count; env $CPENV2 RSYNC_MAX_ATTEMPTS=3 RSYNC_BACKOFF_START=0 FIXTURE_RSYNC_FAIL_MATCH=--exclude FIXTURE_RSYNC_COUNT=$T/rsync-count bash -c 'source "$REPO/nixos/cache-node/align-common.sh"; export -f align_src; export REPO_URL="$T/cnorigin.git"; bash "$CP"' > $T/cn8.out 2>&1; [ \$? != 0 ] && [ \$(grep -c '^RSYNC' $FIXTURE_CALLS) -eq 4 ] && [ \$(grep -c 'exclude nar/' $FIXTURE_CALLS) -eq 3 ] && grep -q '索引未分发' $T/cn8.out"

# == G 段（2026-12-13 加）：台式机身份回填、闭包产物断言、发布后完整性断言 ==
echo "== G 段：两份身份回填与台式机闭包断言 =="
run_cn() { # $1=输出文件；其余为额外环境变量
  local out="$1"; shift
  : > "$FIXTURE_CALLS"; rm -f "$T/rsync-count"
  env $CPENV2 "$@" bash -c "source '$REPO/nixos/cache-node/align-common.sh'; export -f align_src; export REPO_URL='$T/cnorigin.git'; bash '$CP'" >"$out" 2>&1
}

run_cn "$T/g1.out"; rc=$?
[ "$rc" = 0 ] && ok "G1 正常发布成功（rc=0，台式机身份构建 + 笔记本身份构建 + 发布后检查）" || bad "G1 rc=$rc（$(tail -2 "$T/g1.out" | tr '\n' '|')）"
python3 - "$FIXTURE_CALLS" "$T/desktop-identity.json" "$T/laptop-identity.json" <<'PY' && ok "G1 顺序：恢复主线 → 套台式机身份 → build heavy → 恢复主线 → 套笔记本身份 → build laptop，且发布后检查在同步之后" || bad "G1 身份顺序/检查顺序不对"
import sys
calls = [l.rstrip("\n") for l in open(sys.argv[1]) if l.strip()]
def first(pred, start=0):
    for i in range(start, len(calls)):
        if pred(calls[i]): return i
    return -1
desk = first(lambda l: l.startswith("APPLY ") and sys.argv[2] in l)
lapt = first(lambda l: l.startswith("APPLY ") and sys.argv[3] in l)
heavy = first(lambda l: l.startswith("NIX build ") and "nixosConfigurations.loongarch64.config" in l)
laptop = first(lambda l: l.startswith("NIX build ") and "loongarch64-laptop" in l)
check = first(lambda l: l.startswith("CHECK "))
rsync = max(i for i, l in enumerate(calls) if l.startswith("RSYNC"))
git_before_desk = any(l.startswith("GIT ") and "checkout" in l for l in calls[:desk])
git_before_lapt = any(l.startswith("GIT ") and "checkout" in l for l in calls[heavy:lapt])
assert desk != -1 and heavy > desk, (desk, heavy)
assert lapt > heavy and laptop > lapt, (heavy, lapt, laptop)
assert git_before_desk and git_before_lapt, "缺少套用前的恢复"
assert check > rsync, (rsync, check)
PY
grep -q "identity residue check：源码树为笔记本身份" "$T/g1.out" && ok "G1 发布结束断言源码树为笔记本身份（无残留）" || bad "G1 缺残留检查日志"

run_cn "$T/g2.out" PUBLISH_DESKTOP_IDENTITY="$T/no-such-desktop-identity.json"; rc=$?
[ "$rc" = 3 ] && ok "G2 台式机身份文件缺失 → rc=3（不构建、非零退出）" || bad "G2 rc=$rc"
grep -q "缺少desktop身份文件" "$T/g2.out" && ok "G2 说明性告警写明缺台式机身份文件" || bad "G2 告警文案不对"
grep -q "^NIX build .*nixosConfigurations\.loongarch64\.config" "$FIXTURE_CALLS" && bad "G2 身份缺失却仍构建了台式机闭包" || ok "G2 身份缺失时没有构建台式机闭包"

run_cn "$T/g3.out" PUBLISH_DESKTOP_LINK="$T/heavy-bad"; rc=$?
[ "$rc" = 3 ] && ok "G3 台式机闭包公钥条数不符（1≠9）→ rc=3、不发布" || bad "G3 rc=$rc"
grep -q "台式机闭包身份断言失败" "$T/g3.out" && ok "G3 报「台式机闭包身份断言失败」" || bad "G3 缺产物断言文案"
grep -q "^NIX copy --to" "$FIXTURE_CALLS" && bad "G3 断言失败却仍签名发布" || ok "G3 断言失败时没有签名发布"

run_cn "$T/g4.out" FIXTURE_APPLY_RESIDUE=1; rc=$?
[ "$rc" = 3 ] && ok "G4 套身份后残留别的公钥 → rc=3（两份身份互不残留）" || bad "G4 rc=$rc"
grep -q "身份断言失败" "$T/g4.out" && ok "G4 残留断言命中" || bad "G4 缺残留断言文案"

run_cn "$T/g5.out" FIXTURE_CHECK_RC=1; rc=$?
[ "$rc" = 4 ] && ok "G5 发布后完整性断言失败 → rc=4（单元以「台式机闭包不完整」失败）" || bad "G5 rc=$rc"
grep -q "台式机闭包不完整" "$T/g5.out" && ok "G5 文案明确「台式机闭包不完整」" || bad "G5 缺文案"
python3 - "$FIXTURE_CALLS" <<'PY' && ok "G5 检查在同步之后执行（不是跳过发布后检查）" || bad "G5 检查顺序不对"
import sys
calls = [l.rstrip("\n") for l in open(sys.argv[1]) if l.strip()]
rsync = [i for i, l in enumerate(calls) if l.startswith("RSYNC")]
check = [i for i, l in enumerate(calls) if l.startswith("CHECK ")]
assert rsync and check and check[0] > rsync[-1], (rsync, check)
PY

# G9–G11：属性唯一出处与一致性断言（2026-12-13 加）
cp "$T/cnsrc/nixos/scripts/deploy/deploy-gate.sh" "$T/gate-stub.bak"
printf 'DEPLOY_ATTR="${DEPLOY_ATTR:-loongarch64-heavy}"\n' > "$T/cnsrc/nixos/scripts/deploy/deploy-gate.sh"
run_cn "$T/g9.out"; rc=$?
[ "$rc" = 2 ] && ok "G9 发布属性与放行脚本默认值不一致 → 构建前失败（rc=2）" || bad "G9 rc=$rc"
grep -q "部署属性不一致" "$T/g9.out" && ok "G9 文案写明属性不一致" || bad "G9 缺文案"
grep -q "^NIX build" "$FIXTURE_CALLS" && bad "G9 属性不一致却仍构建" || ok "G9 属性不一致时没有构建"
cp "$T/gate-stub.bak" "$T/cnsrc/nixos/scripts/deploy/deploy-gate.sh"

cp "$T/cnsrc/nixos/desktop-update/weekly-update.sh" "$T/weekly-stub.bak"
printf 'FLAKE_ATTR="${FLAKE_ATTR:-loongarch64-heavy}"\n' > "$T/cnsrc/nixos/desktop-update/weekly-update.sh"
run_cn "$T/g10.out"; rc=$?
[ "$rc" = 2 ] && ok "G10 周更脚本默认 FLAKE_ATTR 不一致 → 构建前失败（rc=2）" || bad "G10 rc=$rc"
grep -q "部署属性不一致" "$T/g10.out" && ok "G10 文案写明属性不一致" || bad "G10 缺文案"
cp "$T/weekly-stub.bak" "$T/cnsrc/nixos/desktop-update/weekly-update.sh"

mv "$T/cnsrc/nixos/deploy-attr.txt" "$T/deploy-attr.bak"
run_cn "$T/g11.out"; rc=$?
[ "$rc" = 2 ] && ok "G11 缺少属性唯一出处 → 构建前失败（rc=2）" || bad "G11 rc=$rc"
grep -q "缺少部署属性唯一出处" "$T/g11.out" && ok "G11 文案写明缺属性出处" || bad "G11 缺文案"
mv "$T/deploy-attr.bak" "$T/cnsrc/nixos/deploy-attr.txt"

# G1b：夹具按真实闭包布局造（没有 etc/passwd）；旧写法读 etc/passwd 会在这里误判失败
[ ! -e "$T/heavy-good/etc/passwd" ] && ok "G1b 夹具按真实布局：heavy 闭包没有 etc/passwd（旧写法会误判，本卡已不用它）" || bad "G1b 夹具又造了 etc/passwd，测试无法防止旧写法回归"
# G1c：夹具按真实格式造——1 条密钥后面带一个空行；用 wc -l 数行数的旧写法会把它数成 2（反例：防旧写法回归）
[ "$(grep -cE '^(ssh-|ecdsa-|sk-)' "$T/heavy-bad/etc/ssh/authorized_keys.d/desktopuser")" = 1 ] && [ "$(wc -l < "$T/heavy-bad/etc/ssh/authorized_keys.d/desktopuser")" = 2 ] && ok "G1c 夹具按真实格式：1 条密钥带尾随空行（wc -l 会数成 2，本卡不用它）" || bad "G1c 夹具的 authorized_keys 格式与真实闭包不一致（应 1 条密钥 + 1 个空行）"

run_cn "$T/g7.out" PUBLISH_DESKTOP_LINK="$T/heavy-nouser"; rc=$?
[ "$rc" = 3 ] && ok "G7 闭包里没有该用户的 authorized_keys 文件（真实缺失）→ rc=3、不发布" || bad "G7 rc=$rc"
grep -q "台式机闭包身份断言失败" "$T/g7.out" && ok "G7 报产物断言失败" || bad "G7 缺文案"

run_cn "$T/g8.out" PUBLISH_DESKTOP_LINK="$T/heavy-placeholder"; rc=$?
[ "$rc" = 3 ] && ok "G8 闭包里残留占位用户 user 的公钥文件 → rc=3、不发布" || bad "G8 rc=$rc"
grep -q "占位用户 user" "$T/g8.out" && ok "G8 文案指出占位用户残留" || bad "G8 缺占位用户文案"

run_cn "$T/g6.out" FIXTURE_CHECK_RC=2; rc=$?
[ "$rc" = 0 ] && ok "G6 发布后完整性「无法判断」（退出码 2，通路抖动）→ 发布仍算成功（不误判为不完整）" || bad "G6 rc=$rc"
grep -q "完整性无法判断" "$T/g6.out" && ok "G6 告警写明「无法判断」而非「不完整」" || bad "G6 文案不对"
grep -q "台式机闭包不完整" "$T/g6.out" && bad "G6 把通路问题误报成「不完整」" || ok "G6 没有把通路问题误报成不完整"


echo
echo "===== 夹具结果：$PASS 过 / $FAIL 失败 ====="
[ "$FAIL" = "0" ]
