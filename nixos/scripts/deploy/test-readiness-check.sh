#!/usr/bin/env bash
# test-readiness-check.sh —— readiness-check.sh 的只读夹具测试。
# 用本地 HTTP 替身覆盖：全 200、部分 404、缓存不可达、32 位哈希截取；
# 断言不调用 nix/nix-store（不触发构建）；桌面侧用 ssh 替身覆盖各项 PASS。
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
SCRIPT="$HERE/readiness-check.sh"
T=$(mktemp -d "${TMPDIR:-/tmp}/readiness-test.XXXXXX")

PASS=0; FAIL=0
ok()  { PASS=$((PASS + 1)); echo "ok $PASS - $1"; }
bad() { FAIL=$((FAIL + 1)); echo "FAIL $FAIL - $1"; }
HTTP_PID=""
cleanup() {
  [ -n "$HTTP_PID" ] && kill "$HTTP_PID" 2>/dev/null || true
  rm -rf "$T"
}
trap cleanup EXIT

command -v git >/dev/null || { echo "需要 git"; exit 2; }
command -v python3 >/dev/null || { echo "需要 python3"; exit 2; }
command -v curl >/dev/null || { echo "需要 curl"; exit 2; }

mkdir -p "$T/bin" "$T/http/cache"
cat > "$T/bin/nix" <<'SH'
#!/bin/sh
echo "nix $*" >> "${NIX_LOG:-/dev/null}"
if [ "${FIXTURE_EVAL:-0}" = 1 ] && [ "$1" = "derivation" ] && [ "$2" = "show" ]; then
  cat "$FIXTURE_EVAL_JSON"
  exit 0
fi
exit 99
SH
cat > "$T/bin/nix-store" <<'SH'
#!/bin/sh
echo "nix-store $*" >> "${NIX_LOG:-/dev/null}"
if [ "${FIXTURE_EVAL:-0}" = 1 ]; then
  case "$*" in
    *"-qR"*) echo "$FIXTURE_EVAL_RUNTIME"; exit 0 ;;
    *"--deriver"*) echo "$FIXTURE_EVAL_DRV"; exit 0 ;;
    *"--outputs"*) echo "$FIXTURE_EVAL_FOD"; exit 0 ;;
  esac
fi
exit 99
SH
chmod +x "$T/bin/nix" "$T/bin/nix-store"
export PATH="$T/bin:$PATH"
NIX_LOG="$T/nix-called.log"
: > "$NIX_LOG"
export NIX_LOG

free_port() {
  python3 - <<'PY'
import socket, sys
s = socket.socket()
s.bind(("127.0.0.1", 0))
print(s.getsockname()[1])
s.close()
PY
}
PORT=$(free_port)
printf 'StoreDir: /nix/store\n' > "$T/http/cache/nix-cache-info"
python3 -m http.server "$PORT" --bind 127.0.0.1 --directory "$T/http" > "$T/http.log" 2>&1 &
HTTP_PID=$!
for _ in $(seq 1 50); do
  [ "$(curl -sS -o /dev/null -w '%{http_code}' "http://127.0.0.1:$PORT/cache/nix-cache-info" 2>/dev/null || true)" = "200" ] && break
  sleep 0.1
done

make_release() { # $1=dir $2=cache-url
  local repo="$1" origin="$1-origin.git"
  rm -rf "$repo" "$origin"
  mkdir -p "$repo/nixos/modules"
  printf 'loongarch64\n' > "$repo/nixos/deploy-attr.txt"
  printf '{ nix.settings.extra-substituters = [ "%s" ]; }\n' "$2" > "$repo/nixos/modules/nix.nix"
  git -C "$repo" init -q
  git -C "$repo" checkout -q -b main
  git -C "$repo" config user.name test
  git -C "$repo" config user.email test@example.invalid
  git -C "$repo" add .
  git -C "$repo" commit -qm fixture
  git init -q --bare "$origin"
  git -C "$repo" remote add origin "$origin"
  git -C "$repo" push -q -u origin main
}

REPO="$T/release"
make_release "$REPO" "http://127.0.0.1:$PORT/cache"
H1=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
H2=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
H3=cccccccccccccccccccccccccccccccc
cat > "$T/paths" <<EOF
/nix/store/$H1-alpha
/nix/store/$H2-beta
/nix/store/$H3-gamma
EOF
printf 'StorePath: /nix/store/%s-alpha\n' "$H1" > "$T/http/cache/$H1.narinfo"
printf 'StorePath: /nix/store/%s-beta\n' "$H2" > "$T/http/cache/$H2.narinfo"
printf 'StorePath: /nix/store/%s-gamma\n' "$H3" > "$T/http/cache/$H3.narinfo"

echo "== 全 200（哈希必须只取 32 位） =="
: > "$NIX_LOG"
out=$(bash "$SCRIPT" --release-tree "$REPO" --paths-file "$T/paths" --jobs 4 2>&1); rc=$?
if [ $rc -eq 0 ] \
   && printf '%s' "$out" | grep -q 'PASS  发布树 HEAD == 远端 main' \
   && printf '%s' "$out" | grep -q '3/3 全部 200' \
   && printf '%s' "$out" | grep -q '总结：全部通过'; then
  ok "T1 全部 200：发布树对齐、3/3 全部 200、退出 0"
else bad "T1 rc=$rc out=$(printf '%s' "$out" | tail -5 | tr '\n' '|')"; fi
if [ ! -s "$NIX_LOG" ]; then
  ok "T1b 不调用 nix/nix-store（没有构建）"
else bad "T1b 调用了 nix/nix-store：$(cat "$NIX_LOG")"; fi

echo "== 部分 404 =="
rm -f "$T/http/cache/$H2.narinfo"
: > "$NIX_LOG"
out=$(bash "$SCRIPT" --release-tree "$REPO" --paths-file "$T/paths" --jobs 4 2>&1); rc=$?
if [ $rc -eq 1 ] \
   && printf '%s' "$out" | grep -q '缺失 1' \
   && printf '%s' "$out" | grep -q "/nix/store/$H2-beta" \
   && printf '%s' "$out" | grep -q '总结：未通过'; then
  ok "T2 部分 404：列出缺失路径并退出 1"
else bad "T2 rc=$rc out=$(printf '%s' "$out" | tail -6 | tr '\n' '|')"; fi

echo "== 缓存不可达 =="
CLOSED_PORT=$(free_port)
REPO_DOWN="$T/release-down"
make_release "$REPO_DOWN" "http://127.0.0.1:$CLOSED_PORT/cache"
out=$(bash "$SCRIPT" --release-tree "$REPO_DOWN" --paths-file "$T/paths" --jobs 4 2>&1); rc=$?
if [ $rc -eq 2 ] \
   && printf '%s' "$out" | grep -q '缓存不可达' \
   && printf '%s' "$out" | grep -q '总结：缓存不可达或查询失败'; then
  ok "T3 缓存不可达：退出 2 并说明无法判断"
else bad "T3 rc=$rc out=$(printf '%s' "$out" | tail -4 | tr '\n' '|')"; fi

echo "== 桌面侧（ssh 替身） =="
cat > "$T/bin/ssh" <<'SH'
#!/bin/sh
case "$*" in
  *"readlink -f /run/current-system"*)
    echo "CUR=/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-nixos-system-test"
    echo "GEN=/nix/var/nix/profiles/system-62-link" ;;
  *"mimeapps.list"*)
    # MIME_MODE（由各用例设置）：sys = 系统级指向 Chromium；user = 用户级指向 Chromium
    case "${MIME_MODE:-}" in
      sys)  echo "/etc/xdg/mimeapps.list:3:x-scheme-handler/http=chromium.desktop" ;;
      user) echo "/home/someone/.config/mimeapps.list:5:x-scheme-handler/http=chromium.desktop" ;;
      *)    echo "/etc/xdg/mimeapps.list:3:x-scheme-handler/http=firefox.desktop" ;;
    esac ;;
  *"df -Pk /nix 2>/dev/null"*)
    # 模拟 /nix 在根文件系统上（挂载点列是 /），脚本不应按挂载点名字匹配
    echo "Filesystem 1024-blocks Used Available Capacity Mounted on"
    echo "/dev/test 1099511627776 1000 1048576000 1% /" ;;
  *"df -Pk /boot 2>/dev/null"*)
    echo "Filesystem 1024-blocks Used Available Capacity Mounted on"
    echo "/dev/boot 1048576 100 1048476 1% /boot" ;;
  *"systemctl --failed"*)
    : ;;
  *) exit 1 ;;
esac
SH
chmod +x "$T/bin/ssh"
printf 'StorePath: /nix/store/%s-beta\n' "$H2" > "$T/http/cache/$H2.narinfo"
out=$(PATH="$T/bin:$PATH" bash "$SCRIPT" --release-tree "$REPO" --paths-file "$T/paths" --jobs 4 --desktop-host testhost 2>&1); rc=$?
if [ $rc -eq 0 ] \
   && printf '%s' "$out" | grep -q 'PASS  台式机当前代次' \
   && printf '%s' "$out" | grep -q 'PASS  默认浏览器配置' \
   && printf '%s' "$out" | grep -q 'PASS  磁盘余量' \
   && printf '%s' "$out" | grep -q 'PASS  台式机失败单元数：0' \
   && printf '%s' "$out" | grep -q '总结：全部通过'; then
  ok "T4 桌面侧：代次/默认浏览器/磁盘/失败单元全部 PASS"
else bad "T4 rc=$rc out=$(printf '%s' "$out" | grep -E '台式机|浏览器|磁盘|FAIL' | tr '\n' '|')"; fi

echo "== 桌面侧：默认浏览器指向 Chromium 的两种情形 =="
out=$(MIME_MODE=user PATH="$T/bin:$PATH" bash "$SCRIPT" --release-tree "$REPO" --paths-file "$T/paths" --jobs 4 --desktop-host testhost 2>&1); rc=$?
if [ $rc -eq 0 ] \
   && printf '%s' "$out" | grep -q 'PASS  默认浏览器配置未动' \
   && printf '%s' "$out" | grep -q 'INFO  默认浏览器（用户级）指向 Chromium' \
   && printf '%s' "$out" | grep -q '总结：全部通过'; then
  ok "T4b 用户级 mimeapps 指向 Chromium：只提示（INFO），不判失败"
else bad "T4b rc=$rc out=$(printf '%s' "$out" | grep -E '浏览器|总结' | tr '\n' '|')"; fi
out=$(MIME_MODE=sys PATH="$T/bin:$PATH" bash "$SCRIPT" --release-tree "$REPO" --paths-file "$T/paths" --jobs 4 --desktop-host testhost 2>&1); rc=$?
if [ $rc -eq 1 ] \
   && printf '%s' "$out" | grep -q 'FAIL  默认浏览器配置：系统级 mimeapps' \
   && printf '%s' "$out" | grep -q '总结：未通过'; then
  ok "T4c 系统级 mimeapps 指向 Chromium：判失败（退出 1）"
else bad "T4c rc=$rc out=$(printf '%s' "$out" | grep -E '浏览器|总结' | tr '\n' '|')"; fi

echo "== T5 求值输入缺失 → FAIL；补发后 PASS =="
H4=dddddddddddddddddddddddddddddddd
mkdir -p "$T/fake-store/$H4-source"
: > "$T/fake-store/$H1-top.drv"; : > "$T/fake-store/$H2-fod.drv"
printf '{"%s/%s-top.drv":{"env":{},"outputs":{},"inputDrvs":{"%s/%s-fod.drv":{"outputs":["out"]}}},"%s/%s-fod.drv":{"env":{"outputHash":"sha256-fixture"},"outputs":{"out":{"path":"%s/%s-source"}}}}\n' \
  "$T/fake-store" "$H1" "$T/fake-store" "$H2" "$T/fake-store" "$H3" "$T/fake-store" "$H4" > "$T/eval.json"
EVAL_TOP="$T/fake-store/$H1-top"
EVAL_ENV="PATH=$T/bin:$PATH FIXTURE_EVAL=1 FIXTURE_EVAL_TOP=$EVAL_TOP \
FIXTURE_EVAL_RUNTIME=$T/fake-store/$H2-alpha FIXTURE_EVAL_DRV=$T/fake-store/$H1-top.drv \
FIXTURE_EVAL_FOD=$T/fake-store/$H4-source FIXTURE_EVAL_JSON=$T/eval.json \
READINESS_STORE_PREFIX=$T/fake-store NIX_LOG=$NIX_LOG"
rm -f "$T/http/cache/$H4.narinfo"
out=$(env $EVAL_ENV bash "$SCRIPT" --release-tree "$REPO" --eval-inputs-only --toplevel "$EVAL_TOP" 2>&1); rc=$?
if [ $rc -eq 1 ] \
   && printf '%s' "$out" | grep -q '求值输入缺失' \
   && printf '%s' "$out" | grep -q "$T/fake-store/$H4-source" \
   && printf '%s' "$out" | grep -q '总结：未通过'; then
  ok "T5a 运行时闭包齐全但求值输入缺失：求值输入检查 FAIL 并列出路径"
else bad "T5a rc=$rc out=$(printf '%s' "$out" | grep -E '求值输入|总结' | tr '\n' '|')"; fi
printf 'StorePath: %s/%s-source\n' "$T/fake-store" "$H4" > "$T/http/cache/$H4.narinfo"
out=$(env $EVAL_ENV bash "$SCRIPT" --release-tree "$REPO" --eval-inputs-only --toplevel "$EVAL_TOP" 2>&1); rc=$?
if [ $rc -eq 0 ] \
   && printf '%s' "$out" | grep -q '求值输入在缓存：1/1 全部 200' \
   && printf '%s' "$out" | grep -q '总结：全部通过'; then
  ok "T5b 补发求值输入后：求值输入检查 PASS"
else bad "T5b rc=$rc out=$(printf '%s' "$out" | grep -E '求值输入|总结' | tr '\n' '|')"; fi

rm -f "$T/http/cache/$H4.narinfo"
out=$(env $EVAL_ENV bash "$SCRIPT" --release-tree "$REPO" --toplevel "$EVAL_TOP" --jobs 4 2>&1); rc=$?
if [ $rc -eq 1 ] \
   && printf '%s' "$out" | grep -q '全闭包核对：1/1 全部 200' \
   && printf '%s' "$out" | grep -q '求值输入缺失' \
   && printf '%s' "$out" | grep -q '总结：未通过'; then
  ok "T5c 正常巡检：运行时闭包齐全（1/1 200），但求值输入缺失 → FAIL"
else bad "T5c rc=$rc out=$(printf '%s' "$out" | grep -E '全闭包|求值输入|总结' | tr '\n' '|')"; fi
printf 'StorePath: %s/%s-source\n' "$T/fake-store" "$H4" > "$T/http/cache/$H4.narinfo"
out=$(env $EVAL_ENV bash "$SCRIPT" --release-tree "$REPO" --toplevel "$EVAL_TOP" --jobs 4 2>&1); rc=$?
if [ $rc -eq 0 ] \
   && printf '%s' "$out" | grep -q '求值输入在缓存：1/1 全部 200' \
   && printf '%s' "$out" | grep -q '总结：全部通过'; then
  ok "T5d 补发求值输入后：正常巡检 PASS"
else bad "T5d rc=$rc out=$(printf '%s' "$out" | grep -E '求值输入|总结' | tr '\n' '|')"; fi

echo
echo "通过 $PASS 项，失败 $FAIL 项"
[ "$FAIL" -eq 0 ]
