// Emulated-iPhone end-to-end check of the remote (phone) web app. See README.md.
import { fileURLToPath } from 'node:url';
import fs from 'node:fs';
import path from 'node:path';
import { HOST, PROXY_PORT, REPO, createRemoteEnv, deviceProfile, playwright } from './remote-env.mjs';

const HERE = path.dirname(fileURLToPath(import.meta.url));
const { chromium, webkit } = playwright;
const env = createRemoteEnv();
const { startDaemon, stopDaemon, generatePairing } = env;
const results = [];
const check = (name, ok, extra = '') => {
  results.push({ name, ok });
  console.log(`${ok ? 'PASS' : 'FAIL'}  ${name} ${extra}`);
};

/** Time the page gets to react to a shortcut before the check reads its result. */
const FIND_CHECK_SETTLE_MS = 600;
/** Where the empty session list's "New session" action sits, in CSS pixels of the phone layout. */
const NEW_SESSION_TAP = [195, 407];
/** A point inside the composer of the new session, in CSS pixels. */
const COMPOSER_TAP = [193, 580];
const deviceName = process.env.PF_E2E_DEVICE || 'iPhone 12';
const fullScreenViewport = process.env.PF_E2E_FULL_SCREEN === '1';
const iphone = deviceProfile(deviceName, { fullScreen: fullScreenViewport });
console.log(
  `Device profile: ${deviceName} (${iphone.viewport.width}x${iphone.viewport.height} CSS, DPR ${iphone.deviceScaleFactor}, ${fullScreenViewport ? 'full-screen viewport' : 'browser viewport'})`
);
const engine = process.env.ENGINE === 'chromium' ? chromium : webkit;
const browser = await engine.launch({ proxy: { server: `http://127.0.0.1:${PROXY_PORT}` } });
const outDir = path.resolve(process.env.PF_E2E_SHOTS || path.join(HERE, 'shots'));
fs.mkdirSync(outDir, { recursive: true });

async function newCtx() {
  const ctx = await browser.newContext({ ...iphone, ignoreHTTPSErrors: true, locale: 'it-IT' });
  await ctx.addInitScript(() => {
    window.__ff = 0;
    window.addEventListener('flutter-first-frame', () => {
      window.__ff = Math.round(performance.now());
    });
  });
  const page = await ctx.newPage();
  const transfers = [];
  page.on('response', async (r) => {
    try {
      const h = r.headers();
      transfers.push({
        url: r.url().replace(`https://${HOST}`, ''),
        status: r.status(),
        enc: h['content-encoding'] || '-',
        len: Number(h['content-length'] || 0)
      });
    } catch {}
  });
  page.on('console', (m) => {
    if (process.env.PF_LOG || m.type() === 'error') console.log('[page]', m.type(), m.text().slice(0, 200));
  });
  page.on('pageerror', (e) => console.log('[pageerror]', String(e).slice(0, 200)));
  return { ctx, page, transfers };
}
const firstFrame = async (page) => {
  try {
    await page.waitForFunction(() => window.__ff > 0, null, { timeout: 60000 });
    return await page.evaluate(() => window.__ff);
  } catch {
    return 0;
  }
};

try {
  let d = await startDaemon();
  console.log('daemon up', d.port);

  // A. unpaired visit -> real message, not a blank page
  {
    const { ctx, page } = await newCtx();
    await page.goto(`https://${HOST}/`, { waitUntil: 'load' });
    await page.waitForSelector('#pf-status', { timeout: 15000 }).catch(() => {});
    const txt = await page
      .locator('#pf-status')
      .innerText()
      .catch(() => '');
    check(
      'A. unpaired phone shows re-pair message (no blank page)',
      /Associa di nuovo/.test(txt),
      JSON.stringify(txt.slice(0, 60))
    );
    const helpBtn = page.locator('#pf-pair-help');
    const helpLabel = await helpBtn.innerText().catch(() => '');
    check(
      'A1. unpaired screen has one primary pairing action',
      helpLabel === 'Come associare il dispositivo',
      JSON.stringify(helpLabel)
    );
    // load() resolves with the faces it loaded; an undeclared family resolves to [] (not a pass by default).
    const loadedFaces = await page.evaluate(() =>
      document.fonts.load('600 14px Inter').then(
        (r) => r.length,
        () => 0
      )
    );
    const btnFamily = await helpBtn.evaluate((el) => getComputedStyle(el).fontFamily).catch(() => '');
    check(
      'A2. unpaired screen uses the bundled font (no serif fallback)',
      loadedFaces >= 1 && /Inter/.test(btnFamily),
      `faces=${loadedFaces} button=${btnFamily.slice(0, 40)}`
    );
    await page.screenshot({ path: `${outDir}/A-unpaired.png` });
    await helpBtn.click();
    const steps = await page.locator('#pf-pair-steps li').count();
    const stepsVisible = await page
      .locator('#pf-pair-steps')
      .isVisible()
      .catch(() => false);
    check(
      'A3. the action reveals three pairing steps',
      steps === 3 && stepsVisible,
      `steps=${steps} visible=${stepsVisible}`
    );
    await page.screenshot({ path: `${outDir}/A-unpaired-steps.png` });
    await ctx.close();
  }

  // B. pair + load
  const pairRes = await generatePairing(d);
  const pairUrl = pairRes.payload?.url || pairRes.payload?.data?.url;
  check('B0. daemon produced a pairing URL', !!pairUrl, String(pairUrl).slice(0, 50));
  const secretHash = new URL(pairUrl).hash;
  const { ctx, page, transfers } = await newCtx();
  let t0 = Date.now();
  await page.goto(`https://${HOST}/${secretHash}`, { waitUntil: 'commit' });
  const ok = await firstFrame(page);
  const tFirst = Date.now() - t0;
  check('B. paired phone reaches first Flutter frame', ok > 0, `${ok}ms since navigation start (wall ${tFirst}ms)`);
  await page.waitForTimeout(2500);
  await page.screenshot({ path: `${outDir}/B-paired.png` });
  const heavy = transfers.filter((t) => /main\.dart\.js|canvaskit\.wasm|flutter_bootstrap/.test(t.url));
  console.log('   transfers:', heavy.map((t) => `${t.url} ${t.enc} ${t.len}`).join(' | '));
  check('B2. heavy assets are brotli/gzip compressed', heavy.length > 0 && heavy.every((t) => t.enc !== '-'));
  const sw = await page.evaluate(async () => ((await navigator.serviceWorker?.getRegistrations?.()) || []).length);
  check('B3. no service worker registered', sw === 0, `regs=${sw}`);
  const ws = await page
    .evaluate(() => performance.getEntriesByType('resource').filter((e) => e.name.startsWith('wss')).length)
    .catch(() => 0);

  // C. reload (repeat visit uses 304s)
  transfers.length = 0;
  t0 = Date.now();
  await page.reload({ waitUntil: 'commit' });
  const ok2 = await firstFrame(page);
  check('C. reload of paired phone works', ok2 > 0, `${ok2}ms`);
  console.log(
    '   reload transfers:',
    transfers
      .filter((t) => /main\.dart|canvaskit\.wasm/.test(t.url))
      .map((t) => `${t.url} ${t.status}`)
      .join(' | ')
  );

  // D. daemon restart (simulates app/daemon update): still paired, loads
  await stopDaemon();
  d = await startDaemon();
  transfers.length = 0;
  t0 = Date.now();
  await page.goto(`https://${HOST}/`, { waitUntil: 'commit' });
  const ok3 = await firstFrame(page);
  check('D. after daemon restart the phone is still paired and loads', ok3 > 0, `${ok3}ms`);
  await page.waitForTimeout(2500);
  await page.screenshot({ path: `${outDir}/D-after-restart.png` });
  const needs = await page.locator('#pf-status').count();
  check('D2. no re-pair/offline panel after restart', needs === 0);

  // E. viewport/scroll pinning + tap alignment
  const vp = await page.evaluate(() => ({
    y: window.pageYOffset,
    vv: window.visualViewport ? [window.visualViewport.offsetTop, window.visualViewport.scale] : null,
    pos: getComputedStyle(document.body).position
  }));
  check(
    'E1. body is pinned and viewport has no offset',
    vp.y === 0 && vp.pos === 'fixed' && (!vp.vv || (vp.vv[0] === 0 && vp.vv[1] === 1)),
    JSON.stringify(vp)
  );
  await page.evaluate(() => {
    window.scrollTo(0, 80);
  });
  await page.waitForTimeout(300);
  const y2 = await page.evaluate(() => window.pageYOffset);
  check('E2. forced page scroll is reset to 0', y2 === 0, `y=${y2}`);
  await page.evaluate(() => {
    window.__taps = [];
    document.addEventListener(
      'pointerdown',
      (e) => window.__taps.push([Math.round(e.clientX), Math.round(e.clientY)]),
      true
    );
  });
  const pts = [
    [195, 120],
    [100, 400],
    [300, 700]
  ];
  for (const [x, y] of pts) {
    await page.touchscreen.tap(x, y);
    await page.waitForTimeout(150);
  }
  const taps = await page.evaluate(() => window.__taps);
  const aligned =
    taps.length >= 3 &&
    pts.every(([x, y], i) => taps[i] && Math.abs(taps[i][0] - x) <= 1 && Math.abs(taps[i][1] - y) <= 1);
  check('E3. touch coordinates reach the page unshifted', aligned, JSON.stringify(taps));
  await page.screenshot({ path: `${outDir}/E-after-taps.png` });

  // E4. attachment upload from the phone: bytes go to the daemon and come back through the tunnel
  const upload = await page.evaluate(async () => {
    const bytes = new Uint8Array([137, 80, 78, 71, 13, 10, 26, 10, 0, 1, 2, 3]);
    const post = await fetch('/api/blobs', {
      method: 'POST',
      headers: { 'Content-Type': 'image/png', 'X-File-Name': encodeURIComponent('IMG 7660.png') },
      body: bytes
    });
    const info = await post.json();
    const get = await fetch('/api/blobs/' + info.blobId);
    const back = new Uint8Array(await get.arrayBuffer());
    return {
      status: post.status,
      info,
      getStatus: get.status,
      type: get.headers.get('content-type'),
      same: back.length === bytes.length && back.every((b, i) => b === bytes[i])
    };
  });
  check(
    'E4. phone upload is stored on the host with its name and extension',
    upload.status === 201 && /IMG 7660.png$/.test(upload.info.path || ''),
    JSON.stringify({ status: upload.status, path: upload.info.path })
  );
  check(
    'E5. uploaded image is served back unchanged as image/png',
    upload.getStatus === 200 && upload.type === 'image/png' && upload.same
  );
  check('E6. the stored file exists on the daemon host', fs.existsSync(upload.info.path));

  // E7. Ctrl/Cmd+F in the chat pane is the app's own: the browser's find does not open (the app prevents it)
  await page.evaluate(() => {
    window.__findKeys = [];
    window.addEventListener(
      'keydown',
      (e) => {
        if (e.key.toLowerCase() === 'f' && e.ctrlKey) setTimeout(() => window.__findKeys.push(e.defaultPrevented));
      },
      true
    );
  });
  // The empty session list offers a new session at its centre; the phone then shows the chat pane.
  await page.touchscreen.tap(NEW_SESSION_TAP[0], NEW_SESSION_TAP[1]);
  await page.waitForTimeout(FIND_CHECK_SETTLE_MS);
  // The dialog asks for the working folder (focused): the repository is a folder the daemon can open.
  await page.keyboard.type(REPO);
  await page.keyboard.press('Enter');
  await page.waitForTimeout(FIND_CHECK_SETTLE_MS * 3);
  await page.screenshot({ path: `${outDir}/E-new-session.png` });
  // The composer takes the focus: the chat pane has it when Ctrl+F is pressed.
  await page.touchscreen.tap(COMPOSER_TAP[0], COMPOSER_TAP[1]);
  await page.waitForTimeout(FIND_CHECK_SETTLE_MS);
  const composerFocused = await page.evaluate(() => !!document.activeElement?.closest('flt-text-editing-host'));
  check('E7a. the composer has the keyboard focus before Ctrl+F', composerFocused);
  await page.keyboard.press('Control+F');
  await page.waitForTimeout(FIND_CHECK_SETTLE_MS);
  const findKeys = await page.evaluate(() => window.__findKeys);
  check(
    'E7. Ctrl+F with focus in the chat pane is prevented, so the browser find stays closed',
    findKeys.length === 1 && findKeys[0] === true,
    JSON.stringify(findKeys)
  );
  await page.screenshot({ path: `${outDir}/E-chat-search-open.png` });

  // F. lost credential -> clear message
  await page.evaluate(() => {
    localStorage.clear();
    sessionStorage.clear();
  });
  await ctx.clearCookies();
  await page.goto(`https://${HOST}/`, { waitUntil: 'load' });
  await page.waitForSelector('#pf-status', { timeout: 15000 }).catch(() => {});
  check(
    'F. lost credential shows re-pair message',
    /Associa di nuovo/.test(
      await page
        .locator('#pf-status')
        .innerText()
        .catch(() => '')
    )
  );

  // G. network drops after the shell loaded -> offline panel (not a blank page)
  d = await startDaemon();
  const g = await newCtx();
  let bootstrapHits = 0;
  await g.page.route('**/api/session-bootstrap', (r) => {
    bootstrapHits++;
    r.abort();
  });
  await g.page.goto(`https://${HOST}/`, { waitUntil: 'load' }).catch(() => {});
  await g.page.waitForSelector('#pf-status', { timeout: 20000 }).catch(() => {});
  check(
    'G. unreachable computer shows offline message',
    /non raggiungibile/.test(
      await g.page
        .locator('#pf-status')
        .innerText()
        .catch(() => '')
    )
  );
  const countdown = await g.page
    .locator('#pf-retry-countdown')
    .innerText()
    .catch(() => '');
  const spinners = await g.page.locator('#pf-status .pf-spinner').count();
  check(
    'G1. offline screen shows the 5 s countdown and no spinner',
    countdown === 'Nuovo tentativo tra 5 s' && spinners === 0,
    JSON.stringify(countdown)
  );
  check(
    'G2. offline screen has the "Riprova ora" action',
    (await g.page
      .locator('#pf-retry-now')
      .innerText()
      .catch(() => '')) === 'Riprova ora'
  );
  await g.page.screenshot({ path: `${outDir}/G-offline.png` });
  await g.page.waitForTimeout(6500);
  check('G3. the offline screen retries automatically after 5 s', bootstrapHits >= 2, `attempts=${bootstrapHits}`);
  await g.page.locator('#pf-retry-now').click();
  await g.page.waitForTimeout(400);
  check('G4. "Riprova ora" retries at once', bootstrapHits >= 3, `attempts=${bootstrapHits}`);
  await g.ctx.close();

  // H. a paired phone launched offline: the bootstrap check and the app download (which start together, #230)
  // both fail; once the computer is reachable again, "Riprova ora" retries the download and the app starts.
  {
    const pairH = await generatePairing(d);
    const urlH = pairH.payload?.url || pairH.payload?.data?.url;
    const h = await newCtx();
    await h.page.goto(`https://${HOST}/${new URL(urlH).hash}`, { waitUntil: 'commit' });
    check('H0. paired phone loads before going offline', (await firstFrame(h.page)) > 0);
    const offline = (r) => r.abort();
    await h.page.route('**/api/session-bootstrap', offline);
    await h.page.route('**/flutter_bootstrap.js', offline);
    await h.page.goto(`https://${HOST}/`, { waitUntil: 'load' }).catch(() => {});
    await h.page.waitForSelector('#pf-retry-now', { timeout: 20000 }).catch(() => {});
    check('H1. offline launch shows the offline panel', (await h.page.locator('#pf-retry-now').count()) === 1);
    await h.page.unroute('**/api/session-bootstrap', offline);
    await h.page.unroute('**/flutter_bootstrap.js', offline);
    await h.page.locator('#pf-retry-now').click();
    const okH = await firstFrame(h.page);
    check('H2. back online, the app downloads and reaches its first frame', okH > 0, `${okH}ms`);
    await h.page.screenshot({ path: `${outDir}/H-back-online.png` });
    await h.ctx.close();
  }
} catch (e) {
  console.log('HARNESS ERROR', e);
  results.push({ name: 'harness', ok: false });
} finally {
  await browser.close().catch(() => {});
  env.close();
  console.log(`\n${results.filter((r) => r.ok).length}/${results.length} passed`);
  process.exit(results.every((r) => r.ok) ? 0 : 1);
}
