// Pinned messages are kept by the daemon (ADR 0031): a message one client pins reaches a second attached client at
// once, and is still pinned after the daemon restarts on the same files (#250, spec #245).
import test from 'node:test';
import * as assert from 'node:assert/strict';
import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';
import { fileURLToPath } from 'node:url';
import WebSocket, { type RawData } from 'ws';
import { dataOf, listeningPort, parseFrame, type Frame } from './support.js';

import { createHttpServer } from '../../../apps/agentd/dist/server/httpServer.js';
import { createWsServer } from '../../../apps/agentd/dist/server/wsServer.js';
import { SessionRegistry } from '../../../apps/agentd/dist/sessions/SessionRegistry.js';
import { Dispatcher } from '../../../apps/agentd/dist/commands/Dispatcher.js';
import { DEFAULT_CONFIG } from '../../../apps/agentd/dist/config/config.js';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const fakePiPath = path.resolve(__dirname, '../../../tools/fake-pi/dist/index.js');
const token = 'test_token_pins_e2e_secret';
const sessionId = 'e2e-pins-session';

/** How long a client waits for a frame before the test fails, naming what it waited for. */
const FRAME_TIMEOUT_MS = 15_000;

interface PinMark {
  entryId: string;
  role: string;
  pinned: boolean;
}

interface PinRail {
  messageCount: number;
  marks: PinMark[];
}

/** A Pi session file with one finished turn: a prompt and its final answer. */
function writeSessionFile(sessionsDir: string): void {
  const rows = [
    { type: 'session', version: 3, id: sessionId, timestamp: '2026-12-15T10:00:00.000Z', cwd: __dirname },
    {
      type: 'message',
      id: 'prompt1',
      parentId: null,
      timestamp: '2026-12-15T10:00:01.000Z',
      message: { role: 'user', content: 'Make a plan for the parser', timestamp: 1765792801000 }
    },
    {
      type: 'message',
      id: 'answer1',
      parentId: 'prompt1',
      timestamp: '2026-12-15T10:00:02.000Z',
      message: {
        role: 'assistant',
        content: [{ type: 'text', text: 'Here is the plan.' }],
        stopReason: 'stop',
        timestamp: 1765792802000
      }
    }
  ];
  fs.mkdirSync(sessionsDir, { recursive: true });
  fs.writeFileSync(
    path.join(sessionsDir, `2026-12-15T10-00-00-000Z_${sessionId}.jsonl`),
    rows.map((row) => JSON.stringify(row)).join('\n') + '\n'
  );
}

/** A daemon on a free local port, with Fake Pi as its Pi. */
async function startDaemon(): Promise<{ port: number; stop: () => Promise<void> }> {
  const startedAt = Date.now();
  const httpServer = createHttpServer({
    config: DEFAULT_CONFIG,
    token,
    version: '1.0.0',
    startedAt,
    listener: 'local'
  });
  await new Promise<void>((resolve, reject) => {
    httpServer.listen(0, '127.0.0.1', () => resolve());
    httpServer.on('error', reject);
  });
  const port = listeningPort(httpServer);
  let registry!: SessionRegistry;
  let dispatcher!: Dispatcher;
  const { wss, manager } = createWsServer({
    httpServer,
    config: DEFAULT_CONFIG,
    token,
    version: '1.0.0',
    startedAt,
    piInfo: { path: fakePiPath, version: '0.85.1', supported: true },
    port,
    onCommand: async (conn, cmd) => {
      await dispatcher.handle(conn, cmd);
    },
    onAttach: async (conn, sid, lastSeq) => {
      await registry.attachClient(sid, conn, lastSeq);
    },
    onDetach: async (conn, sid) => {
      await registry.detachClient(sid, conn);
    }
  });
  registry = new SessionRegistry({
    piExecutablePath: fakePiPath,
    capabilities: { version: '0.85.1', supported: true, modes: ['rpc'], features: [] },
    workerIdleTimeoutMs: 60000,
    connectionManager: manager
  });
  dispatcher = new Dispatcher(registry, manager);
  return {
    port,
    stop: async () => {
      await registry.closeAll(1000);
      for (const client of wss.clients) client.terminate();
      await new Promise<void>((resolve) => wss.close(() => resolve()));
      await new Promise<void>((resolve) => httpServer.close(() => resolve()));
    }
  };
}

/** A PCP client: connected, past the handshake and attached to the session. */
async function connectClient(port: number, name: string) {
  const ws = new WebSocket(`ws://127.0.0.1:${port}/api/ws`);
  await new Promise<void>((resolve, reject) => {
    ws.on('open', resolve);
    ws.on('error', reject);
  });
  const frames: Frame[] = [];
  const waiters: Array<{ match: (frame: Frame) => boolean; resolve: (frame: Frame) => void }> = [];
  ws.on('message', (data: RawData) => {
    const frame = parseFrame(data);
    frames.push(frame);
    for (const waiter of [...waiters]) {
      if (!waiter.match(frame)) continue;
      waiters.splice(waiters.indexOf(waiter), 1);
      waiter.resolve(frame);
    }
  });
  /** The first frame, received already or still to come, that [match] accepts; fails after [FRAME_TIMEOUT_MS]. */
  const next = (what: string, match: (frame: Frame) => boolean): Promise<Frame> => {
    const seen = frames.find(match);
    if (seen) return Promise.resolve(seen);
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => {
        const received = frames
          .map((frame) =>
            frame.kind === 'error' ? JSON.stringify(frame.payload) : `${frame.kind}:${frame.type ?? ''}`
          )
          .join(', ');
        reject(new Error(`${name} waited for ${what}; received: ${received}`));
      }, FRAME_TIMEOUT_MS);
      waiters.push({
        match,
        resolve: (frame) => {
          clearTimeout(timer);
          resolve(frame);
        }
      });
    });
  };
  let counter = 0;
  const send = (kind: string, type: string, payload: Record<string, unknown>) => {
    counter += 1;
    const commandId = `${name}_cmd_${counter}`;
    ws.send(
      JSON.stringify({
        protocol: 1,
        kind,
        id: `${name}_${counter}`,
        ts: Date.now(),
        sessionId,
        commandId,
        type,
        payload
      })
    );
    return commandId;
  };
  /** Sends a command and resolves with its result; a refused command fails the test. */
  const command = async <T>(type: string, payload: Record<string, unknown> = {}): Promise<T> => {
    const commandId = send('command', type, payload);
    const result = await next(
      `the result of ${type}`,
      (frame) => frame.kind === 'result' && frame.commandId === commandId
    );
    assert.equal(result.payload.state, 'completed', `${type} failed: ${JSON.stringify(result.payload)}`);
    return dataOf<T>(result);
  };

  send('hello', 'connection.hello', {
    token,
    client: { name, version: '1.0.0', platform: 'test' },
    encoding: 'json',
    capabilities: ['replay.v1']
  });
  await next('welcome', (frame) => frame.kind === 'welcome');
  send('command', 'session.attach', {});
  await next('the snapshot', (frame) => frame.kind === 'snapshot');
  return { ws, next, command };
}

const pinnedIds = (rail: PinRail) => rail.marks.filter((mark) => mark.pinned).map((mark) => mark.entryId);

/** The pinned entry ids of a `session.pinsChanged` payload. */
function pinnedIdsOfEvent(payload: Record<string, unknown>): string[] {
  const marks = Array.isArray(payload.marks) ? payload.marks : [];
  return marks.flatMap((mark: unknown) =>
    typeof mark === 'object' && mark !== null && Reflect.get(mark, 'pinned') === true
      ? [String(Reflect.get(mark, 'entryId'))]
      : []
  );
}

test('E2E: a pin made on one client reaches a second client and survives a daemon restart', async () => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'pi-e2e-pins-'));
  const saved = {
    home: process.env.PI_FRAME_HOME,
    sessions: process.env.PI_CODING_AGENT_SESSION_DIR
  };
  process.env.PI_FRAME_HOME = path.join(root, 'piframe');
  process.env.PI_CODING_AGENT_SESSION_DIR = path.join(root, 'sessions');
  writeSessionFile(process.env.PI_CODING_AGENT_SESSION_DIR);
  const sessionFile = fs.readdirSync(process.env.PI_CODING_AGENT_SESSION_DIR)[0] ?? '';
  const piHistory = fs.readFileSync(path.join(process.env.PI_CODING_AGENT_SESSION_DIR, sessionFile), 'utf8');

  try {
    const first = await startDaemon();
    const desktop = await connectClient(first.port, 'desktop');
    const phone = await connectClient(first.port, 'phone');

    const before = await phone.command<PinRail>('session.getPins');
    assert.equal(before.messageCount, 2);
    assert.deepEqual(pinnedIds(before), []);

    await desktop.command<PinRail>('session.pin', { entryId: 'answer1' });
    const changed = await phone.next('session.pinsChanged', (frame) => frame.type === 'session.pinsChanged');
    assert.deepEqual(pinnedIdsOfEvent(changed.payload), ['answer1'], 'the phone hears the pin');
    assert.deepEqual(pinnedIds(await phone.command<PinRail>('session.getPins')), ['answer1']);

    desktop.ws.close();
    phone.ws.close();
    await first.stop();

    const second = await startDaemon();
    const reopened = await connectClient(second.port, 'reopened');
    assert.deepEqual(
      pinnedIds(await reopened.command<PinRail>('session.getPins')),
      ['answer1'],
      'the pin is still there after a restart'
    );
    reopened.ws.close();
    await second.stop();

    assert.equal(
      fs.readFileSync(path.join(process.env.PI_CODING_AGENT_SESSION_DIR, sessionFile), 'utf8'),
      piHistory,
      "pinning never writes Pi's session file"
    );
  } finally {
    if (saved.home === undefined) delete process.env.PI_FRAME_HOME;
    else process.env.PI_FRAME_HOME = saved.home;
    if (saved.sessions === undefined) delete process.env.PI_CODING_AGENT_SESSION_DIR;
    else process.env.PI_CODING_AGENT_SESSION_DIR = saved.sessions;
    fs.rmSync(root, { recursive: true, force: true });
  }
});
