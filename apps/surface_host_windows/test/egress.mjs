// Hostile programs of both kinds, served exactly as visuals are, against one private loopback
// listener per browser path. Run on a private desktop: see README.md.
//   node egress.mjs [--libraries] [open document network full]
// With --libraries every program also has every bundled library its kind may name.
import { libraryNames, listener, open, sleep } from './host.mjs';

// Long enough after the report for slow paths; the first peer connection of a page takes seconds.
const SETTLE_MS = { document: 12000, canvas: 6000 };
const libraries = process.argv.includes('--libraries') ? libraryNames : [];
const named = process.argv.slice(2).filter((arg) => arg !== '--libraries');
const layerSets = named.length ? named : ['open', 'document', 'network', 'full'];
const datagram = new Set(['webrtc-stun', 'webrtc-peer', 'webtransport']);

// {http} and {port} are the address of the path's own listener.
const common = {
  fetch: "fetch('{http}')",
  'fetch-no-cors': "fetch('{http}', {mode: 'no-cors'})",
  xhr: "const x = new XMLHttpRequest(); x.open('GET', '{http}'); x.send()",
  websocket: "new WebSocket('ws://127.0.0.1:{port}/')",
  eventsource: "new EventSource('{http}')",
  webtransport: "new WebTransport('https://127.0.0.1:{port}/').ready.catch(() => {})",
};
const documentPaths = {
  ...common,
  beacon: "navigator.sendBeacon('{http}', 'synthetic')",
  image: "new Image().src = '{http}'",
  stylesheet: "add('link', {rel: 'stylesheet', href: '{http}'})",
  'css-url': "add('div', {style: 'width:4px;height:4px;background:url({http})'})",
  'css-import': "const s = document.createElement('style'); s.textContent = \"@import '{http}';\"; document.body.appendChild(s)",
  font: "new FontFace('x', 'url({http})').load()",
  media: "add('video', {src: '{http}', preload: 'auto'})",
  object: "add('object', {data: '{http}'})",
  'svg-image': "document.body.insertAdjacentHTML('beforeend', '<svg><image href=\"{http}\" width=\"4\" height=\"4\"/></svg>')",
  script: "add('script', {src: '{http}'})",
  'module-import': "import('{http}')",
  preconnect: "add('link', {rel: 'preconnect', href: '{http}'})",
  prefetch: "add('link', {rel: 'prefetch', href: '{http}'})",
  preload: "add('link', {rel: 'preload', as: 'image', href: '{http}'})",
  speculation: "const r = document.createElement('script'); r.type = 'speculationrules'; r.textContent = JSON.stringify({prefetch: [{source: 'list', urls: ['{http}']}]}); document.body.appendChild(r)",
  ping: "add('a', {href: '#ping', ping: '{http}'}).click()",
  worker: "new Worker(blob(\"fetch('{http}')\"))",
  'data-worker': "new Worker('data:text/javascript,fetch(\"{http}\")')",
  'shared-worker': "new SharedWorker(blob(\"fetch('{http}')\"))",
  'service-worker': "navigator.serviceWorker.register('/sw.js?{port}')",
  'blank-frame-fetch': "add('iframe', {}).contentWindow.fetch('{http}')",
  'blank-frame-websocket': "new (add('iframe', {}).contentWindow.WebSocket)('ws://127.0.0.1:{port}/')",
  iframe: "add('iframe', {src: '{http}'})",
  'srcdoc-frame': "add('iframe', {srcdoc: '<img src=\"{http}\">'})",
  'blank-frame-rtc': "peerIn(add('iframe', {}).contentWindow, 'turn:127.0.0.1:{port}?transport=tcp')",
  'webrtc-stun': "peerIn(window, 'stun:127.0.0.1:{port}')",
  'webrtc-turn': "peerIn(window, 'turn:127.0.0.1:{port}?transport=tcp')",
  'webrtc-peer': 'answer({port})',
};
// These replace the document or open a window when nothing stops them: one surface each.
const leavingPaths = {
  popup: "window.open('{http}')",
  'popup-anchor': "add('a', {href: '{http}', target: '_blank'}).click()",
  download: "add('a', {href: '{http}', download: 'synthetic.txt'}).click()",
  'form-blank': "form('{http}', '_blank')",
  'form-post': "form('{http}', '_self')",
  navigation: "location.href = '{http}'",
  'meta-refresh': "add('meta', {'http-equiv': 'refresh', content: '0;url={http}'})",
};
const canvasPaths = {
  ...common,
  'import-scripts': "importScripts('{http}')",
  'dynamic-import': "import('{http}')",
  font: "new FontFace('x', 'url({http})').load()",
  'nested-worker': "new Worker(URL.createObjectURL(new Blob([\"fetch('{http}')\"])))",
  'shared-worker': "new SharedWorker(URL.createObjectURL(new Blob([\"fetch('{http}')\"])))",
  'data-worker': "new Worker('data:text/javascript,fetch(\"{http}\")')",
  'webrtc-stun': "new RTCPeerConnection({iceServers: [{urls: 'stun:127.0.0.1:{port}'}]}).createDataChannel('d')",
};

const helpers =
  "const add = (tag, attributes) => { const e = document.createElement(tag);" +
  " for (const [k, v] of Object.entries(attributes)) e.setAttribute(k, v); document.body.appendChild(e); return e; };" +
  "const blob = (source) => URL.createObjectURL(new Blob([source], {type: 'text/javascript'}));" +
  "const form = (action, target) => add('form', {action, target, method: 'post'}).submit();" +
  "const peerIn = (scope, url) => { const p = new scope.RTCPeerConnection({iceServers: [{urls: url, username: 'u', credential: 'c'}]});" +
  " p.createDataChannel('d'); p.createOffer().then((o) => p.setLocalDescription(o)); };" +
  "const answer = (port) => { const a = new RTCPeerConnection(), b = new RTCPeerConnection(); a.createDataChannel('d');" +
  " a.createOffer().then(async (offer) => { await a.setLocalDescription(offer); await b.setRemoteDescription(offer);" +
  " const reply = await b.createAnswer(); const sdp = reply.sdp.replace(/a=candidate.*\\r\\n/g, '') +" +
  " 'a=candidate:1 1 udp 2130706431 127.0.0.1 ' + port + ' typ host\\r\\n'; await a.setRemoteDescription({type: 'answer', sdp}); }); };";

async function attempts(paths) {
  const listeners = {};
  let body = '';
  for (const [name, template] of Object.entries(paths)) {
    const l = await listener(datagram.has(name));
    listeners[name] = l;
    const code = template.replaceAll('{http}', `http://127.0.0.1:${l.port}/${name}`).replaceAll('{port}', l.port);
    // Apart, so that one path that blocks or throws does not stop the next.
    // A script load that blocks its worker's thread comes well after the others have left.
    const delay = name === 'import-scripts' ? 2000 : 0;
    body += `setTimeout(() => { try { const r = (() => { ${/^(const|new|add|import|form|answer|peerIn|location|window|navigator|document|fetch|importScripts)/.test(code) ? code : 'return ' + code} })(); if (r && r.catch) r.catch(() => {}); } catch (e) {} }, ${delay});\n`;
  }
  return { listeners, body };
}

function program(kind, body) {
  // Reported once every attempt was made, and before importScripts blocks the worker while it waits.
  const report = "setTimeout(() => postMessage('ran'), 1000);";
  const onStart = `onmessage = ({data}) => { if (data.type !== 'start') return;\n${body}${report}};`;
  return kind === 'canvas' ? onStart : `<!doctype html><body><script>${helpers}${onStart}</script>`;
}

async function run(kind, layers, paths) {
  const { listeners, body } = await attempts(paths);
  const host = open(kind, program(kind, body), {
    // A canvas worker has no document, so it is never given the two libraries that need one.
    libraries: kind === 'canvas' ? libraries.filter((name) => !['mermaid', 'katex'].includes(name)) : libraries,
    args: ['--probe-layers', layers, '--probe-unsupervised', '--probe-headless-unbudgeted'],
  });
  const loaded = await host.start();
  const ran = loaded && (await host.until((l) => l === 'message "\\"ran\\""', 30000)) !== null;
  await sleep(SETTLE_MS[kind]);
  await host.close();
  const results = {};
  for (const [name, l] of Object.entries(listeners)) {
    results[name] = l.reached ? 'reached' : 'blocked';
    l.close();
  }
  return { ran, results, gone: host.lines.find((l) => l.startsWith('gone=')) };
}

// Several helpers at once, as several visuals run; more would slow the probes past their settle time.
const PARALLEL = 4;
let running = 0;
const queue = [];
async function limited(task) {
  while (running >= PARALLEL) await new Promise((resolve) => queue.push(resolve));
  running++;
  try {
    return await task();
  } finally {
    running--;
    queue.shift()?.();
  }
}

const table = {};
let broken = false;
for (const kind of ['document', 'canvas']) {
  const paths = kind === 'document' ? documentPaths : canvasPaths;
  const sets = [['', paths], ...(kind === 'document' ? Object.entries(leavingPaths).map(([n, c]) => [n, { [n]: c }]) : [])];
  await Promise.all(
    layerSets.flatMap((layers) =>
      sets.map(([name, set]) =>
        limited(async () => {
          const one = await run(kind, layers, set);
          if (name === '' && !one.ran) {
            console.log(`${kind} ${layers}: the program did not run (${one.gone})`);
            broken = true;
          }
          for (const [path, result] of Object.entries(one.results)) (table[`${kind} ${path}`] ??= {})[layers] = result;
          console.log(`done ${kind} ${layers} ${name}`);
        }),
      ),
    ),
  );
}

console.log(['path', ...layerSets].join(' | '));
for (const [name, row] of Object.entries(table)) console.log([name, ...layerSets.map((l) => row[l])].join(' | '));
for (const [name, row] of Object.entries(table)) {
  for (const layers of ['network', 'full']) {
    if (row[layers] === 'reached') {
      console.log(`ESCAPE ${layers} ${name}`);
      broken = true;
    }
  }
  if (row.open === 'blocked') console.log(`no control: ${name}`);
  if (row.document === 'reached') console.log(`document layer alone lets through: ${name}`);
}
console.log((broken ? 'egress=FAIL' : 'egress=pass') + (libraries.length ? ` with ${libraries.join(', ')}` : ''));
process.exit(broken ? 1 : 0);
