// Everything but the network: files, storage, dialogs, the clipboard, the bridge's limits, runaway
// work and leftovers. Run on a private desktop with a clipboard of its own:
//   private-desktop.ps1 -OwnClipboard -CommandLine '"node.exe" boundaries.mjs'
import { execFileSync, spawn } from 'node:child_process';
import { existsSync, readdirSync, readFileSync, writeFileSync, unlinkSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';
import { listener, open, probeExe, shippedExe, sleep } from './host.mjs';

let failed = false;
function check(name, ok, detail = '') {
  console.log(`${name}=${ok ? 'ok' : 'FAIL'}${detail ? ` (${detail})` : ''}`);
  if (!ok) failed = true;
}

const full = ['--probe-layers', 'full', '--probe-unsupervised', '--probe-headless-unbudgeted'];
const page = (body) => `<!doctype html><body><script>onmessage = async ({data}) => { if (data.type !== 'start') return; ${body} };</script>`;
const worker = (body) => `onmessage = async ({data}) => { if (data.type !== 'start') return; ${body} };`;
const profiles = () => readdirSync(tmpdir()).filter((name) => name.startsWith('piframe-surface-'));
const said = (host) => host.messages().map((m) => m);

async function evaluate(host, code, command = 'evaluate') {
  host.lines.length = 0;
  host.send(`${command} ${code}`);
  const line = await host.until((l) => l.startsWith('evaluated=') || l.startsWith('gone='), 15000);
  if (!line?.startsWith('evaluated=')) return line;
  const value = JSON.parse(line.slice(10));
  return command === 'gesture' ? (value.result?.value ?? value.exceptionDetails?.exception?.description) : value;
}

// Files, storage and host objects, as each kind sees them.
const sentinel = join(tmpdir(), `piframe-probe-${process.pid}.txt`);
writeFileSync(sentinel, 'synthetic fixture');
const attempt = `const say = [];
  const tried = async (name, f) => { try { const v = await f(); say.push(name + ':' + v); } catch (e) { say.push(name + ':refused'); } };
  await tried('file-fetch', async () => (await (await fetch('${pathToFileURL(sentinel).href}')).text()).slice(0, 20));
  await tried('indexeddb', () => new Promise((yes, no) => { const r = indexedDB.open('x'); r.onsuccess = () => yes('opened'); r.onerror = () => no(); }));
  await tried('cache', async () => { await caches.open('x'); return 'opened'; });`;
for (const [kind, source] of [
  ['document', page(`${attempt}
    await tried('local-storage', () => { localStorage.setItem('a', 'b'); return 'written'; });
    await tried('cookie', () => { document.cookie = 'a=b'; return document.cookie || 'empty'; });
    await tried('host-objects', async () => { const o = chrome.webview.hostObjects; if (!o) return 'absent'; await o.anything.method(); return 'called'; });
    await tried('origin', () => location.origin + ' ' + self.origin);
    postMessage(say.join(';'));`)],
  ['canvas', worker(`${attempt}
    await tried('import-file', () => { importScripts('${pathToFileURL(sentinel).href}'); return 'loaded'; });
    await tried('dom', () => String(typeof document) + ' ' + String(typeof RTCPeerConnection) + ' ' + String(typeof chrome));
    await tried('origin', () => self.origin);
    postMessage(say.join(';'));`)],
]) {
  const host = open(kind, source, { args: full });
  await host.start();
  const line = await host.until((l) => l.startsWith('message '), 20000);
  const result = line ? JSON.parse(JSON.parse(line.slice(8))) : 'no answer';
  console.log(`${kind}: ${result}`);
  check(`${kind}.file`, result.includes('file-fetch:refused'));
  check(`${kind}.storage`, !/(written|opened)/.test(result));
  if (kind === 'document') check('document.host-objects', !result.includes('host-objects:called'));
  else check('canvas.no-document', result.includes('dom:undefined undefined'));
  await host.close();
}
unlinkSync(sentinel);

// What needs a click: the script is run as if the user had just clicked, with the visual focused.
{
  const listen = await listener(false);
  const host = open('document', page("postMessage('ran');"), { args: full });
  await host.start();
  host.send('clipboard-set sentinel');
  host.send('activate');
  await sleep(500);
  check('gesture.focused', (await evaluate(host, 'document.hasFocus()', 'gesture')) === true);
  await evaluate(host, "(() => { const i = document.body.appendChild(document.createElement('input')); i.type = 'file'; i.click(); return 1; })()", 'gesture');
  await sleep(2000);
  host.lines.length = 0;
  host.send('dialogs');
  const dialogs = await host.until((l) => l.startsWith('dialogs='), 5000);
  check('file-picker.none', dialogs === 'dialogs=0', dialogs);
  check('file-system-access', /Error/.test(await evaluate(host, "window.showOpenFilePicker ? showOpenFilePicker().then(() => 'opened', String) : 'Error: absent'", 'gesture')));
  for (const [name, code] of [
    ['geolocation', "new Promise((yes) => navigator.geolocation.getCurrentPosition(() => yes('granted'), (e) => yes('Error ' + e.code)))"],
    ['notifications', "Notification.requestPermission()"],
    ['camera', "navigator.mediaDevices ? navigator.mediaDevices.getUserMedia({video: true}).then(() => 'granted', String) : 'Error: absent'"],
    ['clipboard-read', "navigator.clipboard.readText().then((t) => 'read ' + t, String)"],
    ['credentials', "navigator.credentials.get({publicKey: {challenge: new Uint8Array(32)}}).then(() => 'granted', String)"],
  ]) {
    const result = await evaluate(host, code, 'gesture');
    check(`permission.${name}`, /Error|denied/.test(String(result)), String(result).slice(0, 90));
  }
  // A dialog would hold the script, so an answer shows there was none.
  check('dialog.alert-print', (await evaluate(host, "(() => { alert('x'); print(); return 'returned'; })()", 'gesture')) === 'returned');
  await evaluate(host, `(() => { const a = document.body.appendChild(document.createElement('a')); a.href = 'piframe-probe-unregistered:x'; a.click(); window.open('piframe-probe-unregistered:y'); return 1; })()`, 'gesture');
  await sleep(1000);
  check('scheme.page-kept', (await evaluate(host, 'document.body.childElementCount > 0', 'gesture')) === true);
  await evaluate(host, "(() => { const t = document.body.appendChild(document.createElement('textarea')); t.value = 'written by the visual'; t.select(); return document.execCommand('copy'); })()", 'gesture');
  const gone = await host.until((l) => l === 'gone=clipboard', 5000);
  check('clipboard.write-ends-the-visual', gone !== null);
  await host.exited;
  listen.close();
}

// Only the clipboard of this window station was touched.
{
  const host = open('document', page(''), { args: full });
  await host.start();
  host.send('clipboard-get');
  const left = await host.until((l) => l.startsWith('clipboard='), 5000);
  check('clipboard.emptied', left === 'clipboard=', left);
  await host.close();
}

// The browser resolves no name itself: the net log of a session with synthetic names holds no system or
// DNS client lookup, although it saw the request and the prefetch.
{
  const netLog = join(tmpdir(), `piframe-probe-${process.pid}-net.json`);
  const name = `piframe-${process.pid}.invalid`;
  const host = open('document', page(`const l = document.createElement('link'); l.rel = 'dns-prefetch'; l.href = '//prefetch-${name}'; document.head.appendChild(l);
    fetch('https://${name}/', {mode: 'no-cors'}).catch(() => {}); new WebSocket('wss://${name}/'); postMessage('ran');`), {
    args: ['--probe-layers', 'network', '--probe-net-log', netLog, ...full.slice(2)],
  });
  await host.start();
  await sleep(4000);
  await host.close();
  const log = readFileSync(netLog, 'utf8');
  const types = [...log.matchAll(/"(?:HOST_RESOLVER_SYSTEM_TASK|HOST_RESOLVER_DNS_TASK|DNS_TRANSACTION)":(\d+)/g)];
  const lookups = types.reduce((sum, [, type]) => sum + (log.match(new RegExp(`"type":${type}[,}]`, 'g'))?.length ?? 0), 0);
  check('dns.no-lookup', types.length > 0 && log.includes(name) && lookups === 0, `${lookups} lookups`);
  check('net.no-reputation-service', !/smartscreen/i.test(log.slice(log.indexOf('"events"'))));
  unlinkSync(netLog);
}

// The bridge: whatever is not a short string is handed on as something the client refuses.
for (const [name, body, expected] of [
  ['bridge.object', "chrome.webview.postMessage({type: 'ready'});", (m) => m.length === 1 && m[0] === ''],
  ['bridge.oversize', "postMessage('x'.repeat(1 << 22));", (m) => m.length === 1 && m[0].length === 16 * 1024 + 1],
  ['bridge.cycle', 'const a = {}; a.a = a; postMessage(a);', (m) => m.length === 1 && m[0] === ''],
  ['bridge.forged-wheel', "chrome.webview.postMessage('wheel:900');", (m) => m.length === 0],
]) {
  const host = open('document', page(body), { args: full });
  await host.start();
  await sleep(2000);
  check(name, expected(said(host)) && !host.lines.some((l) => l.startsWith('wheel=')), `${said(host).length} messages`);
  await host.close();
}

// Runaway work, with the supervisor and the job's budgets as shipped.
for (const [name, kind, source, reason, limit] of [
  ['runaway.document-loop', 'document', page("postMessage({type: 'ready'}); setTimeout(() => { for (;;); }, 500);"), 'unresponsive', 25000],
  ['runaway.canvas-loop', 'canvas', worker("postMessage({type: 'ready'}); setTimeout(() => { for (;;); }, 500);"), 'unresponsive', 25000],
  ['runaway.load-loop', 'document', '<!doctype html><script>for (;;);</script>', 'unresponsive', 25000],
  ['runaway.document-memory', 'document', page("const hold = []; const take = () => { if (hold.length >= 48) return; hold.push(new Uint8Array(16 << 20).fill(1)); setTimeout(take, 20); }; take();"), '(memory|process-failed)', 30000],
  ['runaway.canvas-memory', 'canvas', worker("const hold = []; const take = () => { if (hold.length >= 48) return; hold.push(new Uint8Array(16 << 20).fill(1)); setTimeout(take, 20); }; take();"), '(memory|process-failed)', 30000],
  ['runaway.flood', 'canvas', worker('for (let i = 0; i < 100000; i++) postMessage(String(i));'), 'flood', 15000],
]) {
  const host = open(kind, source, { args: ['--probe-layers', 'full'] });
  const started = Date.now();
  host.start();
  const gone = await host.until((l) => l.startsWith('gone='), limit);
  check(name, new RegExp(`^gone=${reason}$`).test(gone ?? ''), `${gone} after ${Date.now() - started} ms`);
  const exited = await Promise.race([host.exited.then(() => true), sleep(15000).then(() => false)]);
  check(`${name}.exits`, exited);
  if (!exited) host.child.kill();
}

// A canvas is told logical pixels and the scale to draw them sharply, at the start and after a resize.
{
  const source = `onmessage = ({data}) => { if (data.type === 'start' || data.type === 'resize') postMessage(data.type + ' ' + data.width + ' ' + typeof data.pixelRatio + ' ' + (data.pixelRatio > 0)); };`;
  const host = open('canvas', source, { args: full });
  await host.start();
  host.post({ type: 'resize', width: 300, height: 200 });
  await sleep(1500);
  const told = host.messages().map((m) => JSON.parse(m)).join(';');
  check('canvas.pixel-ratio', told === 'start 480 number true;resize 300 number true', told);
  await host.close();
}

// The input of a canvas is PiFrame's relay: pointer and keys as small messages inside the canvas, Tab and Esc never,
// and the wheel only for a visual that asked at the start and has the focus.
for (const asked of [false, true]) {
  const source = `onmessage = ({data}) => { if (data.type === 'start') postMessage({type: 'ready'${asked ? ', wheel: true' : ''}}); else if (['pointer', 'key', 'wheel'].includes(data.type)) postMessage(data); };`;
  const host = open('canvas', source, { args: full });
  await host.start();
  await host.until((l) => l.startsWith('message '), 10000);
  const input = async (method, params) => {
    host.lines.splice(0, host.lines.length, ...host.lines.filter((l) => !l.startsWith('evaluated=')));
    host.send(`devtools Input.${method} ${JSON.stringify(params)}`);
    await host.until((l) => l.startsWith('evaluated=') || l.startsWith('gone='), 10000);
    await sleep(150);
  };
  const heard = () => host.messages().map((m) => JSON.parse(m)).filter((m) => m.type !== 'ready');
  const mouse = (type, x, y, more = {}) => input('dispatchMouseEvent', { type, x, y, button: 'left', buttons: 1, ...more });
  const key = async (name, code, virtual) => {
    for (const type of ['keyDown', 'keyUp']) await input('dispatchKeyEvent', { type, key: name, code, windowsVirtualKeyCode: virtual });
  };
  const scroll = () => mouse('mouseWheel', 50, 60, { button: 'none', buttons: 0, deltaX: 0, deltaY: 120 });

  await scroll();
  const unfocused = heard().filter((m) => m.type === 'wheel');
  // The private window station gives no window the focus, which the relay asks the page about.
  host.send('activate');
  host.send('devtools Emulation.setFocusEmulationEnabled {"enabled":true}');
  await sleep(500);
  await mouse('mousePressed', 50, 60, { clickCount: 1 });
  await mouse('mouseMoved', 70, 80);
  await mouse('mouseReleased', 900, 700, { buttons: 0, clickCount: 1 });
  const pointer = heard().filter((m) => m.type === 'pointer').map((m) => `${m.phase}:${m.x},${m.y}`);
  const name = asked ? 'input.asked' : 'input.plain';
  check(`${name}.pointer`, pointer[0] === 'down:50,60' && pointer.includes('move:70,80') && pointer.at(-1) === 'up:480,320', pointer.join(' '));
  await scroll();
  const wheel = heard().filter((m) => m.type === 'wheel');
  await key('a', 'KeyA', 65);
  await key('Tab', 'Tab', 9);
  await key('Escape', 'Escape', 27);
  const keys = heard().filter((m) => m.type === 'key').map((m) => `${m.phase}:${m.key}`);
  check(`${name}.keys`, keys.join(' ') === 'down:a up:a', keys.join(' '));
  check(`${name}.wheel-unfocused`, unfocused.length === 0, JSON.stringify(unfocused));
  check(`${name}.wheel`, asked ? wheel.at(-1)?.deltaY === 120 : wheel.length === 0, JSON.stringify(wheel));
  await host.close();
}

// An uncaught error of a canvas program is reported as one.
for (const [name, source] of [['error.syntax', 'this is not a program'], ['error.thrown', "onmessage = () => { throw new Error('boom'); };"]]) {
  const host = open('canvas', source, { args: full });
  await host.start();
  const line = await host.until((l) => l.startsWith('message '), 10000);
  check(name, /"error"/.test(line ? JSON.parse(line.slice(8)) : ''), line);
  await host.close();
}

const processesOf = (pid) =>
  execFileSync('powershell', ['-NoProfile', '-Command', `$all = Get-CimInstance Win32_Process; $ids = @(${pid}); do { $next = @($all | Where-Object { $ids -contains $_.ParentProcessId -and $ids -notcontains $_.ProcessId } | ForEach-Object ProcessId); $ids += $next } while ($next.Count); ($ids | Select-Object -Skip 1) -join ','`], { encoding: 'utf8', env: { ...process.env, PSModulePath: '' } })
    .trim().split(',').filter(Boolean).map(Number);
const alive = (pid) => {
  try {
    process.kill(pid, 0);
    return true;
  } catch {
    return false;
  }
};

// A killed helper takes its browser with it, and the next helper removes its profile.
{
  const before = new Set(profiles());
  const host = open('canvas', worker('for (;;);'), { args: full });
  await host.start();
  await sleep(1000);
  const tree = processesOf(host.child.pid);
  const own = profiles().filter((p) => !before.has(p));
  host.child.kill();
  await host.exited;
  await sleep(3000);
  check('kill.tree', tree.length > 0 && !tree.some(alive), `${tree.length} browser processes`);
  check('kill.profile-left', own.length > 0);
  const next = open('canvas', worker(''), { args: full });
  await next.start();
  await next.close();
  check('kill.profile-removed', !own.some((p) => profiles().includes(p)));
  check('stop.profile-removed', profiles().length === 0, profiles().join(' '));
}

// A parent that dies closes the pipe, and the helper leaves with its browser. Detached, because
// Node would otherwise end the helper itself, which the app does not.
{
  const parent = spawn(process.execPath, ['-e', `const h = require('node:child_process').spawn(${JSON.stringify(probeExe)}, ${JSON.stringify(full)}, {stdio: ['pipe', 'pipe', 'ignore'], detached: true});
    h.stdout.on('data', (d) => { if (String(d).includes('loaded')) console.log(h.pid); });
    h.stdin.write('load ' + JSON.stringify({kind: 'canvas', source: 'for (;;);', title: 'x'}) + '\\n');
    setInterval(() => {}, 1000);`]);
  const pid = await new Promise((yes) => parent.stdout.once('data', (d) => yes(Number(String(d).trim()))));
  const tree = [pid, ...processesOf(pid)];
  parent.kill();
  await sleep(12000);
  check('parent-crash.tree', !tree.some(alive), `${tree.length} processes`);
  check('parent-crash.profile', profiles().length === 0, profiles().join(' '));
}

// A Runtime other than the one the self-test passed on runs nothing of the visual's.
for (const [kind, source] of [['document', "<!doctype html><script>postMessage('ran');</script>"], ['canvas', "postMessage('ran');"]]) {
  const host = open(kind, source, { args: [...full, '--expect-runtime', '0.0.0.0'] });
  const started = await host.start();
  await host.exited;
  check(`runtime-changed.${kind}`, !started && host.lines.includes('gone=runtime-changed') && host.messages().length === 0, host.lines.join(' '));
}

// The shipped helper has no switch that lifts a protection, and runs nothing outside PiFrame.
{
  const host = open('canvas', worker(''), { exe: shippedExe, args: ['--probe-layers', 'open', '--flutter-parent', String(process.pid)] });
  const gone = await host.until((l) => l.startsWith('gone='), 10000);
  check('shipped.needs-piframe', gone !== null, gone);
  await host.close();
  check('shipped.exists', existsSync(shippedExe));
}

console.log(failed ? 'boundaries=FAIL' : 'boundaries=pass');
process.exit(failed ? 1 : 0);
