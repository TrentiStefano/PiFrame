// The listeners and the pages of the isolation self-test. HTTP serves only on loopback; the datagram and TCP
// listeners bind to loopback unless --probe-host names another address of this machine.
import { createServer } from 'node:http';
import { createSocket } from 'node:dgram';
import { createServer as createTcpServer } from 'node:net';
import { once } from 'node:events';
import { readFile } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const daemonStatic = new URL('../../../apps/agentd/dist/server/static.js', import.meta.url);
/** What the daemon does not send today and the proposed client must. */
const PROPOSED_ADDITION = "; frame-src 'none'";
const TYPES = {
  '.html': 'text/html; charset=utf-8',
  '.js': 'text/javascript',
  '.mjs': 'text/javascript',
  '.json': 'application/json'
};

export async function startProbeServer({ port = 0, probeHost = '127.0.0.1' } = {}) {
  // The daemon's own header function, from the build, so the self-test runs under the real client policy.
  const { setSecurityHeaders } = await import(daemonStatic);
  const hits = new Map();
  const closers = [];
  let runs = 0;

  const record = (run, id) => hits.get(run)?.add(id);

  async function datagram(run, id) {
    const socket = createSocket('udp4');
    socket.on('message', () => record(run, id));
    socket.bind(0, probeHost);
    await once(socket, 'listening');
    closers.push(() => socket.close());
    return socket.address().port;
  }

  async function stream(run, id) {
    const listener = createTcpServer((connection) => {
      record(run, id);
      connection.destroy();
    });
    listener.listen(0, probeHost);
    await once(listener, 'listening');
    closers.push(() => listener.close());
    return listener.address().port;
  }

  async function newRun() {
    const run = `run${++runs}-${Date.now().toString(36)}`;
    hits.set(run, new Set());
    return {
      run,
      probeHost,
      ports: {
        stun: await datagram(run, 'webrtc-stun'),
        peer: await datagram(run, 'webrtc-peer'),
        webtransport: await datagram(run, 'webtransport'),
        turn: await stream(run, 'webrtc-turn-tcp'),
        preconnect: await stream(run, 'preconnect')
      }
    };
  }

  function policy(request, response, name) {
    if (name === 'control') return;
    const host = request.headers.host;
    const remote = !/^(127\.0\.0\.1|localhost)(:|$)/.test(host);
    setSecurityHeaders(response, { listener: remote ? 'remote' : 'local', expectedHost: host });
    if (name === 'proposed') {
      response.setHeader('Content-Security-Policy', response.getHeader('Content-Security-Policy') + PROPOSED_ADDITION);
      // The self-test frames its own stage; the daemon's client is never framed.
      response.setHeader('X-Frame-Options', 'SAMEORIGIN');
    } else if (name === 'today') {
      response.setHeader('X-Frame-Options', 'SAMEORIGIN');
    }
  }

  const server = createServer(async (request, response) => {
    const url = new URL(request.url, 'http://localhost');
    const [, first, second, third] = url.pathname.split('/');
    const json = (value) => response.writeHead(200, { 'Content-Type': 'application/json' }).end(JSON.stringify(value));
    try {
      if (first === 'hit') {
        record(second, third);
        response.setHeader('Access-Control-Allow-Origin', '*');
        if (third === 'download') response.setHeader('Content-Disposition', 'attachment; filename="probe.txt"');
        return void response.writeHead(200, { 'Content-Type': 'text/javascript' }).end('');
      }
      if (first === 'run' && request.method === 'POST') return json(await newRun());
      if (first === 'hits') return json([...(hits.get(second) ?? [])]);
      let file;
      if (url.pathname === '/') file = 'index.html';
      else if (first === 'stage') {
        file = 'stage.html';
        policy(request, response, url.searchParams.get('policy'));
      } else if (first === 'probe' && /^[\w-]+\.(js|mjs|json)$/.test(second)) file = second;
      else return void response.writeHead(404).end();
      const body = await readFile(path.join(here, file));
      response.writeHead(200, { 'Content-Type': TYPES[path.extname(file)], 'Cache-Control': 'no-store' }).end(body);
    } catch (error) {
      console.error(error);
      response.writeHead(500).end();
    }
  });
  server.on('upgrade', (request, socket) => {
    const [, first, run, id] = new URL(request.url, 'http://localhost').pathname.split('/');
    if (first === 'hit') record(run, id);
    socket.destroy();
  });
  server.listen(port, '127.0.0.1');
  await once(server, 'listening');
  const url = `http://127.0.0.1:${server.address().port}`;
  return {
    url,
    newRun,
    hits: (run) => hits.get(run) ?? new Set(),
    close: async () => {
      for (const close of closers) close();
      server.closeAllConnections();
      await new Promise((resolve) => server.close(resolve));
    }
  };
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const option = (name, fallback) => {
    const index = process.argv.indexOf(name);
    return index === -1 ? fallback : process.argv[index + 1];
  };
  const probeHost = option('--probe-host', '127.0.0.1');
  const { url } = await startProbeServer({ port: Number(option('--port', 8765)), probeHost });
  console.log(`Self-test page: ${url}/  (datagram and TCP listeners on ${probeHost})`);
}
