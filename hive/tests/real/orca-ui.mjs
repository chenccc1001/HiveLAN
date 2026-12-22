// 通过 Chromium 自带的调试端口看真的 Orca 窗口。
// shot <名字>  截图，存到 $out/shots
// eval <代码>  在窗口里运行一段代码，打印结果
import { mkdirSync, writeFileSync } from 'node:fs';

const [, , action, argument] = process.argv;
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
const answer = new Promise(done => { socket.onmessage = event => done(JSON.parse(event.data)); });
socket.send(JSON.stringify(action === 'shot'
  ? { id: 1, method: 'Page.captureScreenshot', params: { format: 'png' } }
  : { id: 1, method: 'Runtime.evaluate', params: { expression: argument, awaitPromise: true, returnByValue: true, userGesture: true } }));
const { result, error } = await answer;
socket.close();
if (error || result.exceptionDetails) throw new Error(JSON.stringify(error ?? result.exceptionDetails));
if (action === 'shot') {
  mkdirSync(`${process.env.out}/shots`, { recursive: true });
  writeFileSync(`${process.env.out}/shots/${argument}.png`, Buffer.from(result.data, 'base64'));
} else {
  console.log(result.result.value ?? '');
}
