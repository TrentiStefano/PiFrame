// Measures launch and session-open times of the phone web app on emulated iPhones, behind a simulated tunnel, then
// the frames of pane switches while a reply streams from the fake Pi.
// A report, not a gate: the numbers come from the app's own timing marks in the daemon log (client.reportTimings,
// PCP spec 4.6), so they compare builds on this machine; they are not iPhone numbers. See README.md.
import fs from 'node:fs';
import path from 'node:path';
import { HOST, PROXY_PORT, REPO, createRemoteEnv, deviceProfile, playwright } from './remote-env.mjs';

const DEVICES = (process.env.PF_MEASURE_DEVICES || 'iPhone 12,iPhone 18 Pro,iPhone 18 Pro Max')
  .split(',')
  .map((d) => d.trim())
  .filter(Boolean);
/** The simulated tunnel. The defaults are an assumption, not a measurement: adjust them to your own link. */
const LINK = {
  rttMs: Number(process.env.PF_MEASURE_RTT_MS ?? 80),
  downMbps: Number(process.env.PF_MEASURE_DOWN_MBPS ?? 20),
  upMbps: Number(process.env.PF_MEASURE_UP_MBPS ?? 5)
};
/** How long to wait for the app's timing line after a launch or a tap. */
const TIMING_TIMEOUT_MS = Number(process.env.PF_MEASURE_TIMEOUT_MS ?? 60_000);
const LOG_POLL_MS = 250;
/** Settle time after a launch report, so the welcome view has finished drawing before it is tapped. */
const SETTLE_MS = 1500;
/** Runs per device; the table shows the median of each value. */
const RUNS = Number(process.env.PF_MEASURE_RUNS ?? 3);
/**
 * The browser engine. Playwright's WebKit build for Windows keeps no HTTP cache between pages, so the browser cache (repeat launch
 * from cache, ADR 0029) shows only with `chromium`; the iPhone numbers stay WebKit's.
 */
const ENGINE = process.env.PF_MEASURE_ENGINE === 'chromium' ? 'chromium' : 'webkit';
const SESSION_MESSAGES = 40;
/** The daemon of the streamed-reply phase runs the fake Pi, which answers with a 20-second reply in 500 fragments. */
const FAKE_PI_ENV = {
  PI_FRAME_PI_PATH: path.join(REPO, 'tools', 'fake-pi', 'dist', 'index.js'),
  FAKE_PI_SCENARIO: 'fast-stream'
};
const STREAM_PROMPT = 'Stream a long reply';
/** Time from sending the prompt to the first pane switch, so the reply is streaming by then. */
const STREAM_START_MS = 2000;
/** Pane switches measured during each streamed reply: File, Chat, File, Chat. */
const STREAM_PANE_SWITCHES = 4;
/** Pause between two pane switches during the stream. */
const STREAM_SWITCH_GAP_MS = 800;

const env = createRemoteEnv({ link: LINK });
const SHOTS = path.resolve(
  process.env.PF_E2E_SHOTS ||
    path.join(path.dirname(new URL(import.meta.url).pathname.replace(/^\/(\w:)/, '$1')), 'shots')
);

/** The first prompt, and so the list name, of the session a run opens: each run opens its own, not yet loaded. */
const sessionName = (device, run) => `Measure ${device} run ${run}`;
/** The session a streamed-reply run sends its prompt in. */
const streamSessionName = (device, run) => `Stream ${device} run ${run}`;

function seedSession(name) {
  const id = `pf-measure-${name.replace(/\W+/g, '-').toLowerCase()}`;
  // The daemon hides sessions whose folder is in the system temp folder, so these point at the repository.
  const lines = [{ type: 'session', id, cwd: REPO, timestamp: new Date().toISOString() }];
  for (let i = 0; i < SESSION_MESSAGES; i++) {
    const timestamp = Date.now() - (SESSION_MESSAGES - i) * 60_000;
    const text = i === 0 ? name : `Message ${i}: ${'lorem ipsum dolor sit amet '.repeat(8)}`;
    lines.push({
      type: 'message',
      message:
        i % 2 === 0
          ? { role: 'user', content: [{ type: 'text', text }], timestamp }
          : { role: 'assistant', content: [{ type: 'text', text }], timestamp }
    });
  }
  const dir = path.join(env.sessionsDir, 'measure');
  fs.mkdirSync(dir, { recursive: true });
  fs.writeFileSync(path.join(dir, `${id}.jsonl`), lines.map((l) => JSON.stringify(l)).join('\n') + '\n');
}

/** Lines of the daemon log after `from` bytes. */
function logSince(from) {
  const file = env.daemonLog();
  if (!fs.existsSync(file)) return { text: '', size: 0 };
  const buf = fs.readFileSync(file);
  return { text: buf.subarray(from).toString('utf8'), size: buf.length };
}

function logSize() {
  return logSince(0).size;
}

/** Waits for the next `timing <kind>` line written after `from`, optionally with `interaction=<name>`. */
async function nextTiming(from, kind, interaction) {
  const deadline = Date.now() + TIMING_TIMEOUT_MS;
  while (Date.now() < deadline) {
    const line = logSince(from)
      .text.split('\n')
      .find((l) => l.includes(` timing ${kind} `) && (!interaction || l.includes(` interaction=${interaction} `)));
    if (line) return parseTiming(line);
    await new Promise((r) => setTimeout(r, LOG_POLL_MS));
  }
  return null;
}

function parseTiming(line) {
  const fields = {};
  for (const part of line.split(' timing ')[1].split(' ')) {
    const [key, value] = part.split('=');
    if (value !== undefined) fields[key] = value;
  }
  return fields;
}

const ms = (value) => (value === undefined ? '-' : value.replace(/ms$/, ''));

/** Pairs one browser and returns its storage (credential and settings). Every measured context starts from it. */
async function pairOnce(browser, daemon) {
  const res = await env.generatePairing(daemon);
  const url = res.payload?.url || res.payload?.data?.url;
  if (!url) throw new Error('the daemon produced no pairing URL');
  const ctx = await newContext(browser, DEVICES[0]);
  const page = await ctx.newPage();
  const from = logSize();
  await page.goto(`https://${HOST}/${new URL(url).hash}`, { waitUntil: 'commit' });
  if (!(await expectTiming(page, 'pairing', from, 'launch'))) throw new Error('the paired page never launched');
  const state = await ctx.storageState();
  await ctx.close();
  return state;
}

/**
 * A fresh context for `device`, with an empty HTTP cache, paired with `storageState`. Nerd stats is turned on before
 * the app starts, so it sends frame summaries (the setting lives in localStorage).
 */
async function newContext(browser, device, storageState) {
  // The home-screen app has no Safari toolbar, so the page gets the whole screen.
  const ctx = await browser.newContext({
    ...deviceProfile(device, { fullScreen: true }),
    // Chromium trusts the test host's key instead (see the launch below): ignoring errors would turn its cache off.
    ignoreHTTPSErrors: ENGINE !== 'chromium',
    locale: 'en-US',
    storageState
  });
  await ctx.addInitScript(() => {
    try {
      localStorage.setItem('piframe.nerdStats', JSON.stringify({ enabled: true }));
    } catch {}
  });
  ctx.on('page', (page) => {
    page.on('pageerror', (e) => console.log(`[${device}] page error: ${String(e).slice(0, 300)}`));
    page.on('console', (m) => m.type() === 'error' && console.log(`[${device}] ${m.text().slice(0, 300)}`));
  });
  return ctx;
}

/** Waits for a timing line; without one, saves a screenshot of the page so the run can be diagnosed. */
async function expectTiming(page, step, from, kind, interaction) {
  const timing = await nextTiming(from, kind, interaction);
  if (!timing) {
    fs.mkdirSync(SHOTS, { recursive: true });
    const file = path.join(SHOTS, `measure-${step.replace(/\W+/g, '-')}.png`);
    await page.screenshot({ path: file }).catch(() => {});
    console.log(`no ${kind} timing for ${step}; screenshot: ${file}`);
    const seen = logSince(from)
      .text.split('\n')
      .filter((l) => l.includes(' timing '));
    console.log(seen.length ? `timing lines seen instead:\n  ${seen.join('\n  ')}` : 'no timing lines were logged');
  }
  return timing;
}

/** The centre of the smallest element with this role and accessible name, from the app's accessibility tree. */
async function centreOf(page, name, role = 'button') {
  const matches = name === undefined ? page.getByRole(role) : page.getByRole(role, { name });
  await matches.first().waitFor({ timeout: TIMING_TIMEOUT_MS });
  const boxes = (await Promise.all((await matches.all()).map((m) => m.boundingBox())))
    .filter(Boolean)
    .sort((a, b) => a.width * a.height - b.width * b.height);
  if (!boxes.length) throw new Error(`"${name}" is not on screen`);
  const [box] = boxes;
  return { x: box.x + box.width / 2, y: box.y + box.height / 2 };
}

/**
 * Finds where to tap to open the seeded session: the "Open sessions" button, then the session's row. With `inSession`
 * it opens the session and finds the composer, the send button and the File and Chat tabs too. It reads the app's
 * accessibility tree in a throwaway page, so the measured pages run without it.
 */
async function sessionTaps(browser, device, auth, session, { inSession = false } = {}) {
  const ctx = await newContext(browser, device, auth);
  const page = await ctx.newPage();
  const from = logSize();
  await page.goto(`https://${HOST}/`, { waitUntil: 'commit' });
  await nextTiming(from, 'launch');
  await page.waitForTimeout(SETTLE_MS);
  await page.evaluate(() => document.querySelector('flt-semantics-placeholder')?.click());
  const openList = await centreOf(page, 'Open sessions');
  await page.touchscreen.tap(openList.x, openList.y);
  const row = await centreOf(page, session);
  if (!inSession) {
    await ctx.close();
    return { openList, row };
  }
  await page.touchscreen.tap(row.x, row.y);
  await page.waitForTimeout(SETTLE_MS);
  const composer = await centreOf(page, undefined, 'textbox');
  await page.touchscreen.tap(composer.x, composer.y);
  await page.keyboard.type(STREAM_PROMPT);
  const taps = {
    openList,
    row,
    composer,
    send: await centreOf(page, /^Send/),
    fileTab: await centreOf(page, /^File$/),
    chatTab: await centreOf(page, /^Chat$/)
  };
  await ctx.close();
  return taps;
}

async function measureRun(browser, device, auth, session) {
  const taps = await sessionTaps(browser, device, auth, session);
  const ctx = await newContext(browser, device, auth);
  let page = await ctx.newPage();
  const rows = [];

  let from = logSize();
  let sent = env.requestCount();
  await page.goto(`https://${HOST}/`, { waitUntil: 'commit' });
  rows.push({
    launch: 'first launch',
    ...(await expectTiming(page, `${device} first launch`, from, 'launch')),
    requests: env.requestsSince(sent)
  });
  await page.waitForTimeout(SETTLE_MS);

  await page.touchscreen.tap(taps.openList.x, taps.openList.y);
  await page.waitForTimeout(SETTLE_MS);
  from = logSize();
  await page.touchscreen.tap(taps.row.x, taps.row.y);
  const open = await expectTiming(page, `${device} session open`, from, 'frames', 'sessionOpen');

  from = logSize();
  sent = env.requestCount();
  await page.reload({ waitUntil: 'commit' });
  rows.push({
    launch: 'repeat launch',
    ...(await expectTiming(page, `${device} repeat launch`, from, 'launch')),
    requests: env.requestsSince(sent)
  });

  await page.close();
  page = await ctx.newPage();
  from = logSize();
  sent = env.requestCount();
  await page.goto(`https://${HOST}/`, { waitUntil: 'commit' });
  rows.push({
    launch: 'return to app',
    ...(await expectTiming(page, `${device} return to app`, from, 'launch')),
    requests: env.requestsSince(sent)
  });
  await ctx.close();
  return { rows, open };
}

/**
 * Opens a session, sends the prompt and, while the fake Pi streams its reply, switches to the File pane and back
 * twice. Returns the frame summary of each switch.
 */
async function measureStream(browser, device, auth, session) {
  const taps = await sessionTaps(browser, device, auth, session, { inSession: true });
  const ctx = await newContext(browser, device, auth);
  const page = await ctx.newPage();
  let from = logSize();
  await page.goto(`https://${HOST}/`, { waitUntil: 'commit' });
  await expectTiming(page, `${device} stream launch`, from, 'launch');
  await page.waitForTimeout(SETTLE_MS);
  await page.touchscreen.tap(taps.openList.x, taps.openList.y);
  await page.waitForTimeout(SETTLE_MS);
  await page.touchscreen.tap(taps.row.x, taps.row.y);
  await page.waitForTimeout(SETTLE_MS);
  await page.touchscreen.tap(taps.composer.x, taps.composer.y);
  await page.keyboard.type(STREAM_PROMPT);
  await page.touchscreen.tap(taps.send.x, taps.send.y);
  await page.waitForTimeout(STREAM_START_MS);
  const switches = [];
  for (let i = 0; i < STREAM_PANE_SWITCHES; i++) {
    const tab = i % 2 === 0 ? taps.fileTab : taps.chatTab;
    from = logSize();
    await page.touchscreen.tap(tab.x, tab.y);
    const step = `${device} pane switch ${i + 1} while streaming`;
    const summary = await expectTiming(page, step, from, 'frames', 'paneSwitch');
    if (summary) switches.push(summary);
    await page.waitForTimeout(STREAM_SWITCH_GAP_MS);
  }
  await ctx.close();
  return switches;
}

/** The build stamps in the version-stamped paths of `requests` (`/v/<stamp>/...`). */
const stampsOf = (requests) => new Set(requests.map((q) => /^\/v\/([0-9a-f]+)\//.exec(q.path)?.[1]).filter(Boolean));

/**
 * A new build must load the new app, never the cached one: launches once, gives the build a new stamp by touching
 * its version.json (the daemon stamps a build by its files' sizes and times), and relaunches. Returns whether the
 * relaunch downloaded main.dart.js under one new stamp.
 */
async function checkNewBuild(browser, auth) {
  const ctx = await newContext(browser, DEVICES[0], auth);
  const page = await ctx.newPage();
  let from = logSize();
  let sent = env.requestCount();
  await page.goto(`https://${HOST}/`, { waitUntil: 'commit' });
  await expectTiming(page, 'new build: old build', from, 'launch');
  const before = stampsOf(env.requestsSince(sent));
  const now = new Date();
  fs.utimesSync(path.join(REPO, 'apps', 'pi_frame', 'build', 'web', 'version.json'), now, now);
  from = logSize();
  sent = env.requestCount();
  await page.reload({ waitUntil: 'commit' });
  const launched = await expectTiming(page, 'new build: new build', from, 'launch');
  const requests = env.requestsSince(sent);
  const after = stampsOf(requests);
  await ctx.close();
  const main = requests.find((q) => q.path.endsWith('/main.dart.js'));
  const ok = Boolean(launched) && main?.status === 200 && after.size === 1 && ![...after].some((s) => before.has(s));
  console.log(
    `new build: ${ok ? 'ok' : 'FAILED'} (stamp ${[...before].join(',')} -> ${[...after].join(',')}, ` +
      `main.dart.js ${main ? main.status : 'not requested'})`
  );
  return ok;
}

const median = (values) => {
  const sorted = values.filter((v) => Number.isFinite(v)).sort((a, b) => a - b);
  return sorted.length ? sorted[Math.floor((sorted.length - 1) / 2)] : undefined;
};
const cell = (runs, pick) => {
  const value = median(runs.map((run) => Number(String(pick(run) ?? '').replace(/ms$/, ''))));
  return value === undefined ? '-' : String(Math.round(value));
};

function printDevice(device, runs) {
  const viewport = runs.map((r) => r.rows[0]?.viewport).find(Boolean) ?? '?';
  console.log(`\n${device}  (viewport ${viewport}, median of ${runs.length} run${runs.length === 1 ? '' : 's'})`);
  console.log('| launch | page start | bootstrap done | first frame | session list usable |');
  console.log('| :--- | ---: | ---: | ---: | ---: |');
  ['first launch', 'repeat launch', 'return to app'].forEach((launch, i) => {
    const marks = ['pageStart', 'bootstrapDone', 'firstFrame', 'sessionListUsable'].map((m) =>
      cell(runs, (r) => r.rows[i]?.[m])
    );
    console.log(`| ${launch} | ${marks.join(' | ')} |`);
  });
  // Requests are counted at the host until the launch report arrives; the static files are everything outside /api.
  console.log('| launch | requests | static file requests | static files 200 / 304 | static KB sent |');
  console.log('| :--- | ---: | ---: | ---: | ---: |');
  ['first launch', 'repeat launch', 'return to app'].forEach((launch, i) => {
    const all = (r) => r.rows[i]?.requests ?? [];
    const files = (r) => all(r).filter((q) => !q.path.startsWith('/api/'));
    const count = (r, status) => files(r).filter((q) => q.status === status).length;
    const kb = (r) => files(r).reduce((sum, q) => sum + q.bytes, 0) / 1024;
    const values = [
      cell(runs, (r) => all(r).length),
      cell(runs, (r) => files(r).length),
      `${cell(runs, (r) => count(r, 200))} / ${cell(runs, (r) => count(r, 304))}`,
      cell(runs, kb)
    ];
    console.log(`| ${launch} | ${values.join(' | ')} |`);
  });
  if (process.env.PF_MEASURE_LIST_REQUESTS) {
    for (const [i, launch] of ['first launch', 'repeat launch', 'return to app'].entries()) {
      const last = runs.at(-1)?.rows[i]?.requests ?? [];
      console.log(`${launch} requests (last run): ${last.map((q) => `${q.status} ${q.path}`).join(', ')}`);
    }
  }
  const opens = runs.filter((r) => r.open);
  console.log(
    opens.length
      ? `tap to messages: ${cell(opens, (r) => r.open.duration)} ms (median frames ${cell(opens, (r) => r.open.frames)}, ` +
          `over budget ${cell(opens, (r) => r.open.dropped)}, worst ${cell(opens, (r) => r.open.worst)} ms)`
      : 'tap to messages: no sessionOpen report'
  );
}

function printStream(device, switches) {
  const worst = Math.max(...switches.map((s) => Number(ms(s.worst))).filter(Number.isFinite));
  console.log(
    switches.length
      ? `${device}: ${switches.length} pane switches while streaming, median frames ${cell(switches, (s) => s.frames)}, ` +
          `over budget ${cell(switches, (s) => s.dropped)}, worst frame ${cell(switches, (s) => s.worst)} ms (median), ` +
          `${Math.round(worst)} ms (slowest)`
      : `${device}: no paneSwitch report while streaming`
  );
}

let failed = false;
// Chromium caches nothing from a host whose certificate it does not trust, so it is told to trust the test host's key.
const browser = await playwright[ENGINE].launch({
  proxy: { server: `http://127.0.0.1:${PROXY_PORT}` },
  args: ENGINE === 'chromium' ? [`--ignore-certificate-errors-spki-list=${env.certSpkiHash()}`] : []
});
try {
  for (const device of DEVICES) {
    for (let run = 1; run <= RUNS; run++) {
      seedSession(sessionName(device, run));
      seedSession(streamSessionName(device, run));
    }
  }
  const auth = await pairOnce(browser, await env.startDaemon());
  console.log(
    `${ENGINE}. Simulated tunnel: ${LINK.rttMs} ms round trip, ${LINK.downMbps} Mbit/s down, ${LINK.upMbps} Mbit/s up. ` +
      'Times are milliseconds since navigation start, from the app timing marks.'
  );
  for (const device of DEVICES) {
    const runs = [];
    for (let run = 1; run <= RUNS; run++) runs.push(await measureRun(browser, device, auth, sessionName(device, run)));
    printDevice(device, runs);
    if (runs.some((r) => r.rows.some((row) => row.firstFrame === undefined) || !r.open)) failed = true;
    if (ENGINE === 'chromium') {
      // With a browser cache, a repeat launch asks only for the page: every other file is version-stamped (ADR 0029).
      const extra = runs.flatMap((r) =>
        (r.rows[1]?.requests ?? []).filter((q) => !q.path.startsWith('/api/') && q.path !== '/')
      );
      if (extra.length) {
        console.log(
          `repeat launch requested more than the page: ${extra.map((q) => `${q.status} ${q.path}`).join(', ')}`
        );
        failed = true;
      }
    }
  }

  if (ENGINE === 'chromium') {
    console.log('');
    if (!(await checkNewBuild(browser, auth))) failed = true;
  }

  // Streamed reply: the same pairing, on a daemon that runs the fake Pi, so no model or account is needed.
  await env.stopDaemon();
  await env.startDaemon(FAKE_PI_ENV);
  console.log('\nPane switches while a reply streams (fake Pi, 500 fragments in 20 s):');
  for (const device of DEVICES) {
    const switches = [];
    for (let run = 1; run <= RUNS; run++) {
      const measured = await measureStream(browser, device, auth, streamSessionName(device, run));
      if (measured.length < STREAM_PANE_SWITCHES) failed = true;
      switches.push(...measured);
    }
    printStream(device, switches);
  }
} catch (e) {
  console.log('MEASURE ERROR', e);
  failed = true;
} finally {
  await browser.close().catch(() => {});
  env.close();
}
process.exit(failed ? 1 : 0);
