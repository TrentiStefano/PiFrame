import { test } from 'node:test';
import * as assert from 'node:assert';
import * as http from 'node:http';
import * as fs from 'node:fs';
import * as path from 'node:path';
import * as os from 'node:os';
import * as zlib from 'node:zlib';
import { DEFAULT_CONFIG } from '../../config/config.js';

function listeningPort(server: { address(): { port: number } | string | null }): number {
  const address = server.address();
  if (address === null || typeof address === 'string') throw new Error('server is not listening on a TCP port');
  return address.port;
}
import { createHttpServer } from '../httpServer.js';
import { buildStamp, rewriteIndexHtml, stripServiceWorkerSettings } from '../staticFiles.js';
import { newestWebDir } from '../static.js';

function get(port: number, p: string, headers: Record<string, string> = {}) {
  return new Promise<{ res: http.IncomingMessage; body: Buffer }>((resolve, reject) => {
    const req = http.request({ hostname: '127.0.0.1', port, path: p, method: 'GET', headers }, (res) => {
      const chunks: Buffer[] = [];
      res.on('data', (c) => chunks.push(c));
      res.on('end', () => resolve({ res, body: Buffer.concat(chunks) }));
    });
    req.on('error', reject);
    req.end();
  });
}

test('the page turns on the viewport diagnostics panel only when the daemon is asked to', () => {
  // The home-screen app always opens its start URL and keeps its own storage, so a ?pfdebug=1 link cannot reach
  // it: a development daemon started with PI_FRAME_WEB_DEBUG=viewport marks the page instead.
  const html = '<html><head><title>PiFrame</title></head><body></body></html>';
  assert.ok(
    rewriteIndexHtml(html, 'abc', { viewportDebug: true }).includes('<meta name="pf-debug" content="viewport">')
  );
  assert.ok(!rewriteIndexHtml(html, 'abc').includes('pf-debug'));
});

test('stripServiceWorkerSettings removes the Flutter service worker registration', () => {
  const src = '_flutter.loader.load({\n  serviceWorkerSettings: {\n    serviceWorkerVersion: "1" /* x */\n  }\n});';
  const out = stripServiceWorkerSettings(src);
  assert.ok(!out.includes('serviceWorker'));
  assert.ok(out.includes('_flutter.loader.load('));
});

test('newestWebDir prefers the most recently built web bundle over a stale one', () => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'pi-frame-newest-'));
  const stale = path.join(root, 'stale');
  const fresh = path.join(root, 'fresh');
  for (const d of [stale, fresh]) {
    fs.mkdirSync(d);
    fs.writeFileSync(path.join(d, 'index.html'), '<html></html>');
    fs.writeFileSync(path.join(d, 'main.dart.js'), '//');
  }
  fs.utimesSync(path.join(stale, 'main.dart.js'), new Date('2026-01-01'), new Date('2026-01-01'));
  assert.strictEqual(newestWebDir([stale, fresh]), fresh);
  assert.strictEqual(newestWebDir([fresh, stale]), fresh);
  fs.rmSync(root, { recursive: true, force: true });
});

test('static files: revalidation, compression and service worker neutralisation', async (t) => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'pi-frame-web-'));
  const bigJs = 'console.log("x");\n'.repeat(5000);
  fs.writeFileSync(path.join(dir, 'index.html'), '<html></html>');
  fs.writeFileSync(path.join(dir, 'main.dart.js'), bigJs);
  fs.writeFileSync(path.join(dir, 'flutter_service_worker.js'), '// old caching worker');
  fs.writeFileSync(
    path.join(dir, 'flutter_bootstrap.js'),
    '_flutter.loader.load({ serviceWorkerSettings: { serviceWorkerVersion: "9" } });'
  );

  const server = createHttpServer({
    config: DEFAULT_CONFIG,
    token: 'tok',
    version: '0.0.0',
    startedAt: Date.now(),
    staticDir: dir
  });
  await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve));
  const port = listeningPort(server);
  t.after(async () => {
    server.closeAllConnections?.();
    await new Promise<void>((resolve) => server.close(() => resolve()));
    fs.rmSync(dir, { recursive: true, force: true });
  });

  await t.test('sends ETag + no-cache and answers 304 to a matching If-None-Match', async () => {
    const first = await get(port, '/main.dart.js');
    assert.strictEqual(first.res.statusCode, 200);
    assert.strictEqual(first.res.headers['cache-control'], 'no-cache');
    const etag = first.res.headers['etag'] as string;
    assert.ok(etag);
    const second = await get(port, '/main.dart.js', { 'If-None-Match': etag });
    assert.strictEqual(second.res.statusCode, 304);
    assert.strictEqual(second.body.length, 0);
  });

  await t.test('compresses with brotli / gzip when accepted and stays identity otherwise', async () => {
    const br = await get(port, '/main.dart.js', { 'Accept-Encoding': 'br, gzip' });
    assert.strictEqual(br.res.headers['content-encoding'], 'br');
    assert.strictEqual(zlib.brotliDecompressSync(br.body).toString(), bigJs);
    assert.ok(br.body.length < bigJs.length / 10);

    const gz = await get(port, '/main.dart.js', { 'Accept-Encoding': 'gzip' });
    assert.strictEqual(gz.res.headers['content-encoding'], 'gzip');
    assert.strictEqual(zlib.gunzipSync(gz.body).toString(), bigJs);

    const plain = await get(port, '/main.dart.js');
    assert.strictEqual(plain.res.headers['content-encoding'], undefined);
    assert.strictEqual(plain.body.toString(), bigJs);
  });

  await t.test('an unversioned request for a large file never gets the immutable lifetime', async () => {
    const plain = await get(port, '/main.dart.js');
    assert.strictEqual(plain.res.statusCode, 200);
    assert.ok(!String(plain.res.headers['cache-control']).includes('immutable'));
  });

  await t.test('replaces the Flutter service worker and strips its registration', async () => {
    const sw = await get(port, '/flutter_service_worker.js');
    assert.ok(sw.body.toString().includes('unregister'));
    const boot = await get(port, '/flutter_bootstrap.js');
    assert.ok(!boot.body.toString().includes('serviceWorker'));
  });
});

const IMMUTABLE = 'public, max-age=31536000, immutable';

/** The page of a Flutter web build, cut down to the parts that name other files (apps/pi_frame/web/index.html). */
const BUILD_INDEX = `<!DOCTYPE html>
<html>
<head>
  <base href="/">
  <link rel="apple-touch-icon" href="icons/Icon-192.png">
  <link rel="icon" type="image/png" href="icons/Icon-192.png"/>
  <link rel="manifest" href="manifest.json">
  <style>
    @font-face { font-family: 'Inter'; src: url('assets/assets/fonts/InterVariable.ttf') format('truetype'); }
  </style>
</head>
<body>
  <script src="pair_bootstrap.js"></script>
</body>
</html>`;

/** The large files of a web build that a launch downloads, relative to the build folder. */
const LARGE_FILES = [
  'main.dart.js',
  'canvaskit/canvaskit.js',
  'canvaskit/canvaskit.wasm',
  'assets/FontManifest.json',
  'assets/fonts/MaterialIcons-Regular.otf',
  'assets/assets/fonts/InterVariable.ttf',
  'flutter_bootstrap.js',
  'pair_bootstrap.js'
];

function writeBuild(dir: string, body: string): void {
  fs.writeFileSync(path.join(dir, 'index.html'), BUILD_INDEX);
  fs.writeFileSync(path.join(dir, 'manifest.json'), '{"start_url": "."}');
  fs.mkdirSync(path.join(dir, 'icons'), { recursive: true });
  fs.writeFileSync(path.join(dir, 'icons', 'Icon-192.png'), 'png');
  for (const rel of LARGE_FILES) {
    fs.mkdirSync(path.dirname(path.join(dir, rel)), { recursive: true });
    fs.writeFileSync(path.join(dir, rel), `/* ${rel} */\n${body}`);
  }
}

/** Every file the page names, as a path on the server: resolved against the page's base href like a browser does. */
function namedPaths(html: string): { base: string; paths: string[] } {
  const base = /<base\s+href="([^"]*)"/.exec(html)?.[1] ?? '/';
  const baseUrl = new URL(base, 'https://phone.test/');
  const withoutBase = html.replace(/<base\s[^>]*>/, '');
  const refs = [...withoutBase.matchAll(/(?:src|href)="([^"]+)"|url\('([^']+)'\)/g)].map((m) => m[1] ?? m[2] ?? '');
  return { base, paths: refs.map((ref) => new URL(ref, baseUrl).pathname) };
}

test('versioned web delivery: immutable large files under the build version, a no-cache page naming them', async (t) => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'pi-frame-versioned-'));
  const bigJs = 'console.log("build one");\n'.repeat(4000);
  writeBuild(dir, bigJs);

  const server = createHttpServer({
    config: DEFAULT_CONFIG,
    token: 'tok',
    version: '0.0.0',
    startedAt: Date.now(),
    staticDir: dir
  });
  await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve));
  const port = listeningPort(server);
  t.after(async () => {
    server.closeAllConnections?.();
    await new Promise<void>((resolve) => server.close(() => resolve()));
    fs.rmSync(dir, { recursive: true, force: true });
  });

  const page = await get(port, '/');
  const first = namedPaths(page.body.toString());

  await t.test('the page is no-cache and names only versioned URLs, apart from the install manifest', () => {
    assert.strictEqual(page.res.statusCode, 200);
    assert.strictEqual(page.res.headers['cache-control'], 'no-cache');
    assert.match(first.base, /^\/v\/[0-9a-f]{16}\/$/);
    // The manifest stays at the root: its start URL "." is where the home-screen app opens, and must not carry a
    // build version that a later build retires.
    assert.deepStrictEqual(
      first.paths.filter((p) => !p.startsWith(first.base)),
      ['/manifest.json']
    );
    assert.ok(first.paths.includes(`${first.base}pair_bootstrap.js`));
    assert.ok(first.paths.includes(`${first.base}assets/assets/fonts/InterVariable.ttf`));
  });

  await t.test('every large file is served under the versioned URL with the one-year immutable lifetime', async () => {
    for (const rel of LARGE_FILES) {
      const res = await get(port, `${first.base}${rel}`);
      assert.strictEqual(res.res.statusCode, 200, rel);
      assert.strictEqual(res.res.headers['cache-control'], IMMUTABLE, rel);
      assert.ok(res.body.toString().startsWith(`/* ${rel} */`), rel);
    }
  });

  await t.test('versioned files keep their ETag and compression', async () => {
    const url = `${first.base}main.dart.js`;
    const br = await get(port, url, { 'Accept-Encoding': 'br, gzip' });
    assert.strictEqual(br.res.headers['content-encoding'], 'br');
    assert.ok(zlib.brotliDecompressSync(br.body).toString().endsWith(bigJs));
    const gz = await get(port, url, { 'Accept-Encoding': 'gzip' });
    assert.strictEqual(gz.res.headers['content-encoding'], 'gzip');
    assert.ok(zlib.gunzipSync(gz.body).toString().endsWith(bigJs));
    const etag = br.res.headers['etag'];
    assert.ok(typeof etag === 'string' && etag.length > 0);
    const again = await get(port, url, { 'If-None-Match': etag });
    assert.strictEqual(again.res.statusCode, 304);
    assert.strictEqual(again.res.headers['cache-control'], IMMUTABLE);
  });

  await t.test('the service worker registration is still stripped under the versioned URL', async () => {
    fs.writeFileSync(
      path.join(dir, 'flutter_bootstrap.js'),
      '_flutter.loader.load({ serviceWorkerSettings: { serviceWorkerVersion: "9" } });'
    );
    const fresh = namedPaths((await get(port, '/')).body.toString());
    const boot = await get(port, `${fresh.base}flutter_bootstrap.js`);
    assert.ok(!boot.body.toString().includes('serviceWorker'));
  });

  await t.test('the versioned folder itself, and app routes under it, open the page', async () => {
    const current = namedPaths((await get(port, '/')).body.toString());
    for (const p of [current.base, `${current.base}index.html`, `${current.base}sessions`]) {
      const res = await get(port, p);
      assert.strictEqual(res.res.statusCode, 200, p);
      assert.strictEqual(res.res.headers['cache-control'], 'no-cache', p);
      assert.strictEqual(namedPaths(res.body.toString()).base, current.base, p);
    }
  });

  await t.test(
    'a new build version changes every versioned URL, and the old version is no longer immutable',
    async () => {
      const before = namedPaths((await get(port, '/')).body.toString());
      const nextJs = 'console.log("build two, a little longer");\n'.repeat(4000);
      writeBuild(dir, nextJs);
      const after = namedPaths((await get(port, '/')).body.toString());
      assert.notStrictEqual(after.base, before.base);
      const kept = after.paths.filter((p) => before.paths.includes(p));
      assert.deepStrictEqual(kept, ['/manifest.json']);

      const current = await get(port, `${after.base}main.dart.js`);
      assert.strictEqual(current.res.headers['cache-control'], IMMUTABLE);
      assert.ok(current.body.toString().endsWith(nextJs));

      // A page that is still open from the old build gets the current file, but its old URL is not cached for a year.
      const stale = await get(port, `${before.base}main.dart.js`);
      assert.strictEqual(stale.res.statusCode, 200);
      assert.strictEqual(stale.res.headers['cache-control'], 'no-cache');
      assert.ok(stale.body.toString().endsWith(nextJs));
    }
  );

  await t.test('a versioned URL cannot leave the build folder', async () => {
    fs.writeFileSync(path.join(os.tmpdir(), 'pi-frame-versioned-secret.txt'), 'secret');
    const res = await get(port, `${first.base}..%2F..%2Fpi-frame-versioned-secret.txt`);
    assert.ok(!res.body.toString().includes('secret'));
  });
});

test('buildStamp changes with the daemon version, which rewrites the files it serves', () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'pi-frame-stamp-'));
  writeBuild(dir, 'x');
  assert.notStrictEqual(buildStamp(dir, '1.0.0'), buildStamp(dir, '1.0.1'));
  assert.strictEqual(buildStamp(dir, '1.0.0'), buildStamp(dir, '1.0.0'));
  fs.rmSync(dir, { recursive: true, force: true });
});
