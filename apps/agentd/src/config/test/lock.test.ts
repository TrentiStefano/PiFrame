import test, { type TestContext } from 'node:test';
import * as assert from 'node:assert/strict';
import { spawn, type ChildProcess } from 'node:child_process';
import { once } from 'node:events';
import * as fs from 'node:fs';
import * as http from 'node:http';
import type { AddressInfo } from 'node:net';
import * as os from 'node:os';
import * as path from 'node:path';
import { fileURLToPath } from 'node:url';
import { acquireSingleInstanceLock, getLockFilePath } from '../lock.js';
import { writeRuntimeInfo } from '../runtime.js';

const LOCK_MODULE = new URL('../lock.js', import.meta.url).href;
const LONG_AGO_MS = 60 * 60 * 1000;

function useTempHome(t: TestContext): string {
  const previous = process.env.PI_FRAME_HOME;
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'piframe-lock-'));
  process.env.PI_FRAME_HOME = dir;
  t.after(() => {
    if (previous === undefined) delete process.env.PI_FRAME_HOME;
    else process.env.PI_FRAME_HOME = previous;
    fs.rmSync(dir, { recursive: true, force: true });
  });
  return dir;
}

/** A live process that is not a PiFrame daemon. */
async function liveProcess(t: TestContext): Promise<number> {
  const child = spawn(process.execPath, ['-e', 'setInterval(() => {}, 1000)'], { stdio: 'ignore' });
  t.after(() => child.kill());
  await once(child, 'spawn');
  assert.ok(child.pid);
  return child.pid;
}

async function serve(t: TestContext, handler: http.RequestListener): Promise<number> {
  const server = http.createServer(handler);
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  t.after(() => {
    server.closeAllConnections();
    server.close();
  });
  return (server.address() as AddressInfo).port;
}

async function closedPort(): Promise<number> {
  const server = http.createServer();
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  const { port } = server.address() as AddressInfo;
  server.close();
  await once(server, 'close');
  return port;
}

function writeLock(content: string, ageMs = 0): void {
  fs.writeFileSync(getLockFilePath(), content, 'utf8');
  const time = new Date(Date.now() - ageMs);
  fs.utimesSync(getLockFilePath(), time, time);
}

function writeInfo(pid: number, port: number): void {
  writeRuntimeInfo({ port, pid, version: '1.7.0', startedAt: Date.now(), protocol: 1 });
}

function answerHealth(pid: number): http.RequestListener {
  return (_req, res) => {
    res.writeHead(200, { 'Content-Type': 'application/json' });
    res.end(JSON.stringify({ ok: true, version: '1.7.0', pid, uptime: 1 }));
  };
}

const lockContent = (): string => fs.readFileSync(getLockFilePath(), 'utf8');

async function assertTakenOver(): Promise<void> {
  const handle = await acquireSingleInstanceLock();
  assert.ok(handle, 'the stale lock must not stop this daemon');
  assert.equal(lockContent(), String(process.pid));
  handle.release();
  assert.equal(fs.existsSync(getLockFilePath()), false);
}

async function assertHeldBy(pid: number): Promise<void> {
  assert.equal(await acquireSingleInstanceLock(), null);
  assert.equal(lockContent(), String(pid));
}

// Windows reuses process ids quickly: a killed daemon's id went to a build tool, and the next daemon start
// exited because "another daemon" was active.
test('a lock whose pid now belongs to an unrelated process is taken over when the port is closed', async (t) => {
  useTempHome(t);
  const pid = await liveProcess(t);
  writeLock(String(pid), 1000);
  writeInfo(pid, await closedPort());
  await assertTakenOver();
});

test('a lock is taken over when another daemon or program answers on the recorded port', async (t) => {
  useTempHome(t);
  const pid = await liveProcess(t);
  writeLock(String(pid), 1000);
  writeInfo(pid, await serve(t, answerHealth(pid + 1)));
  await assertTakenOver();

  writeLock(String(pid), 1000);
  writeInfo(pid, await serve(t, (_req, res) => res.end('<html></html>')));
  await assertTakenOver();
});

test('an old lock of a live unrelated process with no daemon.json is taken over', async (t) => {
  useTempHome(t);
  writeLock(String(await liveProcess(t)), LONG_AGO_MS);
  await assertTakenOver();
});

test('a lock left with this very process id is taken over', async (t) => {
  useTempHome(t);
  writeLock(String(process.pid));
  await assertTakenOver();
});

test('a lock of a dead process and an old corrupt lock are taken over', async (t) => {
  useTempHome(t);
  const child = spawn(process.execPath, ['-e', ''], { stdio: 'ignore' });
  await once(child, 'exit');
  writeLock(String(child.pid));
  await assertTakenOver();

  writeLock('not a pid', LONG_AGO_MS);
  await assertTakenOver();
});

test('a running daemon keeps its lock, however old', async (t) => {
  useTempHome(t);
  const pid = await liveProcess(t);
  writeLock(String(pid), LONG_AGO_MS);
  writeInfo(pid, await serve(t, answerHealth(pid)));
  await assertHeldBy(pid);
});

test('a busy daemon that does not answer in time keeps its lock', async (t) => {
  useTempHome(t);
  const pid = await liveProcess(t);
  writeLock(String(pid), LONG_AGO_MS);
  writeInfo(pid, await serve(t, () => {}));
  await assertHeldBy(pid);
});

test('a daemon that is still starting keeps its lock', async (t) => {
  useTempHome(t);
  const pid = await liveProcess(t);
  writeLock(String(pid));
  await assertHeldBy(pid);

  // daemon.json still describes the daemon that crashed before it.
  writeInfo(pid + 1, await closedPort());
  await assertHeldBy(pid);
});

test('a starting daemon that got the pid of the crashed one keeps its lock', async (t) => {
  const home = useTempHome(t);
  const pid = await liveProcess(t);
  writeInfo(pid, await closedPort());
  const crashed = new Date(Date.now() - LONG_AGO_MS);
  fs.utimesSync(path.join(home, 'runtime', 'daemon.json'), crashed, crashed);
  writeLock(String(pid));
  await assertHeldBy(pid);
});

test('a lock that another daemon has created but not filled yet is not removed', async (t) => {
  useTempHome(t);
  writeLock('');
  assert.equal(await acquireSingleInstanceLock(), null);
  assert.equal(lockContent(), '');
});

test('a daemon that took the stale lock over during the check is not displaced', async (t) => {
  useTempHome(t);
  const stale = await liveProcess(t);
  const winner = await liveProcess(t);
  const port = await serve(t, (req, res) => {
    writeLock(String(winner));
    answerHealth(stale + 1)(req, res);
  });
  writeLock(String(stale), 1000);
  writeInfo(stale, port);
  await assertHeldBy(winner);
});

test('a takeover left unfinished by a crash does not block the next start', async (t) => {
  useTempHome(t);
  writeLock(String(await liveProcess(t)), LONG_AGO_MS);
  const claim = `${getLockFilePath()}.takeover`;
  fs.writeFileSync(claim, '');
  assert.equal(await acquireSingleInstanceLock(), null, 'a fresh claim belongs to a daemon that is taking over');
  const old = new Date(Date.now() - LONG_AGO_MS);
  fs.utimesSync(claim, old, old);
  await assertTakenOver();
  assert.equal(fs.existsSync(claim), false);
});

test('of several daemons racing for a stale lock exactly one gets it', { timeout: 10_000 }, async (t) => {
  const home = useTempHome(t);
  const stale = await liveProcess(t);
  writeLock(String(stale), 1000);
  writeInfo(stale, await closedPort());

  const script = `
    const { acquireSingleInstanceLock } = await import(${JSON.stringify(LOCK_MODULE)});
    process.stdout.write('ready');
    process.stdin.once('data', async () => {
      process.stdout.write((await acquireSingleInstanceLock()) ? ':won' : ':lost');
      process.stdin.once('data', () => process.exit(0));
    });`;
  const racers: { child: ChildProcess; output: string }[] = Array.from({ length: 6 }, () => {
    const child = spawn(process.execPath, ['--input-type=module', '-e', script], {
      cwd: path.dirname(fileURLToPath(import.meta.url)),
      env: { ...process.env, PI_FRAME_HOME: home },
      stdio: ['pipe', 'pipe', 'inherit']
    });
    const racer = { child, output: '' };
    child.stdout.on('data', (chunk: Buffer) => (racer.output += chunk.toString()));
    t.after(() => child.kill());
    return racer;
  });
  const all = async (done: (output: string) => boolean): Promise<void> => {
    await Promise.all(
      racers.map(async (racer) => {
        while (!done(racer.output)) await once(racer.child.stdout!, 'data');
      })
    );
  };

  await all((output) => output === 'ready');
  for (const { child } of racers) child.stdin!.write('go');
  await all((output) => output.includes(':'));

  const winners = racers.filter(({ output }) => output.endsWith(':won'));
  assert.equal(winners.length, 1);
  assert.equal(lockContent(), String(winners[0]?.child.pid));
  for (const { child } of racers) child.stdin!.write('exit');
  await Promise.all(racers.filter(({ child }) => child.exitCode === null).map(({ child }) => once(child, 'exit')));
});
