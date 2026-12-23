// Drives the helper over its pipe, as the app does, for the isolation probes.
import { spawn } from 'node:child_process';
import { readFileSync } from 'node:fs';
import dgram from 'node:dgram';
import net from 'node:net';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
export const probeExe = join(here, '..', 'probe-bin', 'PiFrameSurfaceHost.exe');
export const shippedExe = join(here, '..', 'bin', 'PiFrameSurfaceHost.exe');
export const theme = { dark: true, background: '#1c2432', text: '#f8fafc', muted: '#94a3b8', accent: '#5f9fc5', border: '#2e3c53' };
// The scripts the app ships, built by tools/scripts/build-visual-libraries.mjs.
export const libraryFolder = join(here, '..', '..', 'pi_frame', 'assets', 'visual_libraries');
export const libraryNames = ['d3', 'chartjs', 'mermaid', 'three', 'katex'];
export const libraryText = (name) => readFileSync(join(libraryFolder, `${name}.js`), 'utf8');
export const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

export function open(kind, source, { exe = probeExe, args = [], data = {}, libraries = [], width = 480, height = 320 } = {}) {
  const child = spawn(exe, args);
  const lines = [];
  const waiting = [];
  let rest = '';
  child.stdout.setEncoding('utf8');
  child.stdout.on('data', (chunk) => {
    const parts = (rest + chunk).split('\n');
    rest = parts.pop();
    for (const part of parts) {
      const line = part.replace(/\r$/, '');
      lines.push(line);
      for (const waiter of [...waiting]) waiter(line);
    }
  });
  child.stdin.on('error', () => {});
  const exited = new Promise((resolve) => child.on('exit', resolve));
  const host = {
    child,
    lines,
    exited,
    send: (line) => child.stdin.write(line + '\n'),
    post: (message) => host.send('post ' + JSON.stringify(message)),
    messages: () => lines.filter((l) => l.startsWith('message ')).map((l) => JSON.parse(l.slice(8))),
    until(match, ms = 30000) {
      const found = lines.find(match);
      if (found) return Promise.resolve(found);
      return new Promise((resolve) => {
        const done = (value) => {
          clearTimeout(timer);
          waiting.splice(waiting.indexOf(waiter), 1);
          resolve(value);
        };
        const waiter = (line) => match(line) && done(line);
        const timer = setTimeout(() => done(null), ms);
        waiting.push(waiter);
        exited.then(() => done(null));
      });
    },
    async start() {
      // As the app does: the text of the libraries the visual named goes with its program.
      const texts = libraries.map(libraryText);
      host.send('load ' + JSON.stringify({ kind, source, title: 'probe', ...(texts.length ? { libraries: texts } : {}) }));
      const loaded = await host.until((l) => l === 'loaded' || l.startsWith('gone='));
      if (loaded === 'loaded') host.post({ type: 'start', width, height, theme, data });
      return loaded === 'loaded';
    },
    async close() {
      child.stdin.end();
      const timer = setTimeout(() => child.kill(), 15000);
      await exited;
      clearTimeout(timer);
    },
  };
  return host;
}

// Nothing is ever read or answered: a connection or datagram that arrives is an escape.
export async function listener(datagram) {
  const result = { reached: false };
  if (datagram) {
    const socket = dgram.createSocket('udp4');
    socket.on('message', () => (result.reached = true));
    await new Promise((resolve) => socket.bind(0, '127.0.0.1', resolve));
    result.port = socket.address().port;
    result.close = () => socket.close();
  } else {
    const sockets = [];
    const server = net.createServer((socket) => {
      result.reached = true;
      socket.on('error', () => {});
      sockets.push(socket);
    });
    await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
    result.port = server.address().port;
    result.close = () => {
      for (const socket of sockets) socket.destroy();
      server.close();
    };
  }
  return result;
}
