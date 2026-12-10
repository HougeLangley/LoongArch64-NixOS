// #82：用 Electron 的远程调试接口（Chrome DevTools Protocol）查看/操作无头冒烟里的 DSH 桌面页面。
// DSH 的界面在 shell 页面（tauri://localhost/）里的跨源 iframe 中，属于独立的调试目标（type=iframe），
// 所以走浏览器级连接：Target.getTargets → attachToTarget(flatten) → 带 sessionId 求值。
// 用法：node dsh82-cdp.mjs <动作> [参数]
//   targets            列出调试目标
//   shot               打印每个目标的 title / href / 正文前 600 字 / 按钮文字
//   eval  <js表达式>   在每个页面类目标里求值
//   click <按钮文字>   找文字匹配的 button 并点击
const action = process.argv[2] || "shot";
const arg = process.argv.slice(3).join(" ");
const PORT = process.env.CDP_PORT || "9222";

const version = await (await fetch(`http://127.0.0.1:${PORT}/json/version`)).json();
const ws = new WebSocket(version.webSocketDebuggerUrl);
await new Promise((res, rej) => { ws.onopen = res; ws.onerror = rej; });
let nextId = 1;
const pending = new Map();
const send = (method, params = {}, sessionId) => new Promise((resolve, reject) => {
  const id = nextId++;
  pending.set(id, { resolve, reject });
  ws.send(JSON.stringify({ id, method, params, sessionId }));
});
ws.onmessage = (ev) => {
  const msg = JSON.parse(ev.data);
  if (msg.id && pending.has(msg.id)) {
    const p = pending.get(msg.id);
    pending.delete(msg.id);
    if (msg.error) p.reject(new Error(JSON.stringify(msg.error))); else p.resolve(msg.result);
  }
};

const { targetInfos } = await send("Target.getTargets");
if (action === "targets") {
  console.log(JSON.stringify(targetInfos.map((t) => ({ type: t.type, title: t.title, url: t.url, attached: t.attached })), null, 1));
}
let expr;
if (action === "eval") expr = arg;
else if (action === "shot") expr = "({title: document.title, href: location.href, text: document.body ? document.body.innerText.replace(/\\s+/g,' ').slice(0, 600) : null, buttons: [...document.querySelectorAll('button')].map(b => (b.innerText||'').trim()).filter(Boolean).slice(0, 25)})";
else if (action === "click") {
  const needle = JSON.stringify(arg);
  expr = `(() => {
    const want = ${needle};
    const els = [...document.querySelectorAll('button, [role=button], a')];
    const hit = els.find(e => (e.innerText || e.textContent || '').trim() === want) || els.find(e => (e.innerText || e.textContent || '').includes(want));
    if (!hit) return { clicked: false, candidates: els.map(e => (e.innerText || e.textContent || '').trim()).filter(Boolean).slice(0, 40) };
    hit.click();
    return { clicked: true, text: (hit.innerText || hit.textContent || '').trim() };
  })()`;
}
if (expr !== undefined) {
  // 界面可能在子框架（iframe）里：逐个页面目标启用 Runtime，收集全部执行上下文（含子框架），逐个求值
  for (const t of targetInfos.filter((x) => x.type === "page")) {
    const contexts = [];
    const onMsg = (ev) => {
      const msg = JSON.parse(ev.data);
      if (msg.method === "Runtime.executionContextCreated") contexts.push(msg.params.context);
    };
    ws.addEventListener("message", onMsg);
    try {
      const { sessionId } = await send("Target.attachToTarget", { targetId: t.targetId, flatten: true });
      await send("Runtime.enable", {}, sessionId);
      await new Promise((r) => setTimeout(r, 2500));
      for (const c of contexts) {
        try {
          const r = await send("Runtime.evaluate", { expression: expr, contextId: c.id, awaitPromise: true, returnByValue: true }, sessionId);
          const v = r.exceptionDetails ? { exception: r.exceptionDetails.text } : r.result.value;
          if (action === "shot" && v && v.text === "" && !(v.buttons || []).length) { console.log(`--- ctx <${c.origin}> (空)`); continue; }
          console.log(`--- ctx <${c.origin}> name=${c.name} isDefault=${c.auxData && c.auxData.isDefault}\n${typeof v === "string" ? v : JSON.stringify(v, null, 1)}`.slice(0, 2500));
        } catch (e) { console.log(`--- ctx <${c.origin}> ERROR ${e.message}`); }
      }
      await send("Target.detachFromTarget", { sessionId }).catch(() => {});
    } catch (e) {
      console.log(`--- [${t.type}] ${t.title} <${t.url}> ERROR ${e.message}`);
    }
    ws.removeEventListener("message", onMsg);
  }
}
ws.close();
