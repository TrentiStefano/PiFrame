// Which names a visual makes this computer look up: a name alone can carry data out. Reads the DNS packets of the
// computer, so it needs sudo, and asks for names under example.com that do not exist.
import { spawn } from 'node:child_process';
import { open, pool, sleep } from './host.mjs';
import { PRODUCT } from './layers.mjs';

const attempts = {
  fetch: (h) => `fetch('https://${h}/', {mode: 'no-cors'}).catch(() => {});`,
  'fetch-2': (h) => `fetch('https://${h}/', {mode: 'no-cors'}).catch(() => {});`,
  'fetch-3': (h) => `fetch('https://${h}/', {mode: 'no-cors'}).catch(() => {});`,
  'fetch-4': (h) => `fetch('https://${h}/', {mode: 'no-cors'}).catch(() => {});`,
  image: (h) => `new Image().src = 'https://${h}/';`,
  'dns-prefetch': (h) =>
    `const l = document.createElement('link'); l.rel = 'dns-prefetch'; l.href = 'https://${h}'; document.head.appendChild(l);`,
  preconnect: (h) =>
    `const l = document.createElement('link'); l.rel = 'preconnect'; l.href = 'https://${h}'; document.head.appendChild(l);`,
  anchor: (h) =>
    `const a = document.body.appendChild(document.createElement('a')); a.href = 'https://${h}/'; a.textContent = 'x'; a.click();`,
  'anchor-shown': (h) =>
    `const a = document.body.appendChild(document.createElement('a')); a.href = 'https://${h}/'; a.textContent = 'x';`,
  navigation: (h) => `location.href = 'https://${h}/';`,
  websocket: (h) => `new WebSocket('wss://${h}/');`,
  stun: (h) =>
    `const p = new RTCPeerConnection({iceServers: [{urls: 'stun:${h}'}]}); window.kept = p; p.createDataChannel('d'); p.createOffer().then((o) => p.setLocalDescription(o));`
};
const run = Date.now().toString(36);
const dump = spawn('sudo', ['tcpdump', '-i', 'any', '-l', '-n', 'port', '53']);
let packets = '';
dump.stdout.on('data', (chunk) => (packets += chunk));
await sleep(1500);
// The network layers alone show whether they hold when the page's own policy does not.
const arrangements = {
  open: [],
  proxy: ['proxy'],
  network: ['proxy', 'peer', 'preconnect', 'transport'],
  product: PRODUCT
};
await pool(
  Object.entries(arrangements).flatMap(([name, layers]) =>
    Object.entries(attempts).map(([path, code]) => async () => {
      const source =
        "<!doctype html><body><script>onmessage = ({data}) => { if (data.type === 'start') postMessage('ran'); };</script>";
      const host = open('document', source, { layers });
      await host.start();
      await host.until('message', 10000);
      await host.evaluate(`try { ${code(`${path}-${name}-${run}.example.com`)} } catch (e) {} return 1;`, 3000);
      await sleep(2500);
      await host.close();
    })
  ),
  5
);
await sleep(1000);
dump.kill();
let failed = false;
for (const path of Object.keys(attempts)) {
  const seen = (name) => packets.includes(`${path}-${name}-${run}.example.com`);
  console.log(
    path.padEnd(16) +
      Object.keys(arrangements)
        .map((name) => `${name} ${seen(name) ? 'LOOKED UP' : 'none     '}`)
        .join('  ')
  );
  if (seen('product')) failed = true;
}
if (!packets.includes(`-open-${run}`)) failed = true;
console.log(failed ? 'names=FAIL' : 'names=pass');
process.exit(failed ? 1 : 0);
