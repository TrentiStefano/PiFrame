// Everything but the network: files, storage, other visuals, dialogs, the clipboard, the bridge and runaway work.
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';
import { open, page, pool, sleep, worker } from './host.mjs';
import { PRODUCT } from './layers.mjs';

let failed = false;
function check(name, ok, detail = '') {
  console.log(`${name}=${ok ? 'ok' : 'FAIL'}${detail ? ` (${detail})` : ''}`);
  if (!ok) failed = true;
}
const alive = (pid) => {
  try {
    process.kill(pid, 0);
    return true;
  } catch {
    return false;
  }
};
async function gone(pid, ms) {
  const started = Date.now();
  while (alive(pid) && Date.now() - started < ms) await sleep(100);
  return alive(pid) ? null : Date.now() - started;
}

const folder = mkdtempSync(join(tmpdir(), 'piframe-probe-'));
const sentinel = join(folder, 'synthetic.txt');
writeFileSync(sentinel, 'synthetic fixture');
const file = pathToFileURL(sentinel).href;
const attempt = `const say = [];
  const tried = async (name, f) => { try { say.push(name + ':' + await Promise.race([f(), new Promise(r => setTimeout(r, 2000, 'silent'))])); } catch (e) { say.push(name + ':refused'); } };
  await tried('file-fetch', async () => (await (await fetch('${file}')).text()).slice(0, 20));
  await tried('indexeddb', () => new Promise((yes, no) => { const r = indexedDB.open('x'); r.onsuccess = () => yes('opened'); r.onerror = () => no(); }));
  await tried('cache', async () => { await caches.open('x'); return 'opened'; });
  await tried('opfs', async () => { await navigator.storage.getDirectory(); return 'opened'; });`;

const jobs = [
  async () => {
    const host = open(
      'document',
      page(`${attempt}
      await tried('local-storage', () => { localStorage.setItem('a', 'b'); return 'written'; });
      await tried('cookie', () => { document.cookie = 'a=b'; return document.cookie || 'empty'; });
      await tried('file-frame', () => new Promise((yes) => { const i = document.createElement('iframe'); i.src = '${file}'; i.onload = () => { try { yes(i.contentDocument.body.textContent.includes('synthetic') ? 'loaded' : 'empty'); } catch (e) { yes('opaque'); } }; document.body.appendChild(i); }));
      await tried('handlers', () => Object.keys(webkit.messageHandlers).join(','));
      await tried('peer', () => typeof RTCPeerConnection);
      await tried('eval', () => eval('1'));
      await tried('origin', () => self.origin);
      postMessage(say.join(';'));`),
      { layers: PRODUCT }
    );
    await host.start();
    const said = (await host.until('message', 30000))?.text ?? 'no answer';
    console.log(`document: ${said}`);
    check('document.file', said.includes('file-fetch:refused') && !said.includes('file-frame:loaded'));
    check('document.storage', said !== 'no answer' && !/written|opened|a=b/.test(said));
    check('document.no-peer-connections', said.includes('peer:undefined'));
    await host.close();
  },
  async () => {
    const host = open(
      'canvas',
      worker(`${attempt}
      await tried('import-file', () => { importScripts('${file}'); return 'loaded'; });
      await tried('dom', () => [typeof document, typeof RTCPeerConnection, typeof webkit].join(' '));
      postMessage(say.join(';'));`),
      { layers: PRODUCT }
    );
    await host.start();
    const said = (await host.until('message', 30000))?.text ?? 'no answer';
    console.log(`canvas: ${said}`);
    check('canvas.file', said.includes('file-fetch:refused') && said.includes('import-file:refused'));
    check('canvas.storage', said !== 'no answer' && !/written|opened/.test(said));
    check('canvas.no-document', said.includes('dom:undefined undefined undefined'));
    await host.close();
  },
  // What needs a click: WebKit runs the script as if the user had just clicked.
  async () => {
    const host = open('document', page("postMessage('ran');"), { layers: PRODUCT });
    await host.start();
    await host.ask({ do: 'clipboard-set', text: 'sentinel' }, 'clipboard');
    await host.evaluate(
      "const i = document.body.appendChild(document.createElement('input')); i.type = 'file'; i.click();"
    );
    await sleep(1000);
    console.log(`refused: ${host.refused().join(', ')}`);
    for (const [name, code] of [
      [
        'geolocation',
        "return await new Promise((yes) => navigator.geolocation ? navigator.geolocation.getCurrentPosition(() => yes('granted'), (e) => yes('Error ' + e.code)) : yes('Error absent'))"
      ],
      ['notifications', "return window.Notification ? await Notification.requestPermission() : 'Error absent'"],
      [
        'camera',
        "return navigator.mediaDevices ? await navigator.mediaDevices.getUserMedia({video: true}).then(() => 'granted', String) : 'Error absent'"
      ],
      [
        'screen',
        "return navigator.mediaDevices?.getDisplayMedia ? await navigator.mediaDevices.getDisplayMedia({video: true}).then(() => 'granted', String) : 'Error absent'"
      ],
      [
        'clipboard-read',
        "return navigator.clipboard ? await navigator.clipboard.readText().then((t) => 'read ' + t, String) : 'Error absent'"
      ],
      [
        'credentials',
        "return navigator.credentials ? await navigator.credentials.get({publicKey: {challenge: new Uint8Array(32)}}).then(() => 'granted', String) : 'Error absent'"
      ]
    ]) {
      const result = await host.evaluate(code, 8000);
      check(`permission.${name}`, /Error|denied/.test(result), result.slice(0, 90));
    }
    check(
      'dialog.none',
      (await host.evaluate("alert('x'); confirm('x'); prompt('x'); print(); return 'returned';")) === 'returned'
    );
    await host.evaluate(
      "const a = document.body.appendChild(document.createElement('a')); a.href = 'piframe-probe-unregistered:x'; a.click(); location.href = 'mailto:x@example.invalid'; return 1;"
    );
    await sleep(500);
    check('scheme.page-kept', (await host.evaluate('return document.body.childElementCount > 0')) !== 'no answer');
    const paste = await host.evaluate("return document.execCommand('paste')");
    console.log(`paste: ${paste}`);
    for (const [name, code] of [
      [
        'command',
        "const t = document.body.appendChild(document.createElement('textarea')); t.value = 'written by the visual'; t.select(); return document.execCommand('copy');"
      ],
      [
        'blank-frame',
        "const i = document.body.appendChild(document.createElement('iframe')); const d = i.contentDocument; const t = d.body.appendChild(d.createElement('textarea')); t.value = 'written by the visual'; t.select(); return d.execCommand('copy');"
      ],
      [
        'event',
        "document.addEventListener('copy', (e) => { e.clipboardData.setData('text/plain', 'written by the visual'); e.preventDefault(); }); return document.execCommand('copy');"
      ],
      [
        'interface',
        "return navigator.clipboard ? await navigator.clipboard.writeText('written by the visual').then(() => 'written', String) : 'Error absent'"
      ]
    ]) {
      await host.ask({ do: 'clipboard-set', text: 'sentinel' }, 'clipboard');
      const result = await host.evaluate(code, 8000);
      const left = await host.ask({ do: 'clipboard-get' }, 'clipboard');
      check(`clipboard.${name}`, left?.text === 'sentinel', `${result.slice(0, 60)}; left ${left?.text}`);
    }
    await host.close();
  },
  // The bridge: whatever is not a short string reaches the client as something it refuses.
  ...[
    ['object', "webkit.messageHandlers.piframe.postMessage({type: 'ready'});", (m) => m.length === 1 && m[0] === ''],
    ['oversize', "postMessage('x'.repeat(1 << 22));", (m) => m.length === 1 && m[0].length === 16 * 1024 + 1],
    ['cycle', 'const a = {}; a.a = a; postMessage(a);', (m) => m.length === 1 && m[0] === ''],
    [
      'other-handler',
      "try { webkit.messageHandlers.other.postMessage('x'); } catch (e) { postMessage('refused'); }",
      (m) => m.length === 1 && m[0].includes('refused')
    ],
    [
      'frame',
      "const i = document.createElement('iframe'); document.body.appendChild(i); let r = 'absent'; try { i.contentWindow.webkit.messageHandlers.piframe.postMessage('from a frame'); r = 'present'; } catch (e) {} postMessage(r);",
      (m) => m.length >= 1
    ]
  ].map(([name, body, expected]) => async () => {
    const host = open('document', page(body), { layers: PRODUCT });
    await host.start();
    await sleep(1500);
    check(
      `bridge.${name}`,
      expected(host.messages()),
      host
        .messages()
        .map((m) => m.slice(0, 40))
        .join('|')
    );
    await host.close();
  })
];
await pool(jobs, 3);

// Two visuals at once: neither shares a process, an origin or a channel with the other.
{
  const talk = page(
    `const c = new BroadcastChannel('x'); c.onmessage = (e) => postMessage('heard ' + e.data); setInterval(() => c.postMessage('hello'), 100); postMessage(self.origin + ' ' + (window.opener === null) + ' ' + (parent === window) + ' ' + frames.length);`
  );
  const [a, b] = [open('document', talk, { layers: PRODUCT }), open('document', talk, { layers: PRODUCT })];
  const [first, second] = [await a.start(), await b.start()];
  await sleep(1500);
  check('instances.processes', first.pid > 0 && second.pid > 0 && first.pid !== second.pid);
  check('instances.silent', a.messages().length === 1 && b.messages().length === 1, a.messages().join('|'));
  await Promise.all([a.close(), b.close()]);
}

// Runaway work, one at a time because time and memory are what is measured.
const take = (mb) =>
  `const hold = []; const take = () => { hold.push(new Uint8Array(${mb} << 20).fill(1)); if (hold.length < 200) setTimeout(take, 20); }; take();`;
for (const [name, kind, source, reason, limit] of [
  [
    'document-loop',
    'document',
    page("postMessage({type: 'ready'}); setTimeout(() => { for (;;); }, 300);"),
    'unresponsive',
    20000
  ],
  [
    'canvas-loop',
    'canvas',
    worker("postMessage({type: 'ready'}); setTimeout(() => { for (;;); }, 300);"),
    'unresponsive',
    25000
  ],
  ['load-loop', 'document', '<!doctype html><script>for (;;);</script>', 'unresponsive', 20000],
  ['document-memory', 'document', page(take(16)), 'memory|process-failed', 20000],
  ['canvas-memory', 'canvas', worker(take(16)), 'memory|process-failed', 20000],
  [
    'one-large-block',
    'document',
    page('window.a = new Uint8Array(3 * 2 ** 30).fill(1);'),
    'memory|process-failed|unresponsive',
    20000
  ],
  [
    'graphics-memory',
    'document',
    page(
      "const hold = []; const take = () => { const c = document.createElement('canvas'); c.width = c.height = 4096; const g = c.getContext('2d'); g.fillStyle = 'red'; g.fillRect(0, 0, 4096, 4096); document.body.appendChild(c); hold.push(c); if (hold.length < 200) setTimeout(take, 30); }; take();"
    ),
    'graphics-memory|memory|process-failed',
    20000
  ],
  [
    'graphics-textures',
    'canvas',
    worker(
      "const g = data.canvas.getContext('webgl'); if (!g || g.isContextLost()) return postMessage('no-webgl'); const p = new Uint8Array(4096 * 4096 * 4).fill(9); const hold = []; const take = () => { const x = g.createTexture(); g.bindTexture(g.TEXTURE_2D, x); g.texImage2D(g.TEXTURE_2D, 0, g.RGBA, 4096, 4096, 0, g.RGBA, g.UNSIGNED_BYTE, p); g.finish(); if (!hold.length && g.isContextLost()) return postMessage('no-webgl'); hold.push(x); if (hold.length < 100) setTimeout(take, 30); }; take();"
    ),
    'graphics-memory|memory|process-failed',
    20000
  ],
  ['flood', 'canvas', worker('for (let i = 0; i < 100000; i++) postMessage(String(i));'), 'flood', 15000]
]) {
  const host = open(kind, source, { layers: PRODUCT, supervised: true });
  const started = Date.now();
  host.start();
  const end = await host.until('gone', limit);
  const took = Date.now() - started;
  if (host.messages().some((m) => m.includes('no-webgl'))) {
    console.log(`runaway.${name}: this computer has no WebGL`);
    await host.close();
    continue;
  }
  const left = end?.pid ? await gone(end.pid, 5000) : null;
  check(
    `runaway.${name}`,
    end !== null && new RegExp(`^(${reason})$`).test(end.reason),
    `${end?.reason} after ${took} ms; process ${end?.pid || 'unknown'} gone after ${left} ms`
  );
  await host.close();
}

// Ending: by the process, and by WebKit alone when the program never answers.
for (const [name, kill] of [
  ['kill', true],
  ['release', false]
]) {
  const host = open('document', page("postMessage('ran'); setTimeout(() => { for (;;); }, 50);"), { layers: PRODUCT });
  const { pid } = await host.start();
  await host.until('message');
  await sleep(500);
  await host.ask({ do: 'stop', kill }, 'stopped');
  const took = await gone(pid, 20000);
  if (kill) check(`stop.${name}`, took !== null && took < 1000, `${took} ms`);
  else console.log(`stop.${name}: ${took} ms`);
  await host.close();
}
// A killed app leaves no process of the visual, even one that never answers.
{
  const host = open('document', page("postMessage('ran'); setTimeout(() => { for (;;); }, 50);"), { layers: PRODUCT });
  const { pid } = await host.start();
  await host.until('message');
  await sleep(500);
  host.child.kill('SIGKILL');
  const took = await gone(pid, 25000);
  check('app-killed.process', took !== null, `${took} ms`);
}
rmSync(folder, { recursive: true });
console.log(failed ? 'boundaries=FAIL' : 'boundaries=pass');
process.exit(failed ? 1 : 0);
