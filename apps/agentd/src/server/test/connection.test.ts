import test from 'node:test';
import * as assert from 'node:assert/strict';
import { EventEmitter } from 'node:events';
import { mkdtempSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { Connection, type ConnectionSocket } from '../connection.js';
import { RemoteAuthManager } from '../../remote/RemoteAuthManager.js';
import { RemoteManager } from '../../remote/RemoteManager.js';
import { DEFAULT_CONFIG } from '../../config/config.js';

class MockWebSocket extends EventEmitter implements ConnectionSocket {
  public readyState = 1; // WebSocket.OPEN
  public sentMessages: string[] = [];
  public closedCode?: number;
  public closedReason?: string;

  public send(data: string, cb?: () => void): void {
    this.sentMessages.push(data);
    if (cb) cb();
  }

  public close(code: number, reason: string): void {
    this.readyState = 3; // CLOSED
    this.closedCode = code;
    this.closedReason = reason;
    this.emit('close');
  }
}

test('Connection: closes with 4003 if token is invalid', () => {
  const ws = new MockWebSocket();
  let closed = false;

  new Connection({
    ws,
    expectedToken: 'secret_valid_token',
    daemonVersion: '0.1.0',
    startedAt: Date.now(),
    piInfo: { path: 'pi', version: '0.85.1', supported: true },
    onCommand: async () => {},
    onClose: () => {
      closed = true;
    }
  });

  // Client sends hello with wrong token
  ws.emit(
    'message',
    Buffer.from(
      JSON.stringify({
        protocol: 1,
        kind: 'hello',
        id: 'h_1',
        ts: Date.now(),
        type: 'connection.hello',
        payload: {
          token: 'WRONG_TOKEN',
          client: {
            name: 'test-gui',
            version: '1.0.0',
            platform: 'desktop'
          },
          encoding: 'json',
          capabilities: ['replay.v1']
        }
      })
    )
  );

  assert.equal(ws.closedCode, 4003);
  assert.equal(closed, true);
});

test('Connection: authenticates successfully and sends welcome frame', () => {
  const ws = new MockWebSocket();
  const token = 'correct_token_12345';

  const conn = new Connection({
    ws,
    expectedToken: token,
    daemonVersion: '0.1.0',
    startedAt: Date.now(),
    piInfo: { path: 'pi', version: '0.85.1', supported: true },
    onCommand: async () => {},
    onClose: () => {}
  });

  ws.emit(
    'message',
    Buffer.from(
      JSON.stringify({
        protocol: 1,
        kind: 'hello',
        id: 'h_2',
        ts: Date.now(),
        type: 'connection.hello',
        payload: {
          token,
          client: {
            name: 'test-gui',
            version: '1.0.0',
            platform: 'desktop'
          },
          encoding: 'json',
          capabilities: ['replay.v1']
        }
      })
    )
  );

  assert.equal(conn.state, 'ready');
  assert.ok(ws.sentMessages.length >= 1);
  const welcome = JSON.parse(ws.sentMessages[0]!);
  assert.equal(welcome.kind, 'welcome');
  assert.equal(welcome.payload.daemon.version, '0.1.0');
  assert.equal(welcome.payload.pi.version, '0.85.1');

  conn.close(1000, 'Normal');
});

function frame(value: Record<string, unknown>): Buffer {
  return Buffer.from(JSON.stringify({ protocol: 1, ts: Date.now(), ...value }));
}

function readyConnection() {
  const ws = new MockWebSocket();
  const conn = new Connection({
    ws,
    expectedToken: 'tok',
    daemonVersion: '0.1.0',
    startedAt: Date.now(),
    piInfo: { path: 'pi', version: '0.85.1', supported: true },
    onCommand: async () => {},
    onClose: () => {}
  });
  return { ws, conn };
}

const hello = frame({
  kind: 'hello',
  id: 'h',
  type: 'connection.hello',
  payload: {
    token: 'tok',
    client: { name: 't', version: '1', platform: 'desktop' },
    encoding: 'json',
    capabilities: []
  }
});

// Timers are mocked, setImmediate is real: it models the socket reads that run after a late timer.
const nextTurn = () => new Promise((resolve) => setImmediate(resolve));

test('Connection: a pong read right after a late heartbeat timer keeps the connection open', async (t) => {
  t.mock.timers.enable({ apis: ['setTimeout', 'setInterval'] });
  const { ws, conn } = readyConnection();
  ws.emit('message', hello);
  t.mock.timers.tick(15000); // ping sent
  t.mock.timers.tick(10000); // pong timer fires while the pong is still unread (event loop was blocked)
  ws.emit('message', frame({ kind: 'pong', id: 'p', type: 'heartbeat.pong', payload: {} }));
  await nextTurn();
  assert.equal(ws.closedCode, undefined);
  assert.equal(conn.state, 'ready');
  conn.close(1000, 'Normal');
});

test('Connection: still closes with 4008 when no pong ever arrives', async (t) => {
  t.mock.timers.enable({ apis: ['setTimeout', 'setInterval'] });
  const { ws } = readyConnection();
  ws.emit('message', hello);
  t.mock.timers.tick(15000);
  t.mock.timers.tick(10000);
  await nextTurn();
  assert.equal(ws.closedCode, 4008);
});

test('Connection: a hello read right after a late handshake timer is accepted', async (t) => {
  t.mock.timers.enable({ apis: ['setTimeout', 'setInterval'] });
  const { ws, conn } = readyConnection();
  t.mock.timers.tick(5000); // handshake timer fires while the hello is still unread
  ws.emit('message', hello);
  await nextTurn();
  assert.equal(ws.closedCode, undefined);
  assert.equal(conn.state, 'ready');
  conn.close(1000, 'Normal');
});

// A client learns its remote-access mode so it can hide what view mode refuses (PCP spec 3.1 and 5.4).
function pairedDevice(mode: 'view' | 'control') {
  const auth = new RemoteAuthManager(join(mkdtempSync(join(tmpdir(), 'pcp-mode-')), 'devices.json'));
  const pairing = auth.generatePairing();
  const { deviceToken } = auth.pair(pairing.secret, 'phone', '127.0.0.1', mode);
  return { remoteManager: new RemoteManager(DEFAULT_CONFIG, auth), deviceToken };
}

function helloWith(token: string): Buffer {
  return frame({
    kind: 'hello',
    id: 'h',
    type: 'connection.hello',
    payload: { token, client: { name: 't', version: '1', platform: 'web' }, encoding: 'json', capabilities: [] }
  });
}

test('Connection: a paired device learns its mode in the welcome; the desktop app gets none', () => {
  const { remoteManager, deviceToken } = pairedDevice('view');
  const device = new MockWebSocket();
  const deviceConn = new Connection({
    ws: device,
    expectedToken: 'tok',
    daemonVersion: '0.1.0',
    startedAt: Date.now(),
    piInfo: { path: 'pi', version: '0.85.1', supported: true },
    remoteManager,
    onCommand: async () => {},
    onClose: () => {}
  });
  device.emit('message', helloWith(deviceToken));
  assert.equal(JSON.parse(device.sentMessages[0]!).payload.remoteMode, 'view');

  const { ws, conn } = readyConnection();
  ws.emit('message', hello);
  assert.equal('remoteMode' in JSON.parse(ws.sentMessages[0]!).payload, false);
  deviceConn.close(1000, 'Normal');
  conn.close(1000, 'Normal');
});

test('Connection: a mode change reaches the connected device as remote.modeChanged', () => {
  const { remoteManager, deviceToken } = pairedDevice('view');
  const device = new MockWebSocket();
  const conn = new Connection({
    ws: device,
    expectedToken: 'tok',
    daemonVersion: '0.1.0',
    startedAt: Date.now(),
    piInfo: { path: 'pi', version: '0.85.1', supported: true },
    remoteManager,
    onCommand: async () => {},
    onClose: () => {}
  });
  device.emit('message', helloWith(deviceToken));
  conn.setDeviceMode('control');
  assert.equal(conn.deviceMode, 'control');
  const event = JSON.parse(device.sentMessages.at(-1)!);
  assert.equal(event.type, 'remote.modeChanged');
  assert.equal(event.sessionId, '@daemon');
  assert.equal(event.seq, 0);
  assert.deepEqual(event.payload, { mode: 'control' });
  conn.close(1000, 'Normal');
});
