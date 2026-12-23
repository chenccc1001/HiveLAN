// 通过 Chromium 自带的调试端口看真的 Orca 窗口，替用户点。
// shot <名字>            截图，存到 $out/shots
// eval <代码>            在窗口里运行一段代码，打印结果
// click <文字> [选择器]  用鼠标点正好写着这几个字的按钮或选项。没有，或被别的东西挡住，就不成功
import { mkdirSync, writeFileSync } from 'node:fs';

const [, , action, argument, only] = process.argv;
let address;
for (let i = 0; i < 60 && !address; i++) {
  try {
    const pages = await (await fetch('http://127.0.0.1:9222/json/list')).json();
    address = pages.find(page => page.type === 'page' && !page.url.startsWith('devtools:'))?.webSocketDebuggerUrl;
  } catch {}
  if (!address) await new Promise(done => setTimeout(done, 1000));
}
if (!address) throw new Error('等了一分钟，Orca 窗口没有出现');

const socket = new WebSocket(address);
await new Promise((done, fail) => { socket.onopen = done; socket.onerror = fail; });
async function call(method, params) {
  const answer = new Promise(done => { socket.onmessage = event => done(JSON.parse(event.data)); });
  socket.send(JSON.stringify({ id: 1, method, params }));
  const { result, error } = await answer;
  if (error || result.exceptionDetails) throw new Error(JSON.stringify(error ?? result.exceptionDetails));
  return result;
}
const run = async expression => (await call('Runtime.evaluate',
  { expression, awaitPromise: true, returnByValue: true, userGesture: true })).result.value;

if (action === 'shot') {
  const { data } = await call('Page.captureScreenshot', { format: 'png' });
  mkdirSync(`${process.env.out}/shots`, { recursive: true });
  writeFileSync(`${process.env.out}/shots/${argument}.png`, Buffer.from(data, 'base64'));
} else if (action === 'click') {
  const spot = await run(`(() => {
    let cover;
    for (const item of document.querySelectorAll(${JSON.stringify(only ?? 'button, [role=button], [role=radio], [role=option], label')})) {
      const words = (item.innerText || item.ariaLabel || '').replace(/[^ A-Za-z\\u4e00-\\u9fff]/g, '').trim().replace(/ *Ctrl$/, '');
      if (words !== ${JSON.stringify(argument)}) continue;
      item.scrollIntoView({ block: 'nearest' });
      const box = item.getBoundingClientRect(), x = box.x + box.width / 2, y = box.y + box.height / 2;
      const top = document.elementFromPoint(x, y);
      if (item.contains(top)) return { x, y };
      cover = top ? top.outerHTML.slice(0, 200) : '窗口的边';
    }
    return { cover };
  })()`);
  if (spot.cover) throw new Error(`「${argument}」被挡住了：${spot.cover}`);
  if (!spot.x) throw new Error(`没有「${argument}」可以点`);
  for (const type of ['mouseMoved', 'mousePressed', 'mouseReleased']) {
    await call('Input.dispatchMouseEvent', { type, ...spot, button: type === 'mouseMoved' ? 'none' : 'left', clickCount: 1 });
  }
} else {
  console.log(await run(argument) ?? '');
}
socket.close();
