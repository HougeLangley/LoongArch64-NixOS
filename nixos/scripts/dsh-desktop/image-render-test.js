(() => {
  const W = 640, H = 400;
  const c = document.createElement("canvas"); c.width = W; c.height = H;
  const g = c.getContext("2d");
  const grad = g.createLinearGradient(0, 0, 320, 400); grad.addColorStop(0, "#102030"); grad.addColorStop(1, "#80c0ff");
  g.fillStyle = grad; g.fillRect(0, 0, 320, H);
  for (let i = 0; i < 16; i++) { g.fillStyle = `hsl(${i * 22},80%,55%)`; g.fillRect(320 + i * 20, 0, 20, H); }
  g.strokeStyle = "#fff"; g.lineWidth = 3; g.beginPath(); g.arc(160, 200, 120, 0, Math.PI * 2); g.stroke();
  g.fillStyle = "#fff"; g.font = "28px sans-serif"; g.fillText("图片渲染测试 IMAGE TEST", 330, 390);
  const ref = g.getImageData(0, 0, W, H).data;
  const img = new Image();
  const loaded = new Promise((r) => { img.onload = () => r(true); img.onerror = () => r(false); });
  img.src = c.toDataURL("image/png");
  return loaded.then((ok) => {
    const o = document.createElement("div"); o.id = "__k83_img_test";
    o.style.cssText = "position:fixed;left:0;top:0;width:640px;height:400px;z-index:2147483647;background:#000;";
    const im = img.cloneNode(); im.style.cssText = "width:640px;height:400px;display:block"; o.appendChild(im);
    document.body.appendChild(o);
    const c2 = document.createElement("canvas"); c2.width = W; c2.height = H; const g2 = c2.getContext("2d"); g2.drawImage(img, 0, 0);
    const px = g2.getImageData(0, 0, W, H).data; let diff = 0;
    for (let i = 0; i < px.length; i += 4) diff += Math.abs(px[i] - ref[i]) + Math.abs(px[i + 1] - ref[i + 1]) + Math.abs(px[i + 2] - ref[i + 2]);
    return { loaded: ok, w: img.naturalWidth, h: img.naturalHeight, decodeMismatchPerPx: +(diff / (px.length / 4)).toFixed(3) };
  });
})()
