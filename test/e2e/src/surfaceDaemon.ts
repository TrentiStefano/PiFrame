import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';
import { fileURLToPath } from 'node:url';
import WebSocket from 'ws';
import { listeningPort, parseFrame, type Frame } from './support.js';

import { createHttpServer } from '../../../apps/agentd/dist/server/httpServer.js';
import { createWsServer } from '../../../apps/agentd/dist/server/wsServer.js';
import { SessionRegistry } from '../../../apps/agentd/dist/sessions/SessionRegistry.js';
import { Dispatcher } from '../../../apps/agentd/dist/commands/Dispatcher.js';
import { DEFAULT_CONFIG } from '../../../apps/agentd/dist/config/config.js';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const fakePiPath = path.resolve(__dirname, '../../../tools/fake-pi/dist/index.js');
const token = 'test_token_surfaces';
const version = '1.7.0';
let ids = 0;

/** Points PiFrame and Pi at a new temporary home, with fake-pi playing [scenario], until `restore`. */
export function isolate(prefix: string, scenario: string) {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), prefix));
  const names = ['PI_FRAME_HOME', 'PI_CODING_AGENT_DIR', 'FAKE_PI_SCENARIO'] as const;
  const previous = names.map((name) => process.env[name]);
  process.env.PI_FRAME_HOME = home;
  process.env.PI_CODING_AGENT_DIR = path.join(home, 'agent');
  process.env.FAKE_PI_SCENARIO = scenario;
  return {
    home,
    restore() {
      names.forEach((name, index) => {
        const value = previous[index];
        if (value === undefined) delete process.env[name];
        else process.env[name] = value;
      });
      fs.rmSync(home, { recursive: true, force: true, maxRetries: 5, retryDelay: 100 });
    }
  };
}

/** One daemon on the data directory in PI_FRAME_HOME. */
export async function startDaemon() {
  const startedAt = Date.now();
  const httpServer = createHttpServer({ config: DEFAULT_CONFIG, token, version, startedAt, listener: 'local' });
  await new Promise<void>((resolve) => httpServer.listen(0, '127.0.0.1', () => resolve()));
  const port = listeningPort(httpServer);
  let registry!: SessionRegistry;
  let dispatcher!: Dispatcher;
  const { wss, manager } = createWsServer({
    httpServer,
    config: DEFAULT_CONFIG,
    token,
    version,
    startedAt,
    piInfo: { path: fakePiPath, version: '0.85.1', supported: true },
    port,
    onCommand: async (conn, cmd) => dispatcher.handle(conn, cmd),
    onAttach: async (conn, sid, lastSeq, commandId) => registry.attachClient(sid, conn, lastSeq, commandId),
    onDetach: async (conn, sid) => registry.detachClient(sid, conn)
  });
  registry = new SessionRegistry({
    piExecutablePath: fakePiPath,
    capabilities: { version: '0.85.1', supported: true, modes: ['rpc'], features: ['tools'] },
    workerIdleTimeoutMs: 60000,
    connectionManager: manager
  });
  dispatcher = new Dispatcher(registry, manager);
  return {
    port,
    async stop() {
      await registry.closeAll();
      for (const socket of wss.clients) socket.terminate();
      wss.close();
      await new Promise<void>((resolve) => httpServer.close(() => resolve()));
    }
  };
}

export async function connect(port: number, capabilities: string[] = []) {
  const socket = new WebSocket(`ws://127.0.0.1:${port}/api/ws`);
  const frames: Frame[] = [];
  const parts: Buffer[] = [];
  let largest = 0;
  socket.on('message', (data) => {
    const text = data.toString();
    largest = Math.max(largest, Buffer.byteLength(text));
    let frame: Frame;
    try {
      frame = parseFrame(data);
    } catch {
      // A cut frame: a client starts again from the last one it could read.
      socket.terminate();
      return;
    }
    if (frame.kind === 'chunk') {
      const { index, count, data: part } = frame.payload as { index: number; count: number; data: string };
      if (index === 0) parts.length = 0;
      parts.push(Buffer.from(part, 'base64'));
      if (parts.length < count) return;
      frame = JSON.parse(Buffer.concat(parts).toString()) as Frame;
    }
    frames.push(frame);
  });
  await new Promise<void>((resolve, reject) => {
    socket.on('open', resolve);
    socket.on('error', reject);
  });
  const waitFor = async (match: (frame: Frame) => boolean, what: string) => {
    for (const deadline = Date.now() + 15000; Date.now() < deadline;) {
      const found = frames.find(match);
      if (found) return found;
      await new Promise((resolve) => setTimeout(resolve, 20));
    }
    throw new Error(`Timed out waiting for ${what}: ${JSON.stringify(frames.slice(-4)).slice(0, 1500)}`);
  };
  const send = (frame: Record<string, unknown>) =>
    socket.send(JSON.stringify({ protocol: 1, id: `msg_${++ids}`, ts: Date.now(), ...frame }));
  send({
    kind: 'hello',
    type: 'connection.hello',
    payload: { token, client: { name: 'e2e', version, platform: 'test' }, encoding: 'json', capabilities }
  });
  await waitFor((frame) => frame.kind === 'welcome', 'welcome');
  const start = (type: string, payload: Record<string, unknown>, sessionId?: string) => {
    const commandId = `cmd_${++ids}`;
    send({ kind: 'command', type, commandId, sessionId, payload });
    return commandId;
  };
  const command = async (type: string, payload: Record<string, unknown>, sessionId?: string) => {
    const commandId = start(type, payload, sessionId);
    const result = await waitFor((frame) => frame.kind === 'result' && frame.commandId === commandId, type);
    const error = frames.find((frame) => frame.kind === 'error' && frame.commandId === commandId);
    return { result, state: result.payload.state, details: error?.payload.details };
  };
  return {
    frames,
    waitFor,
    start,
    command,
    /** Settles when the connection is gone. */
    closed: new Promise<void>((resolve) => socket.on('close', () => resolve())),
    /** The bytes of the largest frame received, chunks included. */
    largestFrame: () => largest,
    async attach(sessionId: string) {
      await command('session.attach', { lastSeq: null }, sessionId);
      return waitFor((frame) => frame.kind === 'snapshot' && frame.sessionId === sessionId, 'snapshot');
    },
    /** The form submissions this client has been shown as user messages. */
    shownSubmissions: () =>
      frames.filter(
        (frame) =>
          frame.type === 'message.completed' && /"role":"user".*PiFrame data: /s.test(JSON.stringify(frame.payload))
      ).length,
    close: () => socket.terminate()
  };
}
