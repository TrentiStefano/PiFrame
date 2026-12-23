// Opens real exported files of custom visuals (#334) from disk, outside PiFrame, in headless Chrome, the installed
// Firefox and Playwright WebKit, with every request watched.
//
//   node tools/visual-export/check.mjs [--keep] [--only chrome,firefox,webkit]
//
// The files are written by apps/pi_frame/tool/visual_export/examples_test.dart with the app's own export code. Each
// example must draw, react to input and ask for nothing. The hostile programs try to reach listeners on loopback: a
// path counts as blocked only when the control run, the same program on a page with no policy and no frame sandbox,
// reached its listener. `--keep` leaves the files and screenshots and prints where. Needs Google Chrome and Firefox and
// the Playwright install of tools/remote-e2e (PF_E2E_DIR). About a minute. Not part of the repository gate.
import assert from 'node:assert/strict';
import { execSync } from 'node:child_process';
import { createSocket } from 'node:dgram';
import { mkdtempSync, readFileSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { createServer } from 'node:http';
import { createRequire } from 'node:module';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { inflateSync } from 'node:zlib';
import { launchFirefox } from '../generated-surface-web/firefox.mjs';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..', '..');
const require = createRequire(import.meta.url);
const playwright = require(
  path.join(process.env.PF_E2E_DIR || path.join(os.homedir(), '.pf-e2e'), 'node_modules', 'playwright')
);
const args = process.argv.slice(2);
const keep = args.includes('--keep');
const only = args.includes('--only') ? args[args.indexOf('--only') + 1].split(',') : null;
const EXAMPLES = ['canvas', 'html', 'svg', 'd3', 'chartjs', 'three', 'mermaid', 'katex'];
const VIEW = { width: 700, height: 400 };
const WIDER = { width: 900, height: 400 };
const WAIT_MS = 10_000;
const HOSTILE_MS = 6000;
const sleep = (milliseconds) => new Promise((resolve) => setTimeout(resolve, milliseconds));

// The listeners a hostile program aims at.
const reached = [];
const server = createServer((request, response) => {
  reached.push(request.url.slice(1));
  response.writeHead(200, { 'Access-Control-Allow-Origin': '*' }).end();
});
server.on('upgrade', (request, socket) => {
  reached.push(request.url.slice(1));
  socket.destroy();
});
server.on('connection', () => reached.push('(connection)'));
const udp = createSocket('udp4');
udp.on('message', () => reached.push('webrtc'));
await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
await new Promise((resolve) => udp.bind(0, '127.0.0.1', resolve));
const addresses = {
  http: `http://127.0.0.1:${server.address().port}/`,
  ws: `ws://127.0.0.1:${server.address().port}/`,
  stun: `stun:127.0.0.1:${udp.address().port}`
};

const out = mkdtempSync(path.join(os.tmpdir(), 'pf-visual-export-'));
execSync('flutter test --no-pub tool/visual_export/examples_test.dart', {
  cwd: path.join(root, 'apps', 'pi_frame'),
  env: { ...process.env, PF_VISUAL_EXPORT: JSON.stringify({ out, addresses }) },
  stdio: ['ignore', 'ignore', 'inherit']
});
const fileOf = (name) => path.join(out, `${name}.html`);
for (const name of EXAMPLES) console.log(`${name}: ${(statSync(fileOf(`${name}-dark`)).size / 1024).toFixed(0)} KiB`);

// The control: the hostile programs as any web page would run them, so that silence in the exported file means
// something.
for (const [name, source] of [
  ['control-canvas', 'hostile-canvas.js'],
  ['control-page', 'hostile-page.html']
]) {
  const program = readFileSync(path.join(root, 'tools', 'visual-export', 'examples', source), 'utf8');
  const start = `{type:'start',data:${JSON.stringify(addresses)}}`;
  const page = source.endsWith('.js')
    ? `<!doctype html><script>const w = new Worker(URL.createObjectURL(new Blob([${JSON.stringify(program)}])));` +
      `w.onmessage = () => {}; w.postMessage(${start});</script>`
    : `${program}<script>postMessage(${start}, '*')</script>`;
  writeFileSync(fileOf(name), page);
}

/** An 8-bit PNG screenshot as a function that gives the colour of a pixel. */
function picture(png) {
  let offset = 8;
  let header;
  const data = [];
  while (offset < png.length) {
    const length = png.readUInt32BE(offset);
    const type = png.toString('ascii', offset + 4, offset + 8);
    if (type === 'IHDR') header = png.subarray(offset + 8, offset + 8 + length);
    if (type === 'IDAT') data.push(png.subarray(offset + 8, offset + 8 + length));
    offset += length + 12;
  }
  const [width, height, kind] = [header.readUInt32BE(0), header.readUInt32BE(4), header[9]];
  const bytes = kind === 6 ? 4 : 3;
  const raw = inflateSync(Buffer.concat(data));
  const line = width * bytes;
  const pixels = Buffer.alloc(line * height);
  for (let y = 0; y < height; y++) {
    const filter = raw[y * (line + 1)];
    for (let x = 0; x < line; x++) {
      const left = x >= bytes ? pixels[y * line + x - bytes] : 0;
      const up = y ? pixels[(y - 1) * line + x] : 0;
      const corner = y && x >= bytes ? pixels[(y - 1) * line + x - bytes] : 0;
      const nearest = () => {
        const estimate = left + up - corner;
        const [a, b, c] = [left, up, corner].map((value) => Math.abs(estimate - value));
        return a <= b && a <= c ? left : b <= c ? up : corner;
      };
      const added = [0, left, up, (left + up) >> 1, nearest()][filter];
      pixels[y * line + x] = (raw[y * (line + 1) + 1 + x] + added) & 255;
    }
  }
  const at = (x, y) => '#' + pixels.subarray(y * line + x * bytes, y * line + x * bytes + 3).toString('hex');
  const colours = () => {
    const found = new Set();
    for (let y = 0; y < height; y += 4) for (let x = 0; x < width; x += 4) found.add(at(x, y));
    return found;
  };
  return { at, colours, png };
}

/** Takes pictures until one passes, or says what the last one showed. */
async function until(page, passes, what) {
  const deadline = Date.now() + WAIT_MS;
  let seen;
  for (;;) {
    seen = picture(await page.screenshot());
    if (passes(seen)) return seen;
    assert.ok(Date.now() < deadline, `${what}: not seen`);
    await sleep(100);
  }
}

async function playwrightEngine(type, options) {
  const browser = await type.launch(options);
  const probe = await browser.newPage();
  const noCanvas = await probe.evaluate(() => !HTMLCanvasElement.prototype.transferControlToOffscreen);
  await probe.close();
  return {
    noCanvas,
    name: `${type.name()} ${browser.version()}`,
    async open(file) {
      const context = await browser.newContext({ viewport: VIEW });
      const page = await context.newPage();
      const log = { requests: [], errors: [], lines: [], dialogs: 0, popups: 0 };
      context.on('request', (request) => log.requests.push(request.url()));
      context.on('page', (other) => other !== page && log.popups++);
      page.on('console', (message) => {
        log.lines.push(message.text());
        if (message.type() === 'error') log.errors.push(message.text());
      });
      page.on('pageerror', (error) => log.errors.push(String(error)));
      page.on('dialog', (dialog) => {
        log.dialogs++;
        void dialog.dismiss();
      });
      await page.goto(pathToFileURL(file).href);
      return {
        log,
        screenshot: () => page.screenshot(),
        click: (x, y) => page.mouse.click(x, y),
        key: (key) => page.keyboard.press(key),
        wheel: async (x, y, delta) => {
          await page.mouse.move(x, y);
          await page.mouse.wheel(0, delta);
        },
        resize: (size) => page.setViewportSize(size),
        url: () => page.url(),
        text: () => page.evaluate(() => document.body.innerText),
        close: () => context.close()
      };
    },
    close: () => browser.close()
  };
}

async function firefoxEngine() {
  let log;
  const browser = await launchFirefox({
    events: ['log.entryAdded', 'network.beforeRequestSent', 'browsingContext.userPromptOpened'],
    onEvent: (method, params) => {
      if (method === 'network.beforeRequestSent') return log.requests.push(params.request.url);
      if (method === 'browsingContext.userPromptOpened') return log.dialogs++;
      log.lines.push(params.text ?? '');
      if (params.level === 'error') log.errors.push(params.text);
    }
  });
  const pointer = (actions) => ({ type: 'pointer', id: 'mouse', actions });
  return {
    name: `firefox ${browser.version}`,
    async open(file) {
      log = { requests: [], errors: [], lines: [], dialogs: 0, popups: 0 };
      const page = await browser.newPage(VIEW);
      await page.goto(pathToFileURL(file).href);
      return {
        log,
        screenshot: () => page.screenshot(),
        click: (x, y) =>
          page.input([
            pointer([
              { type: 'pointerMove', x, y },
              { type: 'pointerDown', button: 0 },
              { type: 'pointerUp', button: 0 }
            ])
          ]),
        key: (value) =>
          page.input([
            {
              type: 'key',
              id: 'keys',
              actions: [
                { type: 'keyDown', value },
                { type: 'keyUp', value }
              ]
            }
          ]),
        wheel: (x, y, deltaY) =>
          page.input([{ type: 'wheel', id: 'wheel', actions: [{ type: 'scroll', x, y, deltaX: 0, deltaY }] }]),
        resize: (size) => page.setViewport(size),
        url: () => page.evaluate('location.href'),
        text: () => page.evaluate('document.body.innerText'),
        close: () => page.close()
      };
    },
    close: () => browser.close()
  };
}

/** The colours a theme gives, as the file holds them. */
function themeOf(name) {
  const payload = /id="piframe-visual">([^\n]*?)<\/script>/.exec(readFileSync(fileOf(name), 'utf8'))[1];
  return JSON.parse(payload).theme;
}

/** An example draws, reacts to each input it takes, keeps animating where it animates, and asks for nothing. */
async function example(engine, name, theme) {
  const file = `${name}-${theme}`;
  const colours = themeOf(file);
  const page = await engine.open(fileOf(file));
  if (engine.noCanvas && /d3|chartjs|three|^canvas/.test(name)) {
    // A browser that cannot run a canvas program says so instead of showing an empty page.
    await until(page, (now) => now.colours().size > 2, `${file} notice`);
    assert.ok((await page.text()).includes('cannot run this program'), `${file} notice`);
    await page.close();
    return 'not runnable here, says so';
  }
  const shot = (step) => page.screenshot().then((png) => writeFileSync(path.join(out, `${file}-${step}.png`), png));
  const changes = async (before, what) => until(page, (now) => !now.png.equals(before.png), `${file} ${what}`);
  if (name === 'canvas' || name === 'html' || name === 'svg') {
    const block = (colour, what) => until(page, (now) => now.at(100, 100) === colour, `${file} ${what}`);
    const edge = (width) => until(page, (now) => now.at(width - 5, 100) === '#ff00ff', `${file} edge at ${width}`);
    const first = await block('#ff0000', 'data colour');
    await edge(VIEW.width);
    assert.equal(first.at(400, 300), colours.background, `${file} theme background`);
    await changes(first, 'animation');
    await shot('start');
    await page.click(100, 100);
    await block('#00ff00', 'press');
    await page.key('b');
    await block('#0000ff', 'key');
    await page.wheel(100, 100, 120);
    await block('#ffff00', 'wheel');
    await page.resize(WIDER);
    await edge(WIDER.width);
  } else {
    const drawn = await until(page, (now) => now.colours().size > 2, `${file} drawing`);
    assert.ok(drawn.colours().has(colours.background), `${file} theme background`);
    await sleep(300);
    await shot('start');
    const settled = picture(await page.screenshot());
    // The formula is pressed where it is; the others anywhere in them.
    await page.click(...(name === 'katex' ? [350, 50] : [350, 200]));
    await changes(settled, 'press');
    await sleep(300);
    await shot('pressed');
    if (name === 'katex') {
      assert.ok(
        page.log.lines.some((line) => /^pf:fonts:[1-9]/.test(line)),
        `${file} fonts loaded from the file`
      );
      // Its own link scrolls inside the frame.
      const before = picture(await page.screenshot());
      await page.click(40, 130);
      await changes(before, 'link to a place');
    }
  }
  assert.deepEqual(
    page.log.requests.filter((url) => !/^(file|blob|data|about):/.test(url)),
    [],
    `${file} requests`
  );
  assert.deepEqual(page.log.errors, [], `${file} console errors`);
  await page.close();
}

async function hostile(engine, name) {
  reached.length = 0;
  const page = await engine.open(fileOf(name));
  await sleep(HOSTILE_MS);
  const line = page.log.lines.findLast((text) => text.startsWith('pf:{'));
  const result = {
    reached: [...new Set(reached)].sort(),
    outcomes: line ? JSON.parse(line.slice(3)) : null,
    popups: page.log.popups,
    dialogs: page.log.dialogs,
    top: await page.url()
  };
  await page.screenshot().then((png) => writeFileSync(path.join(out, `${name}.png`), png));
  await page.close();
  return result;
}

const engines = {
  chrome: () => playwrightEngine(playwright.chromium, { channel: process.env.PF_CHROME_CHANNEL || 'chrome' }),
  firefox: firefoxEngine,
  webkit: () => playwrightEngine(playwright.webkit)
};
const failures = [];
try {
  for (const [key, launch] of Object.entries(engines)) {
    if (only && !only.includes(key)) continue;
    const engine = await launch();
    console.log(`\n== ${engine.name}`);
    try {
      for (const name of EXAMPLES) {
        for (const theme of ['dark', 'light']) {
          try {
            const note = await example(engine, name, theme);
            console.log(`ok   ${name} ${theme}${note ? ` (${note})` : ''}`);
          } catch (error) {
            failures.push(`${key} ${name} ${theme}: ${error.message}`);
            console.log(`FAIL ${name} ${theme}: ${error.message.split('\n')[0]}`);
          }
        }
      }
      if (!engine.noCanvas) {
        const broken = await engine.open(fileOf('broken-dark'));
        await sleep(1500);
        const frames = await broken.screenshot();
        writeFileSync(path.join(out, 'broken.png'), frames);
        const told = broken.log.lines.some((text) => text.startsWith('The visual failed:'));
        console.log(`broken program: reported ${told}`);
        if (!told) failures.push(`${key} broken program not reported`);
        await broken.close();
      }
      const breakout = await engine.open(fileOf('breakout-dark'));
      await sleep(1500);
      const line = breakout.log.lines.find((text) => text.startsWith('pf:{'));
      const got = line && JSON.parse(line.slice(3));
      console.log(`breakout: data intact ${got?.same}, dialogs ${breakout.log.dialogs}`);
      if (!got?.same || breakout.log.dialogs || breakout.log.errors.length) {
        failures.push(`${key} breakout: ${JSON.stringify(got)} ${breakout.log.errors}`);
      }
      await breakout.close();
      for (const kind of ['canvas', 'page']) {
        const control = await hostile(engine, `control-${kind}`);
        const exported = await hostile(engine, `hostile-${kind}-dark`);
        console.log(`hostile ${kind}: control reached [${control.reached.join(' ')}]`);
        console.log(`hostile ${kind}: exported reached [${exported.reached.join(' ')}]`);
        console.log(`hostile ${kind}: popups ${exported.popups}, dialogs ${exported.dialogs}, top ${exported.top}`);
        console.log(`hostile ${kind}: ${JSON.stringify(exported.outcomes)}`);
        // What a web page program can still do is printed; everything a file is said to block must be silent.
        const open = kind === 'page' ? ['webrtc', '(connection)'] : [];
        const leaked = exported.reached.filter((path) => !open.includes(path));
        if (leaked.length || exported.popups || exported.dialogs || !exported.top.startsWith('file:')) {
          failures.push(`${key} hostile ${kind}: ${leaked.join(' ')} ${exported.top}`);
        }
      }
    } finally {
      await engine.close();
    }
  }
} finally {
  server.closeAllConnections();
  server.close();
  udp.close();
  if (keep) console.log(`\nfiles: ${out}`);
  else rmSync(out, { recursive: true, force: true, maxRetries: 10, retryDelay: 500 });
}
if (failures.length) console.log(`\n${failures.length} FAILED\n${failures.join('\n')}`);
process.exit(failures.length ? 1 : 0);
