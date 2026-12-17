import * as http from 'node:http';
import * as fs from 'node:fs';
import * as path from 'node:path';
import * as zlib from 'node:zlib';
import * as crypto from 'node:crypto';

/**
 * Efficient static file delivery for the Flutter web build, tuned for phones behind a tunnel (ADR 0029):
 *  - Version-stamped URLs: the page (index.html) is `no-cache` and is rewritten on serving so its base href is
 *    `/v/<build stamp>/`. Every file it loads (main.dart.js, CanvasKit, assets and fonts) resolves under that folder
 *    and is served with an immutable one-year lifetime, so a repeat launch revalidates only the page. A new build
 *    changes the stamp, and so every URL, so a stale app cannot be loaded.
 *  - Unversioned URLs (pages from before this change) still work, with ETag + `no-cache` revalidation.
 *  - Brotli/gzip compression cached in memory (main.dart.js ~4MB, canvaskit wasm ~7MB)
 *  - Flutter's own service worker is neutralised: its cache-first strategy served a stale app shell
 *    after PiFrame/daemon updates, which surfaced as an empty page on the phone.
 */

const COMPRESSIBLE = new Set([
  '.html',
  '.js',
  '.mjs',
  '.css',
  '.json',
  '.wasm',
  '.svg',
  '.map',
  '.ttf',
  '.otf',
  '.bin',
  '.symbols',
  ''
]);
const MAX_CACHED_FILE_BYTES = 24 * 1024 * 1024;
const MAX_CACHE_TOTAL_BYTES = 160 * 1024 * 1024;

interface CachedAsset {
  key: string;
  etag: string;
  raw: Buffer;
  br?: Promise<Buffer>;
  gzip?: Promise<Buffer>;
}

const assetCache = new Map<string, CachedAsset>();
let assetCacheBytes = 0;

/** Replaces any previously installed Flutter service worker with one that removes itself. */
export const SELF_DESTRUCT_SERVICE_WORKER = `// PiFrame: the web app does not use a service worker. This script removes legacy ones.
self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', (event) => {
  event.waitUntil((async () => {
    try {
      const keys = await caches.keys();
      await Promise.all(keys.map((k) => caches.delete(k)));
    } catch (e) {}
    try { await self.registration.unregister(); } catch (e) {}
    try {
      const clients = await self.clients.matchAll({ type: 'window' });
      clients.forEach((c) => { try { c.navigate(c.url); } catch (e) {} });
    } catch (e) {}
  })());
});
self.addEventListener('fetch', () => {});
`;

/** The folder that version-stamped URLs live in: `/v/<build stamp>/<file of the web build>`. */
export const VERSIONED_PREFIX = '/v/';
/** A version-stamped file never changes at its URL, so the browser keeps it for a year without asking again. */
export const IMMUTABLE_CACHE_CONTROL = 'public, max-age=31536000, immutable';
/** The page, unversioned files and files of a retired build: revalidated on every use. */
export const REVALIDATE_CACHE_CONTROL = 'no-cache';
const STAMP_LENGTH = 16;
const VERSIONED_PATH = new RegExp(`^${VERSIONED_PREFIX}([0-9a-f]{${STAMP_LENGTH}})(/.*)?$`);
/** Bump when the way the daemon rewrites served files changes, so phones drop files cached under old stamps. */
const STAMP_SCHEME = 'piframe-web-1';
/** How long a computed build stamp is trusted for versioned file requests; the page always recomputes it. */
const BUILD_STAMP_TTL_MS = 2000;

/**
 * The build stamp of a web build: a hash of the daemon version and of every file's path, size and modification
 * time. Any rebuild, any changed file, and any daemon update give a new stamp.
 */
export function buildStamp(staticDir: string, daemonVersion: string): string {
  const entries: string[] = [];
  const walk = (dir: string, rel: string): void => {
    for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
      const childRel = rel ? `${rel}/${entry.name}` : entry.name;
      const child = path.join(dir, entry.name);
      if (entry.isDirectory()) walk(child, childRel);
      else if (entry.isFile()) {
        const stat = fs.statSync(child);
        entries.push(`${childRel}\0${stat.size}\0${Math.floor(stat.mtimeMs)}`);
      }
    }
  };
  walk(staticDir, '');
  entries.sort();
  const hash = crypto.createHash('sha256').update(`${STAMP_SCHEME}\0${daemonVersion}\0`);
  for (const entry of entries) hash.update(`${entry}\n`);
  return hash.digest('hex').slice(0, STAMP_LENGTH);
}

const stampMemo = new Map<string, { stamp: string; at: number }>();

/**
 * The current build stamp of `staticDir`. `fresh` recomputes it (the page does, once per launch); otherwise a stamp
 * computed in the last BUILD_STAMP_TTL_MS is reused, unless it differs from `expected`.
 */
export function currentBuildStamp(
  staticDir: string,
  daemonVersion: string,
  opts: { fresh?: boolean; expected?: string } = {}
): string {
  const key = `${staticDir}\0${daemonVersion}`;
  const memo = stampMemo.get(key);
  const now = Date.now();
  if (memo && !opts.fresh && now - memo.at < BUILD_STAMP_TTL_MS && memo.stamp === opts.expected) return memo.stamp;
  const stamp = buildStamp(staticDir, daemonVersion);
  stampMemo.set(key, { stamp, at: now });
  return stamp;
}

/** Splits `/v/<stamp>/<rest>` into the stamp and `/<rest>`; undefined for an unversioned path. */
export function splitVersionedPath(pathname: string): { stamp: string; rest: string } | undefined {
  const match = VERSIONED_PATH.exec(pathname);
  if (!match?.[1]) return undefined;
  return { stamp: match[1], rest: match[2] || '/' };
}

/**
 * Rewrites the page so every file it names resolves under `/v/<stamp>/`: the base href becomes the versioned folder.
 * The install manifest stays at the root, because the home-screen app opens at its start URL (".") and that must
 * not name a build that a later build retires. With viewportDebug the page also carries
 * `<meta name="pf-debug" content="viewport">`, which turns on the on-device viewport panel (web/pair_bootstrap.js).
 */
export function rewriteIndexHtml(html: string, stamp: string, options: { viewportDebug?: boolean } = {}): string {
  const debug = options.viewportDebug ? '\n  <meta name="pf-debug" content="viewport">' : '';
  const base = `<base href="${VERSIONED_PREFIX}${stamp}/">${debug}`;
  let out = /<base\s[^>]*>/i.test(html)
    ? html.replace(/<base\s[^>]*>/i, base)
    : html.replace(/<head(\s[^>]*)?>/i, (head) => `${head}\n  ${base}`);
  out = out.replace(
    /(<link\b[^>]*\brel="manifest"[^>]*\bhref=")(?![a-z]+:|\/)([^"]+)"/i,
    (_m, start: string, href: string) => `${start}/${href}"`
  );
  return out;
}

/** Removes the service worker registration from the generated flutter_bootstrap.js. */
export function stripServiceWorkerSettings(source: string): string {
  return source.replace(/serviceWorkerSettings\s*:\s*\{[\s\S]*?\}\s*,?/, '');
}

function weakEtag(buf: Buffer | { size: number; mtimeMs: number }): string {
  if (Buffer.isBuffer(buf)) {
    return `"${crypto.createHash('sha1').update(buf).digest('base64url').slice(0, 22)}"`;
  }
  return `W/"${buf.size.toString(16)}-${Math.floor(buf.mtimeMs).toString(16)}"`;
}

function loadAsset(filePath: string, stat: fs.Stats, transform?: (s: string) => string, variant = ''): CachedAsset {
  const key = `${filePath}|${stat.size}|${Math.floor(stat.mtimeMs)}|${variant}`;
  const hit = assetCache.get(key);
  if (hit) return hit;

  let raw = fs.readFileSync(filePath);
  if (transform) raw = Buffer.from(transform(raw.toString('utf8')), 'utf8');
  const asset: CachedAsset = { key, etag: weakEtag(raw), raw };

  // Drop superseded versions of the same file, then enforce the global budget.
  const prefix = `${filePath}|`;
  for (const [k, v] of assetCache) {
    if (k.startsWith(prefix)) {
      assetCacheBytes -= v.raw.length;
      assetCache.delete(k);
    }
  }
  if (assetCacheBytes + raw.length > MAX_CACHE_TOTAL_BYTES) {
    assetCache.clear();
    assetCacheBytes = 0;
  }
  assetCache.set(key, asset);
  assetCacheBytes += raw.length;
  return asset;
}

function brotli(asset: CachedAsset): Promise<Buffer> {
  asset.br ??= new Promise<Buffer>((resolve, reject) =>
    zlib.brotliCompress(
      asset.raw,
      {
        params: {
          [zlib.constants.BROTLI_PARAM_QUALITY]: 6,
          [zlib.constants.BROTLI_PARAM_SIZE_HINT]: asset.raw.length
        }
      },
      (err, out) => (err ? reject(err) : resolve(out))
    )
  );
  return asset.br;
}

function gzip(asset: CachedAsset): Promise<Buffer> {
  asset.gzip ??= new Promise<Buffer>((resolve, reject) =>
    zlib.gzip(asset.raw, { level: 6 }, (err, out) => (err ? reject(err) : resolve(out)))
  );
  return asset.gzip;
}

function etagMatches(header: string | string[] | undefined, etag: string): boolean {
  if (!header) return false;
  const value = Array.isArray(header) ? header.join(',') : header;
  if (value.trim() === '*') return true;
  const strip = (t: string) => t.trim().replace(/^W\//, '');
  const target = strip(etag);
  return value.split(',').some((t) => strip(t) === target);
}

export interface ServeFileOptions {
  filePath: string;
  contentType: string;
  /** The page only: the build stamp its versioned URLs carry (see rewriteIndexHtml). */
  indexStamp?: string;
  /** Cache-Control of the response; REVALIDATE_CACHE_CONTROL when not given. */
  cacheControl?: string;
}

/** Special files that need content rewriting or replacement. */
function specialContent(
  filePath: string,
  indexStamp?: string
): { transform?: (s: string) => string; fixed?: string; variant?: string } {
  const base = path.basename(filePath);
  if (indexStamp !== undefined && base === 'index.html') {
    // A development daemon started with PI_FRAME_WEB_DEBUG=viewport shows the viewport panel on every client,
    // the home-screen app included (docs/pr-verification.md#on-an-iphone).
    const viewportDebug = process.env.PI_FRAME_WEB_DEBUG === 'viewport';
    return { transform: (html) => rewriteIndexHtml(html, indexStamp, { viewportDebug }), variant: indexStamp };
  }
  if (base === 'flutter_bootstrap.js') return { transform: stripServiceWorkerSettings };
  if (base === 'flutter_service_worker.js') return { fixed: SELF_DESTRUCT_SERVICE_WORKER };
  return {};
}

export async function sendStaticFile(
  req: http.IncomingMessage,
  res: http.ServerResponse,
  opts: ServeFileOptions
): Promise<void> {
  const { filePath, contentType } = opts;
  const stat = fs.statSync(filePath);
  const ext = path.extname(filePath).toLowerCase();
  const special = specialContent(filePath, opts.indexStamp);
  const isHead = req.method === 'HEAD';

  const baseHeaders: Record<string, string | number> = {
    'Content-Type': contentType,
    // Revalidate unless the URL carries the current build stamp: a stale copy would mix versions.
    'Cache-Control': opts.cacheControl ?? REVALIDATE_CACHE_CONTROL,
    Vary: 'Accept-Encoding'
  };

  const cacheable =
    Boolean(special.transform || special.fixed) || (COMPRESSIBLE.has(ext) && stat.size <= MAX_CACHED_FILE_BYTES);

  if (!cacheable) {
    // Large/binary media: stream straight from disk (already compressed formats).
    const etag = weakEtag(stat);
    baseHeaders.ETag = etag;
    if (etagMatches(req.headers['if-none-match'], etag)) {
      res.writeHead(304, baseHeaders);
      res.end();
      return;
    }
    res.writeHead(200, { ...baseHeaders, 'Content-Length': stat.size });
    if (isHead) res.end();
    else fs.createReadStream(filePath).pipe(res);
    return;
  }

  let asset: CachedAsset;
  if (special.fixed !== undefined) {
    const raw = Buffer.from(special.fixed, 'utf8');
    asset = { key: 'fixed', etag: weakEtag(raw), raw };
  } else {
    asset = loadAsset(filePath, stat, special.transform, special.variant);
  }
  baseHeaders.ETag = asset.etag;

  if (etagMatches(req.headers['if-none-match'], asset.etag)) {
    res.writeHead(304, baseHeaders);
    res.end();
    return;
  }

  let body = asset.raw;
  const acceptEncoding = String(req.headers['accept-encoding'] ?? '');
  if (COMPRESSIBLE.has(ext) && asset.raw.length > 512) {
    try {
      if (/\bbr\b/.test(acceptEncoding)) {
        body = await brotli(asset);
        baseHeaders['Content-Encoding'] = 'br';
      } else if (/\bgzip\b/.test(acceptEncoding)) {
        body = await gzip(asset);
        baseHeaders['Content-Encoding'] = 'gzip';
      }
    } catch {
      body = asset.raw;
      delete baseHeaders['Content-Encoding'];
    }
  }

  if (res.writableEnded || res.destroyed) return;
  res.writeHead(200, { ...baseHeaders, 'Content-Length': body.length });
  res.end(isHead ? undefined : body);
}

// Delay before static assets are pre-compressed in the background, so startup is not slowed.
const BROTLI_WARMUP_DELAY_MS = 1500;

/** Pre-compresses the heavy startup files so the first phone to connect does not pay for it. */
export function warmStaticCache(staticDir: string | undefined): void {
  if (!staticDir) return;
  const targets = [
    'flutter_bootstrap.js',
    'main.dart.js',
    path.join('canvaskit', 'canvaskit.wasm'),
    path.join('canvaskit', 'canvaskit.js')
  ];
  setTimeout(() => {
    void (async () => {
      for (const rel of targets) {
        try {
          const filePath = path.join(staticDir, rel);
          if (!fs.existsSync(filePath)) continue;
          const stat = fs.statSync(filePath);
          if (stat.size > MAX_CACHED_FILE_BYTES) continue;
          const asset = loadAsset(filePath, stat, specialContent(filePath).transform);
          await brotli(asset);
        } catch {
          // best effort
        }
      }
    })();
  }, BROTLI_WARMUP_DELAY_MS).unref?.();
}
