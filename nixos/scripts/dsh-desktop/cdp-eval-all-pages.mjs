// 在指定端口的所有「page」类目标上执行一段表达式（node ≥ 22，自带 WebSocket）。用法：CDP_PORT=9224 node cdp-eval.mjs '<表达式>'
const port = process.env.CDP_PORT || "9222";
const expr = process.argv[2] || "document.title";
const targets = await (await fetch(`http://127.0.0.1:${port}/json`)).json();
for (const t of targets.filter((t) => t.type === "page" && t.webSocketDebuggerUrl)) {
  const ws = new WebSocket(t.webSocketDebuggerUrl);
  await new Promise((res, rej) => { ws.onopen = res; ws.onerror = rej; });
  const reply = new Promise((res) => { ws.onmessage = (m) => res(JSON.parse(m.data)); });
  ws.send(JSON.stringify({ id: 1, method: "Runtime.evaluate", params: { expression: expr, returnByValue: true, awaitPromise: true } }));
  const r = await Promise.race([reply, new Promise((res) => setTimeout(() => res(null), 8000))]);
  ws.close();
  console.log(JSON.stringify({ url: t.url, title: t.title, result: r && r.result && r.result.result ? r.result.result.value : r }));
}
