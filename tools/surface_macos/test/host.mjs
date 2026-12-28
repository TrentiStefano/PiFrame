// Drives the probe over its pipe and owns the listeners, so that a sandboxed probe can be checked too.
import { spawn } from 'node:child_process';
import dgram from 'node:dgram';
import { readFileSync } from 'node:fs';
import net from 'node:net';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
// The page scripts are the ones the Windows renderer ships.
const web = join(here, '..', '..', '..', 'apps', 'surface_host_windows', 'web');
const pageScripts = {
  canvas: readFileSync(join(web, 'canvas.js'), 'utf8'),
  document: readFileSync(join(web, 'document.js'), 'utf8')
};
const canvasPage = readFileSync(join(web, 'canvas.html'), 'utf8');
const executable = (name) => join(here, '..', 'bin', `${name}.app`, 'Contents', 'MacOS', 'SurfaceProbe');
export const theme = {
  dark: true,
  background: '#1c2432',
  text: '#f8fafc',
  muted: '#94a3b8',
  accent: '#5f9fc5',
  border: '#2e3c53'
};
export const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
export const page = (body) =>
  `<!doctype html><body><script>onmessage = async ({data}) => { if (data.type !== 'start') return; ${body} };</script>`;
export const worker = (body) => `onmessage = async ({data}) => { if (data.type !== 'start') return; ${body} };`;

export function open(
  kind,
  source,
  { layers = [], sandboxed = false, supervised = false, args = [], libraries = [] } = {}
) {
  const child = spawn(executable(sandboxed ? 'SurfaceProbeSandboxed' : 'SurfaceProbe'), [
    '--layers',
    layers.join(','),
    ...(supervised ? [] : ['--unsupervised']),
    ...args
  ]);
  const events = [];
  const waiting = new Set();
  let rest = '';
  let errors = '';
  child.stdout.setEncoding('utf8');
  child.stdout.on('data', (chunk) => {
    const parts = (rest + chunk).split('\n');
    rest = parts.pop();
    for (const part of parts) {
      const event = JSON.parse(part);
      events.push(event);
      for (const waiter of [...waiting]) waiter(event);
    }
  });
  child.stderr.on('data', (chunk) => (errors += chunk));
  child.stdin.on('error', () => {});
  const exited = new Promise((resolve) => child.on('exit', resolve));
  const host = {
    child,
    events,
    exited,
    errors: () => errors,
    send: (command) => child.stdin.write(JSON.stringify(command) + '\n'),
    messages: () => events.filter((e) => e.event === 'message').map((e) => e.text),
    refused: () => events.filter((e) => e.event === 'refused').map((e) => e.what),
    /** The first event after `from` that fits, or null when time is up or the probe ended. */
    until(name, ms = 20000, from = 0) {
      const fits = (e) => (typeof name === 'string' ? e.event === name : name(e));
      const found = events.slice(from).find(fits);
      if (found) return Promise.resolve(found);
      return new Promise((resolve) => {
        const done = (value) => {
          clearTimeout(timer);
          waiting.delete(waiter);
          resolve(value);
        };
        const waiter = (event) => fits(event) && done(event);
        const timer = setTimeout(() => done(null), ms);
        waiting.add(waiter);
        exited.then(() => done(null));
      });
    },
    /** Sends a command and waits for its own answer. */
    async ask(command, answer, ms) {
      const from = events.length;
      host.send(command);
      return host.until(answer, ms, from);
    },
    evaluate: async (code, ms) => {
      const answer = await host.ask({ do: 'evaluate', code }, 'evaluated', ms);
      return answer === null ? 'no answer' : (answer.value ?? `Error ${answer.error}`);
    },
    async start({ width = 480, height = 320, data = {} } = {}) {
      const loaded = await host.ask(
        { do: 'load', kind, source, libraries, pageScript: pageScripts[kind], canvasPage },
        'loaded',
        30000
      );
      if (loaded && !loaded.error) host.send({ do: 'post', message: { type: 'start', data, theme, width, height } });
      return loaded;
    },
    async close() {
      child.stdin.end();
      const ended = await Promise.race([exited.then(() => true), sleep(5000)]);
      if (!ended) child.kill('SIGKILL');
    }
  };
  return host;
}

/** A listener of its own on this computer: whether anything arrived is all it knows. */
export async function listener(datagram, address = '127.0.0.1') {
  let reached = false;
  if (datagram) {
    const socket = dgram.createSocket('udp4', () => (reached = true));
    await new Promise((resolve) => socket.bind(0, address, resolve));
    return { port: socket.address().port, reached: () => reached, close: () => socket.close() };
  }
  const server = net.createServer((socket) => {
    reached = true;
    socket.on('error', () => {});
    socket.destroy();
  });
  await new Promise((resolve) => server.listen(0, address, resolve));
  return { port: server.address().port, reached: () => reached, close: () => server.close() };
}

/** Runs `jobs` a few at a time. */
export async function pool(jobs, width) {
  const results = [];
  let next = 0;
  await Promise.all(
    Array.from({ length: width }, async () => {
      while (next < jobs.length) {
        const mine = next++;
        results[mine] = await jobs[mine]();
      }
    })
  );
  return results;
}
