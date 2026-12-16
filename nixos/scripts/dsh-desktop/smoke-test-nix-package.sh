#!/usr/bin/env bash
# Nix 包级冒烟 —— 直接运行 nix 构建出来的 deepseek-harness-desktop（不走 FHS 环境、不用手工产物），
# 在无头 Xvfb 里确认：壳能起 → 找到随包内核与捆绑 pnpm → 不联网 → 进主界面 →
# 「设置 → 模型」右栏有活内容（client-ui-* 客户端插件层可解析）。
# 用法：OUT=<包的商店路径> bash dsh82-pkg-smoke.sh
# 非 root 冒烟可设 SMOKE_DIR（默认 /root/dsh82-pkg-smoke）；结束时按该目录路径精确清理
# 相关进程（只杀命令行含该路径的进程），不会误伤其它目录的同类冒烟。
# 可选（测试实例不占用用户正在用的内核路径/端口）：
#   SEED_BACKUP=<换包前备份根>   从 .dsh、profiles、local-share/dsh-tauri、config/DSH Tauri 取副本，
#                                保留旧 profile 链接、旧依赖映射和旧 Electron 缓存做首次启动回归。
#   SEED_HOME=<整理好的 HOME 副本> 直接把该目录复制成临时 HOME，再删掉旧日志/.harness.pid。
#   STALE_DSH=<已存在的旧 dsh 根> [STALE_PNPM=<旧 pnpm>] 启动前写入旧依赖映射，验证启动包装会自愈。
#   STORE_TEMPLATE=<.store.dat 模板> 全新 HOME 也放入该设置文件（配合 SMOKE_PORT 用隔离端口）。
#   SMOKE_PORT=<端口>           副本已有 .store.dat 时改 manual_port/port，优先用隔离端口。
# 除页面断言外还直接断言：内核进程实际 bin.js 入口在当前包 resources/dsh 下、`dsh --version` 等于
# 随包内核版本、dependencies.json 的 dsh/pnpm 已改回当前包；frontdesk 日志没有 rankByName 报错，
# 没有 renderer patch 缺失/ERROR 行；设置容器必须带 dsh-tauri-ui 的 `data-slot-sidebar` 标记和
# 「返回应用」桌面文案（不是官方回退对话框），模型页内实际完成「添加 → 保存 → 列表 → 编辑」。
set -u
OUT="${OUT:?需要 OUT=<deepseek-harness-desktop 的商店路径>}"
OUT_REAL="$(readlink -f "$OUT" 2>/dev/null || printf '%s' "$OUT")"
NEW_DSH="$OUT_REAL/lib/DSH Tauri/resources/dsh"
NEW_PNPM="$OUT_REAL/lib/DSH Tauri/resources/pnpm"
S="${SMOKE_DIR:-/root/dsh82-pkg-smoke}"
XVFB="$(ls -d /nix/store/*-xorg-server-*/bin/Xvfb 2>/dev/null | head -1)"
[ -x "$XVFB" ] || XVFB="$(command -v Xvfb || true)"
[ -n "$XVFB" ] || { echo "找不到 Xvfb"; exit 97; }
rm -rf "$S"; mkdir -p "$S/home" "$S/run" "$S/fb"; chmod 700 "$S/run"

# 可选：换包前数据副本。只读备份，复制到临时 HOME；不改用户真实目录。
if [ -n "${SEED_BACKUP:-}" ] && [ -n "${SEED_HOME:-}" ]; then
  echo "SEED_BACKUP 与 SEED_HOME 只能给一个" >&2
  exit 96
fi
if [ -n "${SEED_BACKUP:-}" ]; then
  [ -d "$SEED_BACKUP" ] || { echo "SEED_BACKUP 不存在: $SEED_BACKUP" >&2; exit 96; }
  mkdir -p "$S/home/.dsh" "$S/home/.local/share" "$S/home/.config"
  cp -a "$SEED_BACKUP/.dsh/." "$S/home/.dsh/"
  if [ -d "$SEED_BACKUP/profiles" ]; then
    mkdir -p "$S/home/.dsh/profiles"
    cp -a "$SEED_BACKUP/profiles/." "$S/home/.dsh/profiles/"
  fi
  if [ -d "$SEED_BACKUP/local-share/dsh-tauri" ]; then
    cp -a "$SEED_BACKUP/local-share/dsh-tauri" "$S/home/.local/share/dsh-tauri"
  fi
  if [ -d "$SEED_BACKUP/config/DSH Tauri" ]; then
    cp -a "$SEED_BACKUP/config/DSH Tauri" "$S/home/.config/DSH Tauri"
  fi
  if [ -d "$SEED_BACKUP/dsh-tauri" ]; then
    mkdir -p "$S/home/.config/dsh-tauri"
    cp -a "$SEED_BACKUP/dsh-tauri/." "$S/home/.config/dsh-tauri/"
  fi
  # 备份里的旧 profile 链接是相对真实 HOME 写的；复制到临时 HOME 后改成绝对路径才能解析到旧包。
  for l in "$S/home/.dsh/profiles/desktop/node_modules"/*; do
    [ -L "$l" ] || continue
    tgt="$(readlink "$l")"
    case "$tgt" in
      ../../../../../../nix/store/*) ln -sfn "/${tgt#../../../../../../}" "$l" ;;
    esac
  done
elif [ -n "${SEED_HOME:-}" ]; then
  [ -d "$SEED_HOME" ] || { echo "SEED_HOME 不存在: $SEED_HOME" >&2; exit 96; }
  cp -a "$SEED_HOME"/. "$S/home"/
fi

# 换包前数据里自带的旧日志和 PID 文件会干扰“只看本次启动”的断言；缓存、profile 链接和依赖映射保留。
rm -f "$S/home/.dsh/profiles/desktop/.harness.pid"
rm -rf "$S/home/.local/share/dsh-tauri/logs"

# 可选：全新 HOME 也放一份 .store.dat 模板（例如从已有副本取），配合 SMOKE_PORT 使用隔离端口。
if [ -n "${STORE_TEMPLATE:-}" ] && [ ! -f "$S/home/.local/share/dsh-tauri/.store.dat" ]; then
  [ -f "$STORE_TEMPLATE" ] || { echo "STORE_TEMPLATE 不存在: $STORE_TEMPLATE" >&2; exit 96; }
  mkdir -p "$S/home/.local/share/dsh-tauri"
  cp -p "$STORE_TEMPLATE" "$S/home/.local/share/dsh-tauri/.store.dat"
fi

# 可选：在启动前写一个已知存在的旧依赖映射，专门验证启动包装有没有在宿主之前改回本包。
if [ -n "${STALE_DSH:-}" ]; then
  [ -e "$STALE_DSH" ] || { echo "STALE_DSH 不存在: $STALE_DSH" >&2; exit 96; }
  mkdir -p "$S/home/.local/share/dsh-tauri"
  if ! DEPS_FILE="$S/home/.local/share/dsh-tauri/dependencies.json" STALE_DSH="$STALE_DSH" STALE_PNPM="${STALE_PNPM:-}" node --input-type=module <<'NODE'
import fs from 'node:fs';
const file = process.env.DEPS_FILE;
let j = { node: null };
try {
  const parsed = JSON.parse(fs.readFileSync(file, 'utf8'));
  if (parsed && typeof parsed === 'object' && !Array.isArray(parsed)) j = parsed;
} catch {}
j.dsh = process.env.STALE_DSH;
if (process.env.STALE_PNPM) j.pnpm = process.env.STALE_PNPM;
fs.writeFileSync(file, JSON.stringify(j, null, 2) + '\n');
NODE
  then
    echo "无法写入旧依赖映射" >&2
    exit 96
  fi
fi

# 可选：只对已有 .store.dat 的副本设置隔离端口（全新 HOME 由测试环境自己的空闲端口决定）。
if [ -n "${SMOKE_PORT:-}" ] && [ -f "$S/home/.local/share/dsh-tauri/.store.dat" ]; then
  if ! STORE_FILE="$S/home/.local/share/dsh-tauri/.store.dat" SMOKE_PORT="$SMOKE_PORT" node --input-type=module <<'NODE'
import fs from 'node:fs';
const j = JSON.parse(fs.readFileSync(process.env.STORE_FILE, 'utf8'));
if (!j.setting) j.setting = {};
j.setting.port = Number(process.env.SMOKE_PORT);
j.setting.manual_port = Number(process.env.SMOKE_PORT);
fs.writeFileSync(process.env.STORE_FILE, JSON.stringify(j, null, 2) + '\n');
NODE
  then
    echo "无法用 SMOKE_PORT 改写 .store.dat" >&2
    exit 96
  fi
fi

# 旧映射若指向商店里的旧内核，先在副本上验证本包确实带有能改写它的启动辅助脚本；
# 没有辅助脚本就拒绝启动，避免测试实例改用商店旧路径（其它实例可能正在用）。
seed_deps="$S/home/.local/share/dsh-tauri/dependencies.json"
INITIAL_DEPS_KEYS=0
if [ -f "$seed_deps" ]; then
  seed_dsh="$(node -e 'const fs=require("node:fs"); let j={}; try{j=JSON.parse(fs.readFileSync(process.argv[1],"utf8"))}catch{}; console.log(typeof j.dsh==="string"?j.dsh:"")' "$seed_deps")"
  seed_pnpm="$(node -e 'const fs=require("node:fs"); let j={}; try{j=JSON.parse(fs.readFileSync(process.argv[1],"utf8"))}catch{}; console.log(typeof j.pnpm==="string"?j.pnpm:"")' "$seed_deps")"
  if [ "$seed_dsh" != "$NEW_DSH" ] || [ "$seed_pnpm" != "$NEW_PNPM" ]; then
    case "$seed_dsh" in
      /nix/store/*)
        if [ ! -x "$OUT/bin/.dsh-fixdeps" ] || ! grep -qF '.dsh-fixdeps' "$OUT/bin/deepseek-harness-desktop" 2>/dev/null; then
          echo "ABORT: 旧映射指向商店路径，但当前包没有启动包装改写；拒绝启动" >&2
          exit 96
        fi
        PF="$S/helper-preflight"
        rm -rf "$PF"
        mkdir -p "$PF/dsh-tauri"
        cp -p "$seed_deps" "$PF/dsh-tauri/dependencies.json"
        HOME="$S/preflight-home" XDG_DATA_HOME="$PF" "$OUT/bin/.dsh-fixdeps" >"$PF/out.log" 2>"$PF/err.log"
        pf_dsh="$(node -e 'const fs=require("node:fs"); let j={}; try{j=JSON.parse(fs.readFileSync(process.argv[1],"utf8"))}catch{}; console.log(typeof j.dsh==="string"?j.dsh:"")' "$PF/dsh-tauri/dependencies.json")"
        pf_pnpm="$(node -e 'const fs=require("node:fs"); let j={}; try{j=JSON.parse(fs.readFileSync(process.argv[1],"utf8"))}catch{}; console.log(typeof j.pnpm==="string"?j.pnpm:"")' "$PF/dsh-tauri/dependencies.json")"
        if [ "$pf_dsh" != "$NEW_DSH" ] || [ "$pf_pnpm" != "$NEW_PNPM" ]; then
          echo "ABORT: 启动辅助脚本没能改写旧映射；拒绝启动" >&2
          cat "$PF/err.log" >&2
          exit 96
        fi
        ;;
    esac
  fi
  if node -e 'const fs=require("node:fs"); let j={}; try{j=JSON.parse(fs.readFileSync(process.argv[1],"utf8"))}catch{}; console.log(j && typeof j==="object" && !Array.isArray(j) && Object.prototype.hasOwnProperty.call(j,"dsh") && Object.prototype.hasOwnProperty.call(j,"pnpm") ? "1" : "0")' "$seed_deps" | grep -q '^1$'; then
    INITIAL_DEPS_KEYS=1
  fi
fi

: > "$S/app.log"
"$XVFB" :98 -screen 0 1600x1000x24 -fbdir "$S/fb" > "$S/xvfb.log" 2>&1 &
XVFB_PID=$!
sleep 2
export DISPLAY=:98 HOME="$S/home" XDG_RUNTIME_DIR="$S/run"
# root 跑 Electron 必须关沙箱；普通用户不需要。顺带开远程调试端口用来读页面、点按钮。
export TAURI_RUNTIME_ELECTRON_ARGS="--no-sandbox --remote-debugging-port=9223"
export CDP_PORT=9223
# 显卡栈由系统会话提供；无头环境里把系统的 OpenGL 驱动目录也放进搜索路径（真机 GNOME 会话里本来就有）
export LD_LIBRARY_PATH="/run/opengl-driver/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
{
  echo "=== 包内容"
  ls "$OUT/bin" "$OUT/lib/DSH Tauri" "$OUT/lib/DSH Tauri/resources" | head -20
  ls "$OUT/lib/DSH Tauri/resources/dsh/node_modules/@deepseek-ai/" | head -3
  ls -la "$OUT/lib/DSH Tauri/resources/node_modules/@tailwindcss/oxide/"*.node
  echo "=== 依赖的商店外路径（应为空）"
  ldd "$OUT/bin/deepseek-harness-desktop" | grep -i "not found" || echo "(宿主：无缺失)"
  ldd "$OUT/lib/DSH Tauri/runtime/linux-loong64/DSH Tauri" | grep -i "not found" || echo "(Electron：无缺失)"
  echo "=== launch $(date '+%T')"
} > "$S/procs.txt" 2>&1
setsid dbus-run-session -- "$OUT/bin/deepseek-harness-desktop" > "$S/app.log" 2>&1 &
APP_PID=$!
sleep "${SMOKE_SECONDS:-150}"
# 抓内核进程的完整参数：ps 默认会截断，读 /proc 才能拿到实际 bin.js 入口所属的包。
: > "$S/kernel-cmdline.txt"
for i in $(seq 1 90); do
  for pp in $(pgrep -f "DSH Tauri" 2>/dev/null); do
    if tr '\0' ' ' < "/proc/$pp/cmdline" 2>/dev/null | grep -qF -- "$S" && tr '\0' ' ' < "/proc/$pp/cmdline" 2>/dev/null | grep -q 'bin.js'; then
      tr '\0' '\n' < "/proc/$pp/cmdline" > "$S/kernel-cmdline.txt"
    fi
  done
  grep -q 'node_modules/@deepseek-ai/dsh/lib/bin.js' "$S/kernel-cmdline.txt" 2>/dev/null && break
  sleep 1
done
cp -f "$S/fb/Xvfb_screen0" "$S/screen-end.xwd" 2>/dev/null
{
  echo "=== $(date '+%T') 进程"
  ps -eo pid,ppid,etimes,rss,args | grep -E "deepseek-harness|DSH Tauri" | grep -v grep | cut -c1-200
  echo "=== 内核进程完整参数（bin.js 路径）"
  cat "$S/kernel-cmdline.txt"
  echo "=== 日志关键行"
  grep -E "launching|created window|dependency mapping|dsh-fixdeps|installed|Harness process|dsh web|fatal|startup failed|CORE_|panic" "$S/app.log" | cut -c1-220 | head -20
} >> "$S/procs.txt" 2>&1

# 直接断言依赖映射、内核入口和版本（不能只看设置页有没有文字）。
DEPS_FILE="$S/home/.local/share/dsh-tauri/dependencies.json"
EXPECT_ENTRY="$NEW_DSH/node_modules/@deepseek-ai/dsh/lib/bin.js"
EXPECT_VERSION="$(node -e 'console.log(require(process.argv[1]).version)' "$NEW_DSH/node_modules/@deepseek-ai/dsh/package.json" 2>/dev/null || true)"
KERNEL_ENTRY="$(grep -E 'node_modules/@deepseek-ai/dsh/lib/bin\.js$' "$S/kernel-cmdline.txt" 2>/dev/null | head -n 1)"
VERSION_HOME="$S/version-home"
mkdir -p "$VERSION_HOME"
VERSION_OUT=""
if [ -n "$KERNEL_ENTRY" ]; then
  VERSION_OUT="$(HOME="$VERSION_HOME" XDG_DATA_HOME="$VERSION_HOME/.local/share" XDG_CONFIG_HOME="$VERSION_HOME/.config" ELECTRON_RUN_AS_NODE=1 nice -n 19 "$OUT_REAL/lib/DSH Tauri/runtime/linux-loong64/DSH Tauri" "$KERNEL_ENTRY" --version 2>"$S/version.err" | sed -n '1p')"
fi
DEPS_RC=1
if [ "$INITIAL_DEPS_KEYS" -eq 0 ]; then
  DEPS_RC=0
  {
    echo "启动前没有 dsh/pnpm 键，跳过回写断言（宿主首次启动可能写入 null）"
    [ -f "$DEPS_FILE" ] && cat "$DEPS_FILE"
  } > "$S/deps.json"
elif [ -f "$DEPS_FILE" ]; then
  if DEPS_FILE="$DEPS_FILE" NEW_DSH="$NEW_DSH" NEW_PNPM="$NEW_PNPM" node --input-type=module > "$S/deps.json" 2>"$S/deps.err" <<'NODE'
import fs from 'node:fs';
const file = process.env.DEPS_FILE;
const wantDsh = process.env.NEW_DSH;
const wantPnpm = process.env.NEW_PNPM;
let j = null;
try { j = JSON.parse(fs.readFileSync(file, 'utf8')); } catch {}
const ok = !!j && j.dsh === wantDsh && j.pnpm === wantPnpm;
console.log(JSON.stringify({
  ok, file, found: !!j,
  dsh: j?.dsh ?? null, pnpm: j?.pnpm ?? null, node: j?.node ?? null,
  expectedDsh: wantDsh, expectedPnpm: wantPnpm,
}, null, 2));
process.exit(ok ? 0 : 1);
NODE
  then
    DEPS_RC=0
  else
    DEPS_RC=$?
  fi
else
  echo "缺少 $DEPS_FILE" > "$S/deps.json"
fi
if KERNEL_ENTRY="$KERNEL_ENTRY" EXPECT_ENTRY="$EXPECT_ENTRY" VERSION_OUT="$VERSION_OUT" EXPECT_VERSION="$EXPECT_VERSION" node --input-type=module > "$S/kernel.json" 2>"$S/kernel.err" <<'NODE'
const { KERNEL_ENTRY, EXPECT_ENTRY, VERSION_OUT, EXPECT_VERSION } = process.env;
const ok = !!KERNEL_ENTRY && KERNEL_ENTRY === EXPECT_ENTRY && !!VERSION_OUT && VERSION_OUT === EXPECT_VERSION;
console.log(JSON.stringify({
  ok, kernelEntry: KERNEL_ENTRY || null, expectedEntry: EXPECT_ENTRY,
  version: VERSION_OUT || null, expectedVersion: EXPECT_VERSION || null,
}, null, 2));
process.exit(ok ? 0 : 1);
NODE
then
  KERNEL_RC=0
else
  KERNEL_RC=$?
fi
echo "=== kernel-entry assertion rc=$KERNEL_RC"
cat "$S/kernel.json"
echo "=== deps assertion rc=$DEPS_RC"
cat "$S/deps.json"

# 桌面模型页回归断言。测试实例可以点按钮完成首次启动/进设置，
# 但只读页面状态，不写任何应用配置；页面断言失败时脚本以非 0 退出。
export FRONTDESK_LOG="$S/home/.local/share/dsh-tauri/logs/desktop.frontdesk.log"
node --input-type=module <<'NODE' > "$S/model-page.json" 2>&1
import http from 'node:http';
import fs from 'node:fs';
const port = Number(process.env.CDP_PORT || 9223);
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const targets = await new Promise((res, rej) => http.get(`http://127.0.0.1:${port}/json/list`, (r) => {
  let b = '';
  r.on('data', (d) => { b += d; });
  r.on('end', () => { try { res(JSON.parse(b)); } catch (e) { rej(e); } });
}).on('error', rej));
const page = targets.find((t) => t.type === 'page');
if (!page) throw new Error('没有 CDP page target');
const ws = new WebSocket(page.webSocketDebuggerUrl);
let seq = 0;
const pending = new Map();
ws.addEventListener('message', (ev) => {
  const m = JSON.parse(ev.data);
  if (m.id && pending.has(m.id)) {
    const p = pending.get(m.id); pending.delete(m.id);
    m.error ? p.reject(new Error(JSON.stringify(m.error))) : p.resolve(m.result);
  }
});
await new Promise((resolve, reject) => { ws.addEventListener('open', resolve); ws.addEventListener('error', reject); });
const send = (method, params = {}) => new Promise((resolve, reject) => {
  const id = ++seq; pending.set(id, { resolve, reject });
  ws.send(JSON.stringify({ id, method, params }));
});
const ev = async (expression) => {
  const r = await send('Runtime.evaluate', { expression, returnByValue: true, awaitPromise: true });
  if (r.exceptionDetails) throw new Error(r.exceptionDetails.text || 'evaluate failed');
  return r.result?.value;
};
await send('Runtime.enable');
const labelExpr = (label) => `(${JSON.stringify(label)})`;
const deepButtons = `(() => { const out = []; const walk = (root) => { root.querySelectorAll('*').forEach((e) => { if (e.shadowRoot) walk(e.shadowRoot); }); root.querySelectorAll('button,[role=button]').forEach((e) => out.push(e)); }; walk(document); return out; })()`;
const has = (label) => ev(`(() => (${deepButtons}).some((e) => (e.innerText || '').trim() === ${labelExpr(label)} || (e.getAttribute && e.getAttribute('aria-label')) === ${labelExpr(label)}))()`);
async function click(label, timeout = 8000) {
  const end = Date.now() + timeout;
  while (Date.now() < end) {
    if (await has(label)) {
      await ev(`(() => { const e = (${deepButtons}).find((x) => (x.innerText || '').trim() === ${labelExpr(label)} || (x.getAttribute && x.getAttribute('aria-label')) === ${labelExpr(label)}); e.click(); return true; })()`);
      await sleep(800);
      return true;
    }
    await sleep(500);
  }
  return false;
}
async function waitFor(labels, timeout = 60000) {
  const end = Date.now() + timeout;
  while (Date.now() < end) {
    for (const label of labels) if (await has(label)) return label;
    await sleep(500);
  }
  return null;
}
// 桌面壳的界面在开放 shadow root（[data-dsh-shell-host]）里，普通 document 查询看不到。
// 等界面真正出现（内核可能刚随宿主启动，光看 shadow 里有 <style> 不算数）。
for (let i = 0; i < 90; i++) {
  if (await has('跳过') || await has('继续') || await has('选择工作区') || await has('新建会话')) break;
  await sleep(1000);
}
// 首次启动：预览说明 → 工作区 → 假 API Key（本地即存，不联网校验）→ 账号菜单 → 设置。
await click('跳过', 5000);
// 跳过推荐插件后，壳要接上随包内核的页面（网址从 tauri:// 切到 127.0.0.1）；等它真正进主界面。
await waitFor(['继续', '选择工作区', '新建会话'], 60000);
await click('继续', 20000);
if (await has('选择工作区')) {
  await click('选择工作区');
  await click('主目录', 5000);
  await click('打开', 5000);
}
if (await has('继续')) await click('继续', 3000);
if (await has('添加 API Key')) {
  await click('添加 API Key');
  await ev(`(() => { const i = [...document.querySelectorAll('input')].find((x) => x.type === 'password'); if (!i) return false; const set = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set; set.call(i, 'sk-smoke-test'); i.dispatchEvent(new Event('input', { bubbles: true })); return true; })()`);
  await click('保存并继续', 8000);
}
if (await has('账号菜单')) await click('账号菜单', 5000);
if (await has('设置')) await click('设置', 8000);
if (!(await ev(`(() => { const all = (sel) => { const out = []; const walk = (root) => { root.querySelectorAll(sel).forEach((e) => out.push(e)); root.querySelectorAll('*').forEach((e) => { if (e.shadowRoot) walk(e.shadowRoot); }); }; walk(document); return out; }; return !!(all('[data-shortcut-modal="settings"]')[0] || all('[role=dialog]').find((d) => (d.innerText || '').includes('通用设置'))); })()`))) {
  await click('设置', 5000);
}
if (await has('模型')) await click('模型', 5000);
const result = await ev(`(() => {
  const T = (s) => String(s ?? '').replace(/\\s+/g, ' ').trim();
  const all = (sel) => { const out = []; const walk = (root) => { root.querySelectorAll(sel).forEach((e) => out.push(e)); root.querySelectorAll('*').forEach((e) => { if (e.shadowRoot) walk(e.shadowRoot); }); }; walk(document); return out; };
  const dialog = all('[data-shortcut-modal="settings"]')[0] || all('[role=dialog]').find((d) => T(d.innerText).includes('通用设置'));
  const sidebar = all('[data-slot-sidebar="dsh-tauri-ui"]')[0] || null;
  const slotErrors = all('[data-slot-error]').map((e) => e.getAttribute('data-slot-error'));
  const text = dialog ? T(dialog.innerText) : '';
  const hasModelText = text.includes('添加模型提供商');
  return {
    href: location.href,
    settingsFound: !!dialog,
    desktopSidebarFound: !!sidebar,
    desktopReturnToApp: text.includes('返回应用'),
    dataSlotErrors: slotErrors,
    hasModelText,
    dialogText: text.slice(0, 1200),
  };
})()`);
// 全新 HOME 首次进入设置时，宿主可能已经展开了一个内联的提供商表单；先取消它，
// 再通过「添加模型提供商」打开统一的添加表单，避免保存按钮点到旧表单。
if (result.dialogText.includes('取消') && result.dialogText.includes('保存')) {
  await click('取消', 3000);
  await sleep(600);
}
const FAKE_KEY = 'sk-smoke-test-provider';
const homeDir = process.env.HOME || '';
const credentialsPath = `${homeDir}/.dsh/.credentials.yaml`;
const profilePatchPath = `${homeDir}/.dsh/profiles/desktop/cordis.patch.yml`;
let credentialsBefore = '';
try { credentialsBefore = fs.readFileSync(credentialsPath, 'utf8'); } catch {}
let profileBefore = '';
try { profileBefore = fs.readFileSync(profilePatchPath, 'utf8'); } catch {}
const profileBeforeHasOpenai = /(^|\n)\s*openai:\s*(\n|$)/.test(profileBefore);

// 用户要的是「能新增配置」：选一个内置提供商（openai）填假密钥保存，再打开编辑确认。
const addClicked = await click('添加模型提供商', 10000);
await sleep(900);
const addFields = await ev(`(() => {
  const all = (sel) => { const out = []; const walk = (root) => { root.querySelectorAll(sel).forEach((e) => out.push(e)); root.querySelectorAll('*').forEach((e) => { if (e.shadowRoot) walk(e.shadowRoot); }); }; walk(document); return out; };
  const sel = all('select').find((e) => e.getAttribute('aria-label') === '提供商');
  let selectSet = false;
  if (sel) {
    const set = Object.getOwnPropertyDescriptor(HTMLSelectElement.prototype, 'value').set;
    set.call(sel, 'openai');
    sel.dispatchEvent(new Event('input', { bubbles: true }));
    sel.dispatchEvent(new Event('change', { bubbles: true }));
    selectSet = sel.value === 'openai';
  }
  const key = all('input').find((e) => e.getAttribute('aria-label') === 'API 密钥');
  let keySet = false;
  if (key) {
    const set = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set;
    set.call(key, ${JSON.stringify(FAKE_KEY)});
    key.dispatchEvent(new Event('input', { bubbles: true }));
    key.dispatchEvent(new Event('change', { bubbles: true }));
    keySet = key.value.length > 0;
  }
  return { selectFound: !!sel, selectSet, keyFound: !!key, keySet };
})()`);
await sleep(400);
const saveClicked = await click('保存', 8000);
await sleep(2000);
const afterSave = await ev(`(() => {
  const T = (s) => String(s ?? '').replace(/\\s+/g, ' ').trim();
  const buttons = ${deepButtons};
  const openaiEdit = buttons.find((e) => /openai/i.test((e.getAttribute && e.getAttribute('aria-label')) || '') && /编辑/.test((e.getAttribute && e.getAttribute('aria-label')) || ''));
  const dialog = [...document.querySelectorAll('[data-shortcut-modal="settings"]')][0] || [...document.querySelectorAll('[role=dialog]')].find((d) => T(d.innerText).includes('通用设置'));
  return {
    openaiEditLabel: openaiEdit ? (openaiEdit.getAttribute('aria-label') || T(openaiEdit.innerText)) : null,
    dialogText: dialog ? T(dialog.innerText).slice(0, 1200) : '',
  };
})()`);
let editClicked = null;
if (afterSave.openaiEditLabel) {
  editClicked = await ev(`(() => {
    const buttons = ${deepButtons};
    const e = buttons.find((x) => /openai/i.test((x.getAttribute && x.getAttribute('aria-label')) || '') && /编辑/.test((x.getAttribute && x.getAttribute('aria-label')) || ''));
    if (!e) return null;
    const label = e.getAttribute('aria-label') || '';
    e.click();
    return label;
  })()`);
  await sleep(1000);
}
const editForm = await ev(`(() => {
  const T = (s) => String(s ?? '').replace(/\\s+/g, ' ').trim();
  const all = (sel) => { const out = []; const walk = (root) => { root.querySelectorAll(sel).forEach((e) => out.push(e)); root.querySelectorAll('*').forEach((e) => { if (e.shadowRoot) walk(e.shadowRoot); }); }; walk(document); return out; };
  const key = all('input').find((e) => e.getAttribute('aria-label') === 'API 密钥');
  const dialogs = all('[role=dialog],[data-shortcut-modal]').map((d) => T(d.innerText).slice(0, 1200));
  return {
    configuredKeyField: !!(key && /已配置/.test(key.getAttribute('placeholder') || '')),
    apiKeyPlaceholder: key ? (key.getAttribute('placeholder') || '') : null,
    dialogText: dialogs.find((t) => t.includes('openai')) || '',
  };
})()`);
let credentialsAfter = '';
try { credentialsAfter = fs.readFileSync(credentialsPath, 'utf8'); } catch {}
let profileAfter = '';
try { profileAfter = fs.readFileSync(profilePatchPath, 'utf8'); } catch {}
const credentialsHasFakeKey = credentialsAfter.includes(FAKE_KEY);
const profileHasOpenai = /(^|\n)\s*openai:\s*(\n|$)/.test(profileAfter);
const addProvider = {
  addClicked,
  addFields,
  saveClicked,
  openaiEditLabel: afterSave.openaiEditLabel,
  afterSaveDialogText: afterSave.dialogText,
  editClicked,
  editForm,
  profileBeforeHasOpenai,
  profileHasOpenai,
  credentialsHasFakeKey,
};
await sleep(1000);
const frontdeskPath = process.env.FRONTDESK_LOG || '';
let frontdesk = '';
try { frontdesk = fs.readFileSync(frontdeskPath, 'utf8'); } catch {}
const frontdeskLogFound = frontdesk.length > 0;
const rendererPatchMissing = frontdesk.includes('<SlotOutlet> unavailable (renderer patch missing)');
const rankByNameErrors = /rankByName|slot entry crashed/.test(frontdesk);
const frontendErrorCount = frontdesk.split('\n').filter((l) => /^\[[^\]]+\]\s+ERROR\b/.test(l)).length;
const addOk = addProvider.addClicked && addProvider.addFields.selectSet && addProvider.addFields.keySet
  && addProvider.saveClicked && addProvider.openaiEditLabel && addProvider.editClicked
  && addProvider.editForm.configuredKeyField && !addProvider.profileBeforeHasOpenai
  && addProvider.profileHasOpenai && !credentialsBefore.includes(FAKE_KEY) && addProvider.credentialsHasFakeKey;
const ok = result.settingsFound && result.desktopSidebarFound && result.desktopReturnToApp
  && result.dataSlotErrors.length === 0 && result.hasModelText && addOk && frontdeskLogFound
  && !rankByNameErrors && frontendErrorCount === 0 && !rendererPatchMissing;
console.log(JSON.stringify({ ok, ...result, addProvider, frontdeskLogFound, rendererPatchMissing, rankByNameErrors, frontendErrorCount }, null, 2));
ws.close();
process.exit(ok ? 0 : 1);
NODE
MODEL_PAGE_RC=$?
echo "=== model-page assertion rc=$MODEL_PAGE_RC"
cat "$S/model-page.json"
FAIL=0
[ "$MODEL_PAGE_RC" -ne 0 ] && FAIL=1
[ "$KERNEL_RC" -ne 0 ] && FAIL=1
[ "$DEPS_RC" -ne 0 ] && FAIL=1
if [ "$FAIL" -ne 0 ]; then
  echo "FAIL: 断言未过（model-page=$MODEL_PAGE_RC kernel=$KERNEL_RC deps=$DEPS_RC；证据在 $S/model-page.json、$S/kernel.json、$S/deps.json）" | tee -a "$S/procs.txt"
  kill -- -"$APP_PID" 2>/dev/null; sleep 2
  pkill -f -- "$S" 2>/dev/null   # 只杀命令行含本冒烟目录路径的进程
  kill "$XVFB_PID" 2>/dev/null
  exit 1
fi

  kill -- -"$APP_PID" 2>/dev/null; sleep 3
pkill -f -- "$S" 2>/dev/null   # 精确清理：只杀命令行含本冒烟目录路径的进程
kill "$XVFB_PID" 2>/dev/null
echo "done $(date '+%T') left=$(pgrep -fc "Xvfb [:]98")" | tee -a "$S/procs.txt"
