// Shared setup of the emulated-iPhone scripts (remote-iphone-e2e.mjs, measure-iphone.mjs): a real daemon with a
// fresh home, the real web build behind the HTTPS host pf-remote.test, and a forward proxy that a Playwright browser
// uses to reach it. The proxy can add tunnel-like delay and bandwidth limits. See README.md.
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';
import { execFileSync, spawn } from 'node:child_process';
import crypto from 'node:crypto';
import http from 'node:http';
import https from 'node:https';
import net from 'node:net';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

const HERE = path.dirname(fileURLToPath(import.meta.url));
export const REPO = path.resolve(HERE, '../..');
const WS_REQUIRE = createRequire(path.join(REPO, 'apps/agentd/package.json'));
const WebSocket = WS_REQUIRE('ws');
export const playwright = createRequire(
  path.join(process.env.PF_E2E_DIR || path.join(os.homedir(), '.pf-e2e'), 'x.js')
)('playwright');

export const HOST = 'pf-remote.test';
const REMOTE_PORT = 47811;
const TLS_PORT = 47812;
export const PROXY_PORT = 47813;

/** How often the daemon's runtime files are checked while it starts. */
const DAEMON_START_POLL_MS = 100;
const DAEMON_START_POLLS = 100;
/** Time the daemon gets after its runtime files appear, so its listeners are bound. */
const DAEMON_SETTLE_MS = 1200;
/** Grace before a stopping daemon is killed, and before the next one starts. */
const DAEMON_STOP_GRACE_MS = 1500;
const DAEMON_KILL_SETTLE_MS = 500;
const PAIRING_TIMEOUT_MS = 8000;

/**
 * A Playwright device profile. Playwright has no iPhone 18 profiles yet; the 18 Pro and 18 Pro Max screens match the
 * 17 Pro and 17 Pro Max descriptors (Apple's published resolutions at 3x).
 */
export function deviceProfile(name, { fullScreen = false } = {}) {
  const { devices } = playwright;
  const alias = { 'iPhone 18 Pro': 'iPhone 17 Pro', 'iPhone 18 Pro Max': 'iPhone 17 Pro Max' };
  const profile = devices[alias[name] ?? name];
  if (!profile) throw new Error(`Unknown Playwright device profile: ${name}`);
  return {
    ...profile,
    viewport: fullScreen ? { ...profile.screen } : { ...profile.viewport },
    isMobile: fullScreen ? false : profile.isMobile
  };
}

/**
 * One direction of the simulated link: every connection shares its bandwidth, and each chunk arrives `delayMs` after
 * it has been sent. `bytesPerMs` 0 means unlimited.
 */
function linkDirection({ delayMs, bytesPerMs }) {
  let busyUntil = 0;
  return {
    /** Forwards `src` to `dst` through this direction; an end or error reaches `dst` after the data before it. */
    carry(src, dst) {
      // One ordered queue per connection: separate timers due in the same millisecond may fire in any order.
      const queue = [];
      let timer = null;
      const pump = () => {
        timer = null;
        while (queue.length && queue[0].at <= Date.now()) queue.shift().action();
        if (queue.length) timer = setTimeout(pump, Math.max(0, queue[0].at - Date.now()));
      };
      const push = (sentAt, action) => {
        const last = queue.length ? queue[queue.length - 1].at : 0;
        queue.push({ at: Math.max(last, sentAt + delayMs), action });
        if (!timer) timer = setTimeout(pump, Math.max(0, queue[0].at - Date.now()));
      };
      src.on('data', (chunk) => {
        const start = Math.max(Date.now(), busyUntil);
        busyUntil = start + (bytesPerMs > 0 ? chunk.length / bytesPerMs : 0);
        push(busyUntil, () => {
          if (!dst.destroyed) dst.write(chunk);
        });
      });
      src.on('end', () => push(Date.now(), () => dst.end()));
      src.on('error', () => push(Date.now(), () => dst.destroy()));
      dst.on('error', () => src.destroy());
    }
  };
}

/**
 * Starts the HTTPS host and proxy. `link` adds a tunnel-like link between the browser and the host:
 * `{ rttMs, downMbps, upMbps }`; without it the link is direct.
 */
export function createRemoteEnv({ link } = {}) {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'pf-e2e-'));
  execFileSync(
    'openssl',
    [
      'req',
      '-x509',
      '-newkey',
      'rsa:2048',
      '-nodes',
      '-days',
      '2',
      '-subj',
      `/CN=${HOST}`,
      '-addext',
      `subjectAltName=DNS:${HOST}`,
      '-keyout',
      path.join(tmp, 'key.pem'),
      '-out',
      path.join(tmp, 'cert.pem')
    ],
    { stdio: 'ignore', env: { ...process.env, MSYS_NO_PATHCONV: '1' } }
  );
  const home = fs.mkdtempSync(path.join(os.tmpdir(), 'pf-home-'));
  fs.writeFileSync(
    path.join(home, 'config.json'),
    JSON.stringify({
      remote: {
        enabled: true,
        tunnelProvider: 'custom',
        customTunnelUrl: `https://${HOST}`,
        defaultMode: 'control',
        listenerPort: REMOTE_PORT
      }
    })
  );
  const piAgentDir = path.join(home, 'pi-agent');
  const sessionsDir = path.join(piAgentDir, 'sessions');
  fs.mkdirSync(sessionsDir, { recursive: true });

  let daemon;
  /** Starts the daemon; `extraEnv` adds environment variables, such as `PI_FRAME_PI_PATH` for a fake Pi. */
  async function startDaemon(extraEnv = {}) {
    daemon = spawn('node', [`${REPO}/apps/agentd/dist/pi-agentd.cjs`], {
      env: {
        ...process.env,
        PI_FRAME_HOME: home,
        PI_FRAME_WEB_DIR: `${REPO}/apps/pi_frame/build/web`,
        PI_CODING_AGENT_DIR: piAgentDir,
        PI_CODING_AGENT_SESSION_DIR: sessionsDir,
        HOME: home,
        USERPROFILE: home,
        ...extraEnv
      },
      stdio: ['ignore', 'pipe', 'pipe']
    });
    daemon.stdout.on('data', (d) => process.env.PF_LOG && process.stdout.write('[d] ' + d));
    daemon.stderr.on('data', (d) => process.stdout.write('[d!] ' + d));
    const rt = path.join(home, 'runtime', 'daemon.json');
    for (let i = 0; i < DAEMON_START_POLLS; i++) {
      if (fs.existsSync(rt) && fs.existsSync(path.join(home, 'runtime', 'daemon.token'))) break;
      await new Promise((r) => setTimeout(r, DAEMON_START_POLL_MS));
    }
    await new Promise((r) => setTimeout(r, DAEMON_SETTLE_MS));
    const info = JSON.parse(fs.readFileSync(rt, 'utf8'));
    return { port: info.port, token: fs.readFileSync(path.join(home, 'runtime', 'daemon.token'), 'utf8').trim() };
  }
  async function stopDaemon() {
    daemon.kill('SIGTERM');
    await new Promise((r) => setTimeout(r, DAEMON_STOP_GRACE_MS));
    try {
      daemon.kill('SIGKILL');
    } catch {}
    await new Promise((r) => setTimeout(r, DAEMON_KILL_SETTLE_MS));
  }
  function generatePairing({ port, token }) {
    return new Promise((resolve, reject) => {
      const ws = new WebSocket(`ws://127.0.0.1:${port}`);
      ws.on('open', () =>
        ws.send(
          JSON.stringify({
            protocol: 1,
            kind: 'hello',
            id: 'h1',
            ts: Date.now(),
            type: 'connection.hello',
            payload: {
              token,
              client: { name: 'e2e', version: '0', platform: 'test' },
              encoding: 'json',
              capabilities: []
            }
          })
        )
      );
      ws.on('message', (m) => {
        const msg = JSON.parse(m.toString());
        if (msg.kind === 'welcome')
          ws.send(
            JSON.stringify({
              protocol: 1,
              kind: 'command',
              id: 'c1',
              ts: Date.now(),
              sessionId: '@daemon',
              commandId: `cmd_pair_${Date.now()}`,
              type: 'remote.generatePairing',
              payload: {}
            })
          );
        if (msg.kind === 'result' || msg.kind === 'error') {
          ws.close();
          resolve(msg);
        }
      });
      ws.on('error', reject);
      setTimeout(() => reject(new Error('pair timeout')), PAIRING_TIMEOUT_MS);
    });
  }

  /** Every HTTP request that reached the host, in order: method, path, status and response body bytes as sent. */
  const requestLog = [];

  // TLS terminator for pf-remote.test -> remote listener (keeps Host header), incl. WS upgrade
  const tls = https.createServer(
    { key: fs.readFileSync(path.join(tmp, 'key.pem')), cert: fs.readFileSync(path.join(tmp, 'cert.pem')) },
    (req, res) => {
      const p = http.request(
        { host: '127.0.0.1', port: REMOTE_PORT, path: req.url, method: req.method, headers: req.headers },
        (r) => {
          const entry = { method: req.method, path: req.url, status: r.statusCode, bytes: 0 };
          requestLog.push(entry);
          r.on('data', (chunk) => (entry.bytes += chunk.length));
          res.writeHead(r.statusCode, r.headers);
          r.pipe(res);
        }
      );
      p.on('error', () => {
        res.writeHead(502);
        res.end();
      });
      req.pipe(p);
    }
  );
  tls.on('upgrade', (req, sock, head) => {
    const up = net.connect(REMOTE_PORT, '127.0.0.1', () => {
      up.write(
        `${req.method} ${req.url} HTTP/1.1\r\n` +
          Object.entries(req.headers)
            .map(([k, v]) => `${k}: ${v}`)
            .join('\r\n') +
          '\r\n\r\n'
      );
      up.write(head);
      up.pipe(sock);
      sock.pipe(up);
    });
    up.on('error', () => sock.destroy());
    sock.on('error', () => up.destroy());
  });
  tls.listen(TLS_PORT);

  // Forward proxy: every CONNECT goes to the TLS terminator, through the simulated link when one is given.
  const toBrowser = link && linkDirection({ delayMs: link.rttMs / 2, bytesPerMs: (link.downMbps * 1e6) / 8 / 1000 });
  const toHost = link && linkDirection({ delayMs: link.rttMs / 2, bytesPerMs: (link.upMbps * 1e6) / 8 / 1000 });
  const proxy = http.createServer((q, s) => {
    s.writeHead(405);
    s.end();
  });
  proxy.on('connect', (req, sock, head) => {
    const up = net.connect(TLS_PORT, '127.0.0.1', () => {
      sock.write('HTTP/1.1 200 Connection Established\r\n\r\n');
      up.write(head);
      if (link) {
        toHost.carry(sock, up);
        toBrowser.carry(up, sock);
      } else {
        up.pipe(sock);
        sock.pipe(up);
      }
    });
    if (!link) {
      up.on('error', () => sock.destroy());
      sock.on('error', () => up.destroy());
    }
  });
  proxy.listen(PROXY_PORT);

  return {
    home,
    sessionsDir,
    startDaemon,
    stopDaemon,
    generatePairing,
    daemonLog: () => path.join(home, 'runtime', 'daemon.log'),
    /** How many HTTP requests have reached the host so far: pass it to `requestsSince` later. */
    requestCount: () => requestLog.length,
    /** The SHA-256 of the host certificate's public key, for Chromium's --ignore-certificate-errors-spki-list. */
    certSpkiHash: () =>
      crypto
        .createHash('sha256')
        .update(
          new crypto.X509Certificate(fs.readFileSync(path.join(tmp, 'cert.pem'))).publicKey.export({
            type: 'spki',
            format: 'der'
          })
        )
        .digest('base64'),
    /** The HTTP requests that reached the host after the first `from` ones (WebSocket upgrades are not listed). */
    requestsSince: (from) => requestLog.slice(from),
    close() {
      try {
        daemon?.kill('SIGKILL');
      } catch {}
      tls.close();
      proxy.close();
    }
  };
}
