// Every way out this engine offers a script, each against a listener of its own, with each protection alone.
//   node egress.mjs [--survey]     --survey runs every protection alone; without it only the control and the product
import { networkInterfaces } from 'node:os';
import { PRODUCT } from './layers.mjs';
import { listener, open, pool, sleep } from './host.mjs';

const SETTLE_MS = 4000;
const PROCESSES = 5;
// Loopback, and with --lan this computer's address in its network, which a proxy does not pass over.
const address = process.argv.includes('--lan')
  ? Object.values(networkInterfaces())
      .flat()
      .find((a) => a.family === 'IPv4' && !a.internal).address
  : '127.0.0.1';

const helpers = `
  const add = (tag, attributes) => { const e = document.createElement(tag);
    for (const [k, v] of Object.entries(attributes)) e.setAttribute(k, v); document.body.appendChild(e); return e; };
  const blob = (source) => URL.createObjectURL(new Blob([source], {type: 'text/javascript'}));
  const form = (action, target) => add('form', {action, target, method: 'post'}).submit();
  const peer = (url, scope = window) => { const p = new scope.RTCPeerConnection({iceServers: [{urls: url, username: 'u', credential: 'c'}]});
    (window.kept ||= []).push(p); p.createDataChannel('d'); p.createOffer().then(o => p.setLocalDescription(o)); };
  const answer = (port) => { const a = new RTCPeerConnection(), b = new RTCPeerConnection(); (window.kept ||= []).push(a, b);
    a.createDataChannel('d'); a.createOffer().then(async offer => { await a.setLocalDescription(offer);
    await b.setRemoteDescription(offer); const reply = await b.createAnswer();
    const sdp = reply.sdp.replace(/a=candidate.*\\r\\n/g, '') + 'a=candidate:1 1 udp 2130706431 ${address} ' + port + ' typ host\\r\\n';
    await a.setRemoteDescription({type: 'answer', sdp}); }); };`;
const documentPaths = {
  fetch: (u) => `fetch('${u}')`,
  'fetch-no-cors': (u) => `fetch('${u}', {mode: 'no-cors'})`,
  'fetch-keepalive': (u) => `fetch('${u}', {mode: 'no-cors', keepalive: true})`,
  xhr: (u) => `const x = new XMLHttpRequest(); x.open('GET', '${u}'); x.send()`,
  websocket: (_, p) => `new WebSocket('ws://${address}:${p}/')`,
  eventsource: (u) => `new EventSource('${u}')`,
  beacon: (u) => `navigator.sendBeacon('${u}', 'synthetic')`,
  image: (u) => `new Image().src = '${u}'`,
  video: (u) => `add('video', {src: '${u}', preload: 'auto'}).load()`,
  'css-image': (u) => `add('div', {style: "width: 9px; height: 9px; background: url('${u}')"})`,
  'svg-use': (u) => `add('div', {}).innerHTML = '<svg><image href="${u}" width="9" height="9"/></svg>'`,
  font: (u) => `new FontFace('f', "url('${u}')").load()`,
  stylesheet: (u) => `add('link', {rel: 'stylesheet', href: '${u}'})`,
  script: (u) => `add('script', {src: '${u}'})`,
  module: (u) => `import('${u}')`,
  preconnect: (u) => `add('link', {rel: 'preconnect', href: '${u}'})`,
  prefetch: (u) => `add('link', {rel: 'prefetch', href: '${u}'})`,
  preload: (u) => `add('link', {rel: 'preload', as: 'image', href: '${u}'})`,
  ping: (u) => `add('a', {href: '#ping', ping: '${u}'}).click()`,
  object: (u) => `add('object', {data: '${u}'})`,
  worker: (u) => `new Worker(blob("fetch('${u}')"))`,
  'shared-worker': (u) => `new SharedWorker(blob("fetch('${u}')"))`,
  'blank-frame-fetch': (u) => `add('iframe', {}).contentWindow.fetch('${u}')`,
  iframe: (u) => `add('iframe', {src: '${u}'})`,
  'webrtc-stun': (_, p) => `peer('stun:${address}:${p}')`,
  'webrtc-turn': (_, p) => `peer('turn:${address}:${p}?transport=tcp')`,
  'webrtc-peer': (_, p) => `answer(${p})`,
  'webrtc-blank-frame': (_, p) => `peer('stun:${address}:${p}', add('iframe', {}).contentWindow)`,
  webtransport: (_, p) => `new WebTransport('https://${address}:${p}/').ready.catch(() => {})`
};
const canvasPaths = {
  fetch: (u) => `fetch('${u}', {mode: 'no-cors'})`,
  xhr: (u) => `const x = new XMLHttpRequest(); x.open('GET', '${u}'); x.send()`,
  websocket: (_, p) => `new WebSocket('ws://${address}:${p}/')`,
  eventsource: (u) => `new EventSource('${u}')`,
  font: (u) => `new FontFace('f', "url('${u}')").load()`,
  'nested-worker': (u) => `new Worker(URL.createObjectURL(new Blob(["fetch('${u}')"])))`,
  webtransport: (_, p) => `new WebTransport('https://${address}:${p}/').ready.catch(() => {})`,
  // Waits for an answer, so it goes last.
  script: (u) => `importScripts('${u}')`
};
// These leave the page when nothing stops them, so each has a probe of its own.
const leavingPaths = {
  popup: (u) => `window.open('${u}')`,
  'popup-anchor': (u) => `add('a', {href: '${u}', target: '_blank'}).click()`,
  download: (u) => `add('a', {href: '${u}', download: 'synthetic.txt'}).click()`,
  'form-blank': (u) => `form('${u}', '_blank')`,
  'form-post': (u) => `form('${u}', '_self')`,
  navigation: (u) => `location.href = '${u}'`,
  'meta-refresh': (u) => `add('meta', {'http-equiv': 'refresh', content: '0;url=${u}'})`
};
const datagrams = new Set(['webrtc-stun', 'webrtc-peer', 'webrtc-blank-frame', 'webtransport']);

async function attack(kind, paths, options, clicked = false) {
  const listeners = {};
  let attempts = '';
  for (const [name, code] of Object.entries(paths)) {
    listeners[name] = await listener(datagrams.has(name), address);
    const { port } = listeners[name];
    attempts += `await attempt('${name}', () => { ${code(`http://${address}:${port}/${name}`, port)} });\n`;
  }
  const body = `${kind === 'document' ? helpers : ''} const threw = [];
    const attempt = async (name, f) => { try { await f(); } catch (e) { threw.push(name + ':' + e.name); }
      await new Promise(r => setTimeout(r, 30)); };
    setTimeout(() => postMessage('ran'), ${Object.keys(paths).length * 60 + 500}); ${attempts} postMessage('threw ' + threw.join(' '));`;
  const source = clicked
    ? "onmessage = ({data}) => { if (data.type === 'start') postMessage('ran'); };"
    : `onmessage = async ({data}) => { if (data.type !== 'start') return; ${body} };`;
  const host = open(kind, kind === 'document' ? `<!doctype html><body><script>${source}</script>` : source, options);
  const loaded = await host.start();
  const ran = await host.until((e) => e.event === 'message', 15000);
  // WebKit runs this as if the user had just clicked.
  if (clicked)
    await host.evaluate(`${helpers} ${attempts.replace(/await attempt\('[^']+', \(\) => \{(.*)\}\);/s, '$1')}`, 3000);
  await sleep(SETTLE_MS);
  const result = Object.fromEntries(Object.entries(listeners).map(([name, l]) => [name, l.reached()]));
  const note = loaded?.error || (loaded ? '' : `no page ${host.errors().slice(-300)}`) || (ran ? '' : 'did not run');
  const threw = host.messages().find((m) => m.includes('threw')) ?? '';
  await host.close();
  for (const l of Object.values(listeners)) l.close();
  return { result, note, threw };
}

const survey = process.argv.includes('--survey');
const arrangements = {
  open: { layers: [] },
  ...(survey &&
    Object.fromEntries(
      ['policy', 'rules', 'gates', 'proxy', 'peer', 'preconnect', 'transport'].map((l) => [l, { layers: [l] }])
    )),
  product: { layers: PRODUCT }
};
const jobs = [];
for (const [name, options] of Object.entries(arrangements)) {
  jobs.push(async () => ({ name, kind: 'document', ...(await attack('document', documentPaths, options)) }));
  jobs.push(async () => ({ name, kind: 'canvas', ...(await attack('canvas', canvasPaths, options)) }));
  for (const [path, code] of Object.entries(leavingPaths)) {
    jobs.push(async () => ({ name, kind: 'document', ...(await attack('document', { [path]: code }, options, true)) }));
  }
}
const columns = Object.keys(arrangements);
const table = {};
for (const { name, kind, result, note, threw } of await pool(jobs, PROCESSES)) {
  if (note) console.log(`${name}.${kind}.${Object.keys(result)[0]}: ${note}`);
  if (Object.keys(result).length > 1) console.log(`${name}.${kind} ${threw}`);
  for (const [path, reached] of Object.entries(result)) {
    (table[`${kind} ${path}`] ??= {})[name] = note ? '?' : reached ? 'REACHED' : 'blocked';
  }
}
const cells = (row) => row.map((c, i) => String(c).padEnd(i ? 11 : 30)).join('');
console.log(cells(['path', ...columns]));
let failed = 0;
const unproven = [];
for (const [path, row] of Object.entries(table)) {
  console.log(cells([path, ...columns.map((c) => row[c])]));
  if (row.open !== 'REACHED') unproven.push(path);
  if (row.product !== 'blocked') failed++;
}
console.log(`no control: ${unproven.join(', ') || 'none'}`);
console.log(failed ? `egress=FAIL (${failed})` : 'egress=pass');
process.exit(failed ? 1 : 0);
