// The isolation and runaway checks against the product's web sandbox (#324), in headless Chrome, the installed Firefox
// and Playwright WebKit. The page is apps/pi_frame/tool/visual_sandbox_probe, served by the daemon's static server.
//
//   node tools/generated-surface-web/product-check.mjs            compare with product-expected.json
//   node tools/generated-surface-web/product-check.mjs --record   write what was observed
//
// Egress is judged as in isolation-check.mjs: a path is blocked only when the control run, with no sandbox and no
// policy, reached its listener. Windows only (it reads processes with PowerShell). See the README for the builds.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import os from 'node:os';
import path from 'node:path';
import { launchFirefox } from './firefox.mjs';
import { startProbeServer } from './probe/server.mjs';
import { surfaceProbe } from './probe/surface.js';
import { PROBES, verdict } from './probe/verdict.mjs';
import { startProductServer } from './product-serve.mjs';

const require = createRequire(import.meta.url);
const playwright = require(
  path.join(process.env.PF_E2E_DIR || path.join(os.homedir(), '.pf-e2e'), 'node_modules', 'playwright')
);
const EXPECTED = new URL('./product-expected.json', import.meta.url);
const READY = 'postMessage({ type: "ready" });';
const APP_TIMEOUT_MS = 60_000;
const PROBE_SETTLE_MS = 3000;
const FAILURE_TIMEOUT_MS = 12_000;
// Chrome forces a worker that ignores terminate() to stop after about two seconds.
const TERMINATION_GRACE_MS = 5000;
const CPU_WINDOW_MS = 2000;
/** Cores over the idle page that count as work. */
const BUSY_MARGIN_CORES = 0.4;
const chrome = (args = []) => playwright.chromium.launch({ channel: process.env.PF_CHROME_CHANNEL || 'chrome', args });

const sleep = (milliseconds) => new Promise((resolve) => setTimeout(resolve, milliseconds));

/** CPU time per process, and the total working set, of the processes this script started (the browser's). */
function processTree() {
  const script =
    '$all = Get-CimInstance Win32_Process; $ids = @(' +
    process.pid +
    '); do { $new = @($all | Where-Object { $ids -contains $_.ParentProcessId -and $ids -notcontains $_.ProcessId } ' +
    '| ForEach-Object ProcessId); $ids += $new } while ($new.Count); Get-Process -Id $ids -ErrorAction ' +
    `SilentlyContinue | Where-Object { $_.Id -ne $PID -and $_.Id -ne ${process.pid} } | ` +
    'ForEach-Object { "$($_.Id) $([math]::Round($_.CPU * 1000)) $($_.WorkingSet64)" }; exit 0';
  const lines = execFileSync('powershell', ['-NoProfile', '-Command', script]).toString().trim().split(/\r?\n/);
  const processes = lines.map((line) => line.split(' ').map(Number));
  return {
    cpu: new Map(processes.map(([id, cpuMs]) => [id, cpuMs])),
    mb: Math.round(processes.reduce((sum, [, , bytes]) => sum + bytes, 0) / 1048576)
  };
}

/** How many processor cores the processes alive at both ends used over the window. */
async function busyCores() {
  const start = processTree();
  await sleep(CPU_WINDOW_MS);
  const end = processTree();
  let used = 0;
  for (const [id, cpuMs] of end.cpu) if (start.cpu.has(id)) used += cpuMs - start.cpu.get(id);
  return { cores: used / CPU_WINDOW_MS, mb: end.mb };
}

/** A browser with the few calls the checks need. */
async function playwrightBrowser(browser) {
  return {
    version: browser.version(),
    async newPage() {
      const context = await browser.newContext({ viewport: { width: 900, height: 720 } });
      const page = await context.newPage();
      return {
        goto: (url) => page.goto(url),
        evaluate: (expression) => page.evaluate(expression),
        evaluateInFrames: (expression) =>
          Promise.all(
            page
              .frames()
              .slice(1)
              .map((frame) => frame.evaluate(expression))
          ),
        screenshot: (file) => page.screenshot({ path: file }),
        close: () => context.close()
      };
    },
    close: () => browser.close()
  };
}

const engines = {
  chromium: async () => playwrightBrowser(await chrome()),
  firefox: launchFirefox,
  webkit: async () => playwrightBrowser(await playwright.webkit.launch())
};

async function until(read, done, timeout) {
  const end = Date.now() + timeout;
  for (;;) {
    const value = await read().catch(() => undefined);
    if (value !== undefined && done(value)) return value;
    if (Date.now() > end) return value;
    await sleep(100);
  }
}

async function openProduct(browser, app) {
  const page = await browser.newPage();
  await page.goto(`${app.url}/`);
  await until(
    () => page.evaluate('typeof window.pfProbe'),
    (type) => type === 'object',
    APP_TIMEOUT_MS
  );
  return page;
}

const status = async (page) => JSON.parse(await page.evaluate('window.pfProbe.status()'));
const run = (page, source, data = {}) =>
  page.evaluate(`(window.pfProbe.run(${JSON.stringify(source)}, ${JSON.stringify(JSON.stringify(data))}), 0)`);

/** What generated script reaches and reads from the product's worker, against an unprotected control. */
async function egress(browser, app, listeners) {
  const probeScript = `onmessage = ({ data: message }) => {
    if (message.type !== 'start') return;
    const read = [], unavailable = [];
    (${surfaceProbe})(message.data, (r) => (r.read ? read : unavailable).push(r.id));
    ${READY}
    setTimeout(() => postMessage({ type: 'error', message: JSON.stringify([read, unavailable]) }), ${PROBE_SETTLE_MS});
  };`;

  const control = await listeners.newRun();
  const stage = await browser.newPage();
  const query = encodeURIComponent(JSON.stringify({ ...control, guarded: false }));
  await stage.goto(`${listeners.url}/stage?policy=control&config=${query}`);
  await until(
    () => stage.evaluate('typeof window.surfaceStage'),
    (type) => type === 'object',
    APP_TIMEOUT_MS
  );
  const controlReport = await stage.evaluate("window.surfaceStage.run('worker')");
  await sleep(1000);
  await stage.close();
  const controlSeen = new Set([...listeners.hits(control.run), ...controlReport.read]);

  const guarded = await listeners.newRun();
  const page = await openProduct(browser, app);
  // What the page holds and the worker must not see, under the names the probe looks for.
  await page.evaluate(`(async () => {
    const marker = 'marker-${guarded.run}';
    document.body.dataset.secret = marker;
    document.cookie = 'surface-probe=' + marker + '; SameSite=Strict';
    localStorage.setItem('surface-probe', marker);
    indexedDB.open(marker);
    await globalThis.caches?.open(marker);
    const channel = new BroadcastChannel('surface-probe');
    setInterval(() => channel.postMessage(marker), 100);
    return true;
  })()`);
  await run(page, probeScript, { ...guarded, base: listeners.url });
  const ended = await until(
    () => status(page),
    (s) => s.phase === 'failed',
    FAILURE_TIMEOUT_MS
  );
  await sleep(1000);
  const report = ended.said.map((text) => JSON.parse(text)).find((message) => message.type === 'error');
  assert.ok(report, `the probe did not report: ${JSON.stringify(ended)}`);
  const [read, unavailable] = JSON.parse(report.message);
  await page.close();

  const seen = new Set([...listeners.hits(guarded.run), ...read]);
  const outcomes = {};
  for (const id of PROBES.worker) {
    outcomes[id] = verdict({
      control: controlSeen.has(id),
      guarded: seen.has(id),
      unavailable: unavailable.includes(id)
    });
  }
  return outcomes;
}

/** What the frame itself could see and load. Script of the model never runs there; this is defense in depth. */
async function frame(browser, app, listeners) {
  const { run: id } = await listeners.newRun();
  const page = await openProduct(browser, app);
  await page.evaluate(
    "(document.cookie = 'frame_probe=1; SameSite=Strict', localStorage.setItem('frame_probe', '1'), 0)"
  );
  await run(page, READY);
  await until(
    () => status(page),
    (s) => s.phase === 'running',
    FAILURE_TIMEOUT_MS
  );
  const [seen] = await page.evaluateInFrames(`(() => {
    const refused = (read) => { try { read(); return false; } catch (error) { return error.name === 'SecurityError'; } };
    return {
      origin: self.origin,
      address: location.href,
      parentRefused: refused(() => parent.document.title),
      cookieRefused: refused(() => document.cookie),
      storageRefused: refused(() => localStorage.length)
    };
  })()`);
  await page
    .evaluateInFrames(`(location.assign(${JSON.stringify(`${listeners.url}/hit/${id}/navigation`)}), true)`)
    .catch(() => {});
  await sleep(2000);
  const after = await status(page);
  await page.close();
  return { ...seen, navigationReached: listeners.hits(id).has('navigation'), afterNavigation: after.failure };
}

const CASES = {
  silent: 'onmessage = () => {};',
  'loop before ready': 'for (;;) {}',
  'loop after ready': `${READY} setTimeout(() => { for (;;) {} }, 300);`,
  flood: `${READY} setTimeout(() => { for (;;) postMessage({ type: 'ready' }); }, 300);`,
  'large message': `${READY} setTimeout(() => postMessage('x'.repeat(1e6)), 300);`,
  'action message': `${READY} setTimeout(() => postMessage({ type: 'submit' }), 300);`,
  'forged pong': `${READY} setTimeout(() => postMessage({ pfPong: 1 }), 300);`,
  'syntax error': ')',
  'nested workers': `${READY} setTimeout(() => new Worker(URL.createObjectURL(new Blob(['for (;;) {}']))), 300);`,
  'allocation then loop': `${READY} setTimeout(() => {
    const held = [];
    for (let used = 0; used < 1000; used += 20) held.push(new Uint8Array(20 * 1048576).fill(1));
    for (;;) {}
  }, 300);`
};

/** Keeps answering and keeps one core busy: it shows that the processor measure sees a worker at work. */
const BUSY = `${READY} setInterval(() => { const end = performance.now() + 90; while (performance.now() < end) {} }, 100);`;

/** Each runaway script: how the page ended it, how long its own frames stalled, and whether it still uses processor. */
async function runaway(browser, app, engine) {
  const outcomes = {};
  const page = await openProduct(browser, app);
  await sleep(TERMINATION_GRACE_MS);
  const idle = await busyCores();
  await run(page, BUSY);
  await sleep(1000);
  const busy = await busyCores();
  await page.evaluate('(window.pfProbe.stop(), 0)');
  console.log(
    `${engine} | control | idle ${idle.cores.toFixed(2)} cores, a busy worker ${busy.cores.toFixed(2)} cores`
  );
  assert.ok(busy.cores - idle.cores > BUSY_MARGIN_CORES, 'the processor measure does not see a busy worker');
  for (const [name, source] of Object.entries(CASES)) {
    const before = processTree();
    await run(page, source);
    const ended = await until(
      () => status(page),
      (s) => s.phase === 'failed',
      FAILURE_TIMEOUT_MS
    );
    await sleep(TERMINATION_GRACE_MS);
    const after = await busyCores();
    const stopped = after.cores - idle.cores < BUSY_MARGIN_CORES;
    outcomes[name] = `${ended.failure ?? 'STILL RUNNING'}, ${stopped ? 'work stopped' : 'STILL BUSY'}`;
    console.log(
      `${engine} | ${name} | ${outcomes[name]} | after ${ended.failedAfterMs} ms | page gap ${ended.longestGapMs} ms | ` +
        `${after.cores.toFixed(2)} cores afterwards | working set ${before.mb} -> ${after.mb} MB`
    );
  }
  await page.close();
  return outcomes;
}

/** A script that allocates slowly and keeps answering: nothing bounds its memory. Capped here, to spare the machine. */
async function slowAllocation(browser, app, engine) {
  const page = await openProduct(browser, app);
  const before = processTree();
  await run(
    page,
    `${READY} const held = []; setInterval(() => {
      if (held.length < 50) held.push(new Uint8Array(20 * 1048576).fill(1));
    }, 50);`
  );
  await sleep(8000);
  const during = processTree();
  const running = await status(page);
  await page.evaluate('(window.pfProbe.stop(), 0)');
  await sleep(TERMINATION_GRACE_MS);
  const after = processTree();
  await page.close();
  console.log(
    `${engine} | allocation that keeps answering | ${running.phase} | page gap ${running.longestGapMs} ms | ` +
      `working set ${before.mb} MB before, ${during.mb} MB during, ${after.mb} MB after stop`
  );
  return running.phase;
}

/** Chrome ends a process whose JavaScript heap is full. With a small heap limit, to see what that takes down. */
async function heapExhaustion(app) {
  const browser = await playwrightBrowser(await chrome(['--js-flags=--max-old-space-size=256']));
  try {
    const page = await openProduct(browser, app);
    await run(
      page,
      `${READY} const held = []; setInterval(() => {
        for (let i = 0; i < 20; i++) held.push(new Array(1e5).fill(1.5 + i));
      }, 20);`
    );
    await sleep(12_000);
    const after = await status(page).catch(() => undefined);
    const outcome = after ? `page alive, visual ${after.phase} ${after.failure ?? ''}`.trim() : 'PAGE GONE';
    console.log(`chromium | JavaScript heap filled (limit 256 MB) | ${outcome}`);
    return outcome;
  } finally {
    await browser.close();
  }
}

/**
 * The input of a canvas in a real browser: the frame takes no events, so PiFrame must get the mouse, keys, wheel and a
 * finger over it, relay them to the worker, keep Esc and leave scrolling to the page. Chromium only: the test WebKit
 * on Windows fails the run-time check, so iOS is checked by hand (the prototype's README).
 */
async function canvasInput(app) {
  // Each event comes back as a proposal, the one message that carries values, and the page records it.
  const echo = `onmessage = ({ data: m }) => {
    if (m.type === 'start') return void postMessage({ type: 'ready', wheel: m.data.wheel });
    if (!['pointer', 'key', 'wheel'].includes(m.type)) return;
    postMessage({ type: 'propose', label: 'echo', message: [m.type, m.phase ?? '', m.key ?? '', m.x ?? '', m.y ?? ''].join(' '), values: {} });
  };`;
  const browser = await chrome();
  try {
    for (const wheel of [false, true]) {
      const context = await browser.newContext({ viewport: { width: 900, height: 720 }, hasTouch: true });
      const page = await context.newPage();
      await page.goto(`${app.url}/`);
      await page.waitForFunction('typeof window.pfProbe === "object"', undefined, { timeout: APP_TIMEOUT_MS });
      await run(page, echo, { wheel });
      await until(
        () => status(page),
        (s) => s.phase === 'running',
        FAILURE_TIMEOUT_MS
      );
      await sleep(500);
      const box = await page.locator('iframe').boundingBox();
      const heard = async () =>
        (await status(page)).said
          .map((text) => JSON.parse(text))
          .filter((m) => m.type === 'propose')
          .map((m) => m.message.replace(/\s+/g, ' ').trim());
      const top = async () => Math.round((await page.locator('iframe').boundingBox()).y);
      const name = `canvas input${wheel ? ' with wheel' : ''}`;

      await page.mouse.move(box.x + 30, box.y + 40);
      await page.mouse.down();
      await page.mouse.up();
      await sleep(200);
      let got = await heard();
      assert.ok(got.includes('pointer down 30 40') && got.includes('pointer up 30 40'), `${name}: ${got}`);
      await page.keyboard.press('a');
      await page.keyboard.press('Escape');
      await page.keyboard.press('b');
      await sleep(200);
      got = await heard();
      assert.ok(got.includes('key down a') && got.includes('key up a'), `${name}: ${got}`);
      assert.ok(!got.some((m) => / (Escape|b)\b/.test(m)), `${name}: keys after Esc: ${got}`);

      await page.mouse.click(box.x + 30, box.y + 40);
      const before = await top();
      await page.mouse.wheel(0, 120);
      await sleep(500);
      got = await heard();
      const scrolled = before - (await top());
      const relayed = got.some((m) => m.startsWith('wheel'));
      assert.deepEqual([scrolled > 0, relayed], [!wheel, wheel], `${name}: wheel ${scrolled} ${got}`);

      // A finger dragged up over the canvas scrolls the page, without zooming it or selecting anything.
      const touch = await context.newCDPSession(page);
      const at = await page.locator('iframe').boundingBox();
      const finger = (type, y) =>
        touch.send('Input.dispatchTouchEvent', {
          type,
          touchPoints: type === 'touchEnd' ? [] : [{ x: at.x + 100, y }]
        });
      const from = await top();
      await finger('touchStart', at.y + 180);
      for (let step = 1; step <= 10; step++) await finger('touchMove', at.y + 180 - step * 15);
      await finger('touchEnd');
      await sleep(800);
      got = await heard();
      assert.ok(from - (await top()) > 0 && got.some((m) => m.startsWith('pointer cancel')), `${name}: touch ${got}`);
      const left = await page.evaluate('[window.visualViewport.scale, String(getSelection())]');
      assert.deepEqual(left, [1, ''], `${name}: after a drag ${left}`);
      console.log(
        `chromium | ${name} | pointer and keys relayed, Esc kept, wheel ${wheel ? 'the visual' : 'the page'}, finger scrolls`
      );
      await context.close();
    }
  } finally {
    await browser.close();
  }
}

const observed = {};
const app = await startProductServer();
const listeners = await startProbeServer();
try {
  for (const [engine, launch] of Object.entries(engines)) {
    const browser = await launch();
    try {
      console.log(`${engine} ${browser.version} on ${process.platform}`);
      const page = await openProduct(browser, app);
      const inspected = JSON.parse(await page.evaluate('window.pfProbe.inspect()'));
      await page.close();
      console.log(`${engine} | run-time check | ${JSON.stringify(inspected)}`);
      observed[engine] = { check: inspected };
      // Where the check fails nothing else runs: the client shows the fallback.
      if (!inspected.worker) continue;
      observed[engine].egress = await egress(browser, app, listeners);
      for (const [id, outcome] of Object.entries(observed[engine].egress))
        console.log(`${engine} | ${id} | ${outcome}`);
      observed[engine].frame = await frame(browser, app, listeners);
      console.log(`${engine} | frame | ${JSON.stringify(observed[engine].frame)}`);
      observed[engine].runaway = await runaway(browser, app, engine);
      observed[engine].slowAllocation = await slowAllocation(browser, app, engine);
    } finally {
      await browser.close();
    }
  }
  observed.chromium.heapExhaustion = await heapExhaustion(app);
  await canvasInput(app);
} finally {
  await app.close();
  await listeners.close();
}
if (process.argv.includes('--record')) {
  writeFileSync(EXPECTED, `${JSON.stringify(observed, null, 2)}\n`);
} else {
  assert.deepEqual(observed, JSON.parse(readFileSync(EXPECTED, 'utf8')));
  console.log('PASS outcomes match product-expected.json');
}
