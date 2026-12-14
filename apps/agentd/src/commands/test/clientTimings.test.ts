import test from 'node:test';
import * as assert from 'node:assert/strict';
import * as path from 'node:path';
import * as os from 'node:os';
import * as fs from 'node:fs';
import type { PcpCommand } from '@piframe/pcp-ts';
import { Dispatcher } from '../Dispatcher.js';
import { SessionRegistry } from '../../sessions/SessionRegistry.js';
import { ConnectionManager } from '../../server/wsServer.js';
import { Connection } from '../../server/connection.js';
import { RemoteAuthManager } from '../../remote/RemoteAuthManager.js';
import { RemoteManager } from '../../remote/RemoteManager.js';
import { DEFAULT_CONFIG } from '../../config/config.js';
import { enableDaemonFileLog } from '../../config/devLog.js';
import { MockWebSocket } from './fakes.js';

// #227: the home-screen app reports its launch marks and frame summaries, so a real iPhone can be measured from
// the daemon's machine. The daemon writes them to its local log only (ADR 0016).

function connection(manager: ConnectionManager, remoteManager: RemoteManager, deviceId?: string) {
  const ws = new MockWebSocket();
  const conn = new Connection({
    ws,
    expectedToken: 'tok',
    daemonVersion: '0.1.0',
    startedAt: Date.now(),
    piInfo: { path: 'node', version: '0.85.1', supported: true },
    remoteManager,
    onCommand: async () => {},
    onClose: () => {}
  });
  conn.state = 'ready';
  conn.isRemote = deviceId !== undefined;
  if (deviceId) conn.deviceId = deviceId;
  manager.add(conn);
  return { conn, ws };
}

function createSetup() {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'pf-timings-'));
  const manager = new ConnectionManager();
  const registry = new SessionRegistry({
    piExecutablePath: 'node',
    capabilities: { version: '0.85.1', supported: true, modes: ['rpc'], features: [] },
    workerIdleTimeoutMs: 60000,
    connectionManager: manager
  });
  const auth = new RemoteAuthManager(path.join(dir, 'devices.json'));
  const remoteManager = new RemoteManager(DEFAULT_CONFIG, auth);
  const dispatcher = new Dispatcher(registry, manager, undefined, remoteManager);
  const view = auth.pair(auth.generatePairing(60000).secret, 'Phone', '127.0.0.1', 'view');
  const local = connection(manager, remoteManager);
  const phone = connection(manager, remoteManager, view.deviceId);
  const logFile = path.join(dir, 'daemon.log');
  const stopLog = enableDaemonFileLog({}, logFile);
  return {
    dispatcher,
    local,
    phone,
    readLog: () => fs.readFileSync(logFile, 'utf8'),
    cleanup: () => {
      stopLog();
      fs.rmSync(dir, { recursive: true, force: true });
    }
  };
}

function report(payload: Record<string, unknown>, commandId = 'cid_timing'): PcpCommand {
  return {
    protocol: 1,
    kind: 'command',
    id: `msg_${commandId}`,
    ts: Date.now(),
    commandId,
    sessionId: '@daemon',
    type: 'client.reportTimings',
    payload
  };
}

const PHONE = { displayMode: 'standalone', viewport: { width: 390, height: 844, pixelRatio: 3 }, version: '0.9.0' };

function sent(ws: MockWebSocket) {
  return ws.sentMessages.map((m) => JSON.parse(m));
}

test('a launch report from a paired phone in view mode is written to the log as one timing line', async () => {
  const setup = createSetup();
  try {
    await setup.dispatcher.handle(
      setup.phone.conn,
      report({ ...PHONE, report: 'launch', marks: { pageStart: 12.4, bootstrapDone: 840, firstFrame: 2410.6 } })
    );

    const result = sent(setup.phone.ws).find((m) => m.kind === 'result');
    assert.equal(result.payload.state, 'completed');
    const lines = setup
      .readLog()
      .split('\n')
      .filter((l) => l.includes(' timing '));
    assert.equal(lines.length, 1);
    assert.match(
      lines[0] ?? '',
      / timing launch client=remote mode=standalone viewport=390x844@3 version=0\.9\.0 pageStart=12ms bootstrapDone=840ms firstFrame=2411ms$/
    );
  } finally {
    setup.cleanup();
  }
});

test('a frame summary is written with its interaction, frame counts and times', async () => {
  const setup = createSetup();
  try {
    await setup.dispatcher.handle(
      setup.local.conn,
      report({
        ...PHONE,
        displayMode: 'desktop',
        report: 'frames',
        frames: { interaction: 'paneSwitch', count: 18, dropped: 1, worstMs: 21.04, durationMs: 300 }
      })
    );

    assert.match(
      setup.readLog(),
      / timing frames client=local mode=desktop viewport=390x844@3 version=0\.9\.0 interaction=paneSwitch frames=18 dropped=1 worst=21\.0ms duration=300ms\n/
    );
  } finally {
    setup.cleanup();
  }
});

test('a report is answered only to its sender and sent to no other client', async () => {
  const setup = createSetup();
  try {
    await setup.dispatcher.handle(setup.phone.conn, report({ ...PHONE, report: 'launch', marks: {} }));

    assert.deepEqual(
      sent(setup.phone.ws).map((m) => m.kind),
      ['ack', 'result']
    );
    assert.deepEqual(sent(setup.local.ws), []);
  } finally {
    setup.cleanup();
  }
});

test('malformed reports are rejected and not logged', async () => {
  const setup = createSetup();
  const malformed: Record<string, unknown>[] = [
    { ...PHONE, report: 'launch' },
    { ...PHONE, report: 'launch', marks: { userEmail: 1 } },
    { ...PHONE, report: 'launch', marks: { firstFrame: -1 } },
    {
      ...PHONE,
      report: 'frames',
      frames: { interaction: 'pane switch\nfake', count: 1, dropped: 0, worstMs: 1, durationMs: 1 }
    },
    {
      ...PHONE,
      report: 'frames',
      marks: {},
      frames: { interaction: 'x', count: 1, dropped: 0, worstMs: 1, durationMs: 1 }
    },
    { ...PHONE, report: 'launch', marks: {}, extra: true },
    { ...PHONE, displayMode: 'kiosk', report: 'launch', marks: {} },
    { ...PHONE, version: 'v'.repeat(65), report: 'launch', marks: {} }
  ];
  try {
    for (const [i, payload] of malformed.entries()) {
      await setup.dispatcher.handle(setup.local.conn, report(payload, `cid_bad_${i}`));
    }

    const results = sent(setup.local.ws).filter((m) => m.kind === 'result');
    assert.deepEqual(
      results.map((m) => m.payload.state),
      malformed.map(() => 'rejected')
    );
    assert.doesNotMatch(setup.readLog(), / timing /);
  } finally {
    setup.cleanup();
  }
});
