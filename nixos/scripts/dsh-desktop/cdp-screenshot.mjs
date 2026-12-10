// 用 DevTools 协议给页面截图（Page.captureScreenshot），保存为 PNG。用法：CDP_PORT=9225 node cdp-shot.mjs out.png
import { writeFileSync } from "node:fs";
const port = process.env.CDP_PORT || "9222"; const out = process.argv[2] || "/tmp/page.png";
const targets = await (await fetch(`http://127.0.0.1:${port}/json`)).json();
const t = targets.find((x) => x.type === "page" && x.webSocketDebuggerUrl && !/about:blank/.test(x.url)) || targets.find((x) => x.type === "page");
const ws = new WebSocket(t.webSocketDebuggerUrl);
await new Promise((res, rej) => { ws.onopen = res; ws.onerror = rej; });
let id = 0; const pending = new Map();
ws.onmessage = (m) => { const r = JSON.parse(m.data); if (pending.has(r.id)) { pending.get(r.id)(r); pending.delete(r.id); } };
const call = (method, params = {}) => new Promise((res) => { const i = ++id; pending.set(i, res); ws.send(JSON.stringify({ id: i, method, params })); });
await call("Page.enable");
const r = await call("Page.captureScreenshot", { format: "png" });
const data = r.result && r.result.data;
if (!data) { console.log("截图失败:", JSON.stringify(r).slice(0, 200)); process.exit(1); }
writeFileSync(out, Buffer.from(data, "base64"));
console.log(`saved ${out} (${data.length * 0.75 | 0} bytes) url=${t.url}`);
ws.close();
