#!/usr/bin/env bash
# Nix 包级冒烟 —— 直接运行 nix 构建出来的 deepseek-harness-desktop（不走 FHS 环境、不用手工产物），
# 在无头 Xvfb 里确认：壳能起 → 找到随包内核与捆绑 pnpm → 不联网 → 进主界面 →
# 「设置 → 模型」右栏有活内容（client-ui-* 客户端插件层可解析）。
# 用法：OUT=<包的商店路径> bash dsh82-pkg-smoke.sh
# 非 root 冒烟可设 SMOKE_DIR（默认 /root/dsh82-pkg-smoke）；结束时按该目录路径精确清理
# 相关进程（只杀命令行含该路径的进程），不会误伤其它目录的同类冒烟。
set -u
OUT="${OUT:?需要 OUT=<deepseek-harness-desktop 的商店路径>}"
S="${SMOKE_DIR:-/root/dsh82-pkg-smoke}"
XVFB="$(ls -d /nix/store/*-xorg-server-*/bin/Xvfb 2>/dev/null | head -1)"
[ -x "$XVFB" ] || XVFB="$(command -v Xvfb || true)"
[ -n "$XVFB" ] || { echo "找不到 Xvfb"; exit 97; }
rm -rf "$S"; mkdir -p "$S/home" "$S/run" "$S/fb"; chmod 700 "$S/run"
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
cp -f "$S/fb/Xvfb_screen0" "$S/screen-end.xwd" 2>/dev/null
{
  echo "=== $(date '+%T') 进程"
  ps -eo pid,ppid,etimes,rss,args | grep -E "deepseek-harness|DSH Tauri" | grep -v grep | cut -c1-200
  echo "=== 日志关键行"
  grep -E "launching|created window|dependency mapping|installed|Harness process|dsh web|fatal|startup failed|CORE_|panic" "$S/app.log" | cut -c1-220 | head -20
} >> "$S/procs.txt" 2>&1

# 桌面模型页回归断言。测试实例可以点按钮完成首次启动/进设置，
# 但只读页面状态，不写任何应用配置；页面断言失败时脚本以非 0 退出。
node --input-type=module <<'NODE' > "$S/model-page.json" 2>&1
import http from 'node:http';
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
  const slotErrors = all('[data-slot-error]').map((e) => e.getAttribute('data-slot-error'));
  const text = dialog ? T(dialog.innerText) : '';
  const hasModelText = text.includes('添加模型提供商') || text.includes('DeepSeek API');
  return {
    href: location.href,
    settingsFound: !!dialog,
    dataSlotErrors: slotErrors,
    hasModelText,
    dialogText: text.slice(0, 1200),
  };
})()`);
const ok = result.settingsFound && result.dataSlotErrors.length === 0 && result.hasModelText;
console.log(JSON.stringify({ ok, ...result }, null, 2));
ws.close();
process.exit(ok ? 0 : 1);
NODE
MODEL_PAGE_RC=$?
echo "=== model-page assertion rc=$MODEL_PAGE_RC"
cat "$S/model-page.json"
if [ "$MODEL_PAGE_RC" -ne 0 ]; then
  echo "FAIL: 设置→模型 页面断言失败（见 $S/model-page.json）" | tee -a "$S/procs.txt"
  kill -- -"$APP_PID" 2>/dev/null; sleep 2
  pkill -f -- "$S" 2>/dev/null   # 只杀命令行含本冒烟目录路径的进程
  kill "$XVFB_PID" 2>/dev/null
  exit 1
fi

  kill -- -"$APP_PID" 2>/dev/null; sleep 3
pkill -f -- "$S" 2>/dev/null   # 精确清理：只杀命令行含本冒烟目录路径的进程
kill "$XVFB_PID" 2>/dev/null
echo "done $(date '+%T') left=$(pgrep -fc "Xvfb [:]98")" | tee -a "$S/procs.txt"
