import test from 'node:test';
import * as assert from 'node:assert/strict';
import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';
import { execFileSync } from 'node:child_process';

const temporaryHome = fs.mkdtempSync(path.join(os.tmpdir(), 'pi-dispatcher-test-'));
const previousHome = process.env.PI_FRAME_HOME;
process.env.PI_FRAME_HOME = temporaryHome;
test.after(() => {
  if (previousHome === undefined) delete process.env.PI_FRAME_HOME;
  else process.env.PI_FRAME_HOME = previousHome;
  fs.rmSync(temporaryHome, { recursive: true, force: true });
});
import { Dispatcher } from '../Dispatcher.js';
import { SessionIndex } from '../../sessions/SessionIndex.js';
import { SessionRegistry } from '../../sessions/SessionRegistry.js';
import { ConnectionManager } from '../../server/wsServer.js';
import { Connection } from '../../server/connection.js';
import type { PiPackageOperations } from '../../pi/PiPackageService.js';
import type { PcpCommandType } from '@piframe/pcp-ts';
import { at, commandEnvelope, fakeWorker, MockWebSocket, parseSent, type SentMessage } from './fakes.js';

function createTestSetup(piPackages?: PiPackageOperations, sessionIndex?: SessionIndex) {
  const manager = new ConnectionManager();
  const registry = new SessionRegistry({
    piExecutablePath: 'node',
    capabilities: { version: '0.85.1', supported: true, modes: ['rpc'], features: [] },
    workerIdleTimeoutMs: 60000,
    connectionManager: manager,
    ...(sessionIndex ? { sessionIndex } : {})
  });
  const dispatcher = new Dispatcher(registry, manager, piPackages);

  const ws = new MockWebSocket();
  const conn = new Connection({
    ws: ws,
    expectedToken: 'tok',
    daemonVersion: '0.1.0',
    startedAt: Date.now(),
    piInfo: { path: 'node', version: '0.85.1', supported: true },
    onCommand: async () => {},
    onClose: () => {}
  });
  conn.state = 'ready';

  return { registry, manager, dispatcher, ws, conn };
}

function createGitRepo(): { root: string; cleanup: () => void } {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'pi-dispatcher-repo-'));
  const git = (args: string[]) => execFileSync('git', args, { cwd: root, stdio: 'ignore' });
  git(['init', '-q']);
  git(['config', 'user.email', 'test@example.com']);
  git(['config', 'user.name', 'PiFrame Test']);
  git(['config', 'core.autocrlf', 'false']);
  fs.writeFileSync(path.join(root, 'file.txt'), 'original\n');
  git(['add', 'file.txt']);
  git(['commit', '-qm', 'initial']);
  // Windows refuses to remove a folder while a git or worker process that just stopped still holds it as its cwd.
  const cleanup = () => fs.rmSync(root, { recursive: true, force: true, maxRetries: 10, retryDelay: 100 });
  return { root, cleanup };
}

async function sendCommand(
  setup: ReturnType<typeof createTestSetup>,
  type: PcpCommandType,
  sessionId: string | undefined,
  payload: Record<string, unknown> = {}
): Promise<SentMessage[]> {
  const start = setup.ws.sentMessages.length;
  await setup.dispatcher.handle(
    setup.conn,
    commandEnvelope(type, payload, { id: `msg_${start}`, commandId: `workspace_${start}_${Math.random()}`, sessionId })
  );
  return setup.ws.sentMessages.slice(start).map((item) => parseSent(item));
}

test(
  'Dispatcher: session.list returns a cached result before slow filesystem revalidation',
  { timeout: 10_000 },
  async () => {
    const root = fs.mkdtempSync(path.join(os.tmpdir(), 'pi-dispatcher-session-list-'));
    const sessionsDir = path.join(root, 'sessions');
    const cachePath = path.join(root, 'index.json');
    fs.mkdirSync(sessionsDir);
    fs.writeFileSync(
      path.join(sessionsDir, 'cached.jsonl'),
      [
        { type: 'session', id: 'cached', cwd: process.cwd() },
        { type: 'session_info', name: 'Cached session' }
      ]
        .map((row) => JSON.stringify(row))
        .join('\n') + '\n'
    );
    const index = new SessionIndex({ sessionsDir, cachePath });
    await index.scan();
    const currentIndex = new SessionIndex({ sessionsDir, cachePath });
    const enumerate = currentIndex['enumerateSessionFiles'].bind(currentIndex);
    let release!: () => void;
    const blocked = new Promise<void>((resolve) => {
      release = resolve;
    });
    currentIndex['enumerateSessionFiles'] = async () => {
      await blocked;
      return enumerate();
    };
    const setup = createTestSetup(undefined, currentIndex);
    try {
      let timer: NodeJS.Timeout | undefined;
      const result = await Promise.race([
        sendCommand(setup, 'session.list', '@daemon'),
        new Promise<never>((_, reject) => {
          timer = setTimeout(() => reject(new Error('session.list waited for filesystem revalidation')), 1000);
        })
      ]);
      if (timer) clearTimeout(timer);
      assert.equal(result[0]?.kind, 'ack');
      assert.equal(at(result[1], 'payload', 'state'), 'completed');
      assert.equal(at(result[1], 'payload', 'data', 'sessions', '0', 'id'), 'cached');
      release();
      await currentIndex.scanFast();
    } finally {
      release();
      await setup.registry.closeAll();
      // Join any authoritative refresh started by the fallback before removing its directory.
      await index.scan();
      fs.rmSync(root, { recursive: true, force: true });
    }
  }
);

test(
  'Dispatcher: startup lists the first page once even when discovery exceeds the fast fallback',
  { timeout: 10000 },
  async () => {
    const root = fs.mkdtempSync(path.join(os.tmpdir(), 'pi-cold-list-'));
    const dir = path.join(root, 'sessions');
    fs.mkdirSync(dir);
    fs.writeFileSync(
      path.join(dir, 'saved.jsonl'),
      JSON.stringify({ type: 'session', id: 'saved', cwd: process.cwd() })
    );
    const index = new SessionIndex({ sessionsDir: dir, cachePath: path.join(root, 'index.json') });
    const setup = createTestSetup(undefined, index);
    const scan = index.scanFast.bind(index);
    let release!: () => void;
    const blocked = new Promise<void>((resolve) => {
      release = resolve;
    });
    index.scanFast = async (...args) => {
      await blocked;
      return scan(...args);
    };
    try {
      const startup = sendCommand(setup, 'session.list', '@daemon', { waitForInitialIndex: true });
      // A legacy caller may still take the bounded fallback on the same cold directory.
      const fallback = await setup.registry.listSessions();
      assert.deepEqual(fallback, []);
      release();
      const result = await startup;
      assert.equal(at(result[1], 'payload', 'data', 'sessions', '0', 'id'), 'saved');
    } finally {
      release();
      await setup.registry.closeAll();
      fs.rmSync(root, { recursive: true, force: true });
    }
  }
);

test('Dispatcher: session.list identifies live pins outside the page without opening their history', async () => {
  const index = new SessionIndex({
    sessionsDir: path.join(temporaryHome, 'empty-sessions'),
    cachePath: path.join(temporaryHome, 'pins-index.json')
  });
  const setup = createTestSetup(undefined, index);
  try {
    const session = await setup.registry.createSession({ cwd: temporaryHome, name: 'Live' });
    const result = await sendCommand(setup, 'session.list', '@daemon', { query: 'unmatched' });
    assert.deepEqual(at(result[1], 'payload', 'data', 'sessions'), []);
    assert.deepEqual(at(result[1], 'payload', 'data', 'activeSessionIds'), [session.id]);
  } finally {
    await setup.registry.closeAll();
  }
});

test('Dispatcher: workspace commands require session scope and ignore client cwd', async () => {
  const repoA = createGitRepo();
  const repoB = createGitRepo();
  try {
    const setup = createTestSetup();
    const session = await setup.registry.createSession({ cwd: repoA.root });
    const scoped = await sendCommand(setup, 'workspace.refresh', session.id, { cwd: repoB.root });
    const scopedRes = scoped.find((m) => m.kind === 'result');
    assert.ok(scopedRes);
    assert.equal(
      path.normalize(String(at(scopedRes, 'payload', 'data', 'rootPath'))),
      path.normalize(fs.realpathSync(repoA.root))
    );
    const unscoped = await sendCommand(setup, 'workspace.refresh', undefined, { cwd: repoB.root });
    const unscopedErr = unscoped.find((m) => m.kind === 'error');
    const unscopedRes = unscoped.find((m) => m.kind === 'result');
    assert.ok(unscopedErr);
    assert.ok(unscopedRes);
    assert.ok(unscoped.indexOf(unscopedErr) < unscoped.indexOf(unscopedRes));
    assert.equal(at(unscopedRes, 'payload', 'state'), 'rejected');
  } finally {
    repoA.cleanup();
    repoB.cleanup();
  }
});

test('Dispatcher: workspace blocks writes for read-only and active sessions, but permits reads', async () => {
  const repo = createGitRepo();
  try {
    const setup = createTestSetup();
    const session = await setup.registry.createSession({ cwd: repo.root });
    const readResult = (await sendCommand(setup, 'workspace.readFile', session.id, { path: 'file.txt' })).find(
      (m) => m.kind === 'result'
    );
    const file = at(readResult, 'payload', 'data');
    fs.writeFileSync(path.join(repo.root, 'file.txt'), 'edited\n');
    session.worker = fakeWorker({ health: () => ({ alive: true }) }); // healthy idle workers may still use the workspace
    session.readOnly = true;
    let result = await sendCommand(setup, 'workspace.saveFile', session.id, {
      path: 'file.txt',
      content: 'blocked',
      revision: at(file, 'revision')
    });
    let res = result.find((m) => m.kind === 'result');
    let err = result.find((m) => m.kind === 'error');
    assert.ok(err && res && result.indexOf(err) < result.indexOf(res));
    assert.equal(at(res, 'payload', 'state'), 'rejected');
    assert.equal(
      at(
        (await sendCommand(setup, 'workspace.listFiles', session.id)).find((m) => m.kind === 'result'),
        'payload',
        'state'
      ),
      'completed'
    );
    session.readOnly = false;
    result = await sendCommand(setup, 'workspace.gitAction', session.id, { action: 'stage', paths: ['file.txt'] });
    assert.equal(
      at(
        result.find((m) => m.kind === 'result'),
        'payload',
        'state'
      ),
      'completed'
    );
    session.isStreaming = true;
    result = await sendCommand(setup, 'workspace.gitAction', session.id, { action: 'unstage', paths: ['file.txt'] });
    res = result.find((m) => m.kind === 'result');
    err = result.find((m) => m.kind === 'error');
    assert.ok(err && res && result.indexOf(err) < result.indexOf(res));
    assert.equal(at(res, 'payload', 'state'), 'rejected');
    assert.equal(fs.readFileSync(path.join(repo.root, 'file.txt'), 'utf8'), 'edited\n');
  } finally {
    repo.cleanup();
  }
});

test('Dispatcher: workspace rejects traversal and symlink escape and surfaces Git write failures', async () => {
  const repo = createGitRepo();
  const outside = fs.mkdtempSync(path.join(os.tmpdir(), 'pi-dispatcher-outside-'));
  try {
    fs.writeFileSync(path.join(outside, 'secret.txt'), 'secret');
    fs.symlinkSync(outside, path.join(repo.root, 'outside-link'), 'junction');
    const setup = createTestSetup();
    const session = await setup.registry.createSession({ cwd: repo.root });
    let result = await sendCommand(setup, 'workspace.readFile', session.id, { path: '../secret.txt' });
    let res = result.find((m) => m.kind === 'result');
    let err = result.find((m) => m.kind === 'error');
    assert.ok(err && res && result.indexOf(err) < result.indexOf(res));
    assert.equal(at(res, 'payload', 'state'), 'rejected');
    result = await sendCommand(setup, 'workspace.readFile', session.id, { path: 'outside-link/secret.txt' });
    res = result.find((m) => m.kind === 'result');
    err = result.find((m) => m.kind === 'error');
    assert.ok(err && res && result.indexOf(err) < result.indexOf(res));
    assert.equal(at(res, 'payload', 'state'), 'rejected');
    result = await sendCommand(setup, 'workspace.gitAction', session.id, { action: 'stage', paths: ['missing.txt'] });
    res = result.find((m) => m.kind === 'result');
    err = result.find((m) => m.kind === 'error');
    assert.ok(err && res && result.indexOf(err) < result.indexOf(res));
    assert.equal(at(res, 'payload', 'state'), 'rejected');
    assert.match(String(at(res, 'payload', 'error')), /stale/i);
  } finally {
    fs.rmSync(outside, { recursive: true, force: true });
    repo.cleanup();
  }
});

test('Dispatcher: workspace gitAction stages and commits confirmed staged paths', async () => {
  const repo = createGitRepo();
  try {
    const setup = createTestSetup();
    const session = await setup.registry.createSession({ cwd: repo.root });
    fs.writeFileSync(path.join(repo.root, 'file.txt'), 'committed by dispatcher\n');
    let result = await sendCommand(setup, 'workspace.gitAction', session.id, { action: 'stage', paths: ['file.txt'] });
    assert.equal(at(result[1], 'payload', 'state'), 'completed');
    result = await sendCommand(setup, 'workspace.gitAction', session.id, {
      action: 'commit',
      paths: ['file.txt'],
      expectedStagedPaths: ['file.txt'],
      message: 'workspace edit'
    });
    assert.equal(at(result[1], 'payload', 'state'), 'completed');
    assert.equal(at(result[1], 'payload', 'data', 'status', 'files', 'length'), 0);
  } finally {
    repo.cleanup();
  }
});

test('Dispatcher: delegates Pi package list/update/remove/pin commands', async () => {
  const calls: string[] = [];
  const piPackages: PiPackageOperations = {
    async list(checkUpdates) {
      calls.push(checkUpdates ? 'checkUpdates' : 'list');
      return [
        {
          source: 'npm:pi-caveman',
          name: 'pi-caveman',
          version: '1.2.3',
          pinnedVersion: null,
          ...(checkUpdates ? { latestVersion: '1.2.4' } : {})
        }
      ];
    },
    async update(source) {
      calls.push(`update:${source}`);
      return { output: 'updated', status: 'updated', previousVersion: '1.2.3', version: '1.2.4' };
    },
    async remove(source) {
      calls.push(`remove:${source}`);
      return { output: 'removed' };
    },
    async pin(source, version) {
      calls.push(`pin:${source}@${version}`);
      return { output: 'pinned', source: `npm:pi-caveman@${version}` };
    }
  };
  const setup = createTestSetup(piPackages);
  const listed = await sendCommand(setup, 'pi.packages.list', undefined);
  assert.equal(at(listed[1], 'payload', 'data', 'packages', '0', 'name'), 'pi-caveman');
  const checked = await sendCommand(setup, 'pi.packages.list', undefined, { checkUpdates: true });
  assert.equal(at(checked[1], 'payload', 'data', 'packages', '0', 'latestVersion'), '1.2.4');
  assert.equal(
    at(
      (await sendCommand(setup, 'pi.packages.update', undefined, { source: 'npm:pi-caveman' }))[1],
      'payload',
      'state'
    ),
    'completed'
  );
  assert.equal(
    at(
      (await sendCommand(setup, 'pi.packages.remove', undefined, { source: 'npm:pi-caveman' }))[1],
      'payload',
      'state'
    ),
    'completed'
  );
  const pinned = await sendCommand(setup, 'pi.packages.pin', undefined, { source: 'npm:pi-caveman', version: '1.2.3' });
  assert.equal(at(pinned[1], 'payload', 'data', 'source'), 'npm:pi-caveman@1.2.3');
  assert.deepEqual(calls, [
    'list',
    'checkUpdates',
    'update:npm:pi-caveman',
    'remove:npm:pi-caveman',
    'pin:npm:pi-caveman@1.2.3'
  ]);
});

test('Dispatcher: delegates pi.agents.get and pi.agents.update for local connection', async () => {
  const setup = createTestSetup();
  const getRes = await sendCommand(setup, 'pi.agents.get', '@daemon', {});
  assert.equal(at(getRes[0], 'payload', 'state'), 'accepted');
  assert.equal(at(getRes[1], 'payload', 'state'), 'completed');
  assert.ok(Array.isArray(at(getRes[1], 'payload', 'data', 'packages')));
  assert.ok(Array.isArray(at(getRes[1], 'payload', 'data', 'agents')));
  assert.ok(Array.isArray(at(getRes[1], 'payload', 'data', 'thinkingLevels')));
});

test('Dispatcher: executes daemon.getConfig and returns config', async () => {
  const { dispatcher, ws, conn } = createTestSetup();

  await dispatcher.handle(conn, {
    protocol: 1,
    kind: 'command',
    id: 'cmd_1',
    ts: Date.now(),
    commandId: 'c_get_cfg',
    type: 'daemon.getConfig',
    payload: {}
  });

  const ack = JSON.parse(ws.sentMessages[0]!);
  assert.equal(ack.kind, 'ack');
  assert.equal(at(ack, 'payload', 'state'), 'accepted');

  const res = JSON.parse(ws.sentMessages[1]!);
  assert.equal(res.kind, 'result');
  assert.equal(at(res, 'payload', 'state'), 'completed');
  assert.ok(at(res, 'payload', 'data', 'workerIdleTimeoutMs') !== undefined);
});

test('Dispatcher: deduplicates repeated commands with identical commandId', async () => {
  const { dispatcher, ws, conn } = createTestSetup();

  // Send first command
  await dispatcher.handle(conn, {
    protocol: 1,
    kind: 'command',
    id: 'cmd_1',
    ts: Date.now(),
    commandId: 'c_unique_123',
    type: 'daemon.getConfig',
    payload: {}
  });

  assert.equal(ws.sentMessages.length, 2); // ack + result
  const firstResult = JSON.parse(ws.sentMessages[1]!);
  assert.equal(at(firstResult, 'payload', 'state'), 'completed');

  // Send exact same commandId again
  await dispatcher.handle(conn, {
    protocol: 1,
    kind: 'command',
    id: 'cmd_2',
    ts: Date.now(),
    commandId: 'c_unique_123',
    type: 'daemon.getConfig',
    payload: {}
  });

  assert.equal(ws.sentMessages.length, 4); // second ack + second result
  const secondResult = JSON.parse(ws.sentMessages[3]!);
  assert.equal(at(secondResult, 'payload', 'state'), 'deduplicated');
  assert.deepEqual(at(secondResult, 'payload', 'data'), at(firstResult, 'payload', 'data'));
});

test('Dispatcher: daemon.setConfig validates workerIdleTimeoutMs and updates runtime', async () => {
  const { dispatcher, ws, conn } = createTestSetup();

  // Valid update to 5 minutes (300,000 ms)
  await dispatcher.handle(conn, {
    protocol: 1,
    kind: 'command',
    id: 'cmd_set',
    ts: Date.now(),
    commandId: 'c_set_cfg',
    type: 'daemon.setConfig',
    payload: { workerIdleTimeoutMs: 300000 }
  });

  const res = JSON.parse(ws.sentMessages[1]!);
  assert.equal(at(res, 'payload', 'state'), 'completed');
  assert.equal(at(res, 'payload', 'data', 'workerIdleTimeoutMs'), 300000);

  // Invalid update: negative timeout -> should reject
  await dispatcher.handle(conn, {
    protocol: 1,
    kind: 'command',
    id: 'cmd_set_inv',
    ts: Date.now(),
    commandId: 'c_set_cfg_inv',
    type: 'daemon.setConfig',
    payload: { workerIdleTimeoutMs: -100 }
  });

  const sent = ws.sentMessages.slice(2).map((m) => JSON.parse(m));
  const errEnvelope = sent.find((m) => m.kind === 'error');
  const errRes = sent.find((m) => m.kind === 'result');
  assert.ok(errEnvelope);
  assert.ok(errRes);
  assert.ok(sent.indexOf(errEnvelope) < sent.indexOf(errRes), 'Error envelope must precede rejected result');
  assert.equal(at(errRes, 'payload', 'state'), 'rejected');
});

test('Dispatcher: executes remote.* commands and enforces remote allowlist', async () => {
  const { RemoteManager } = await import('../../remote/RemoteManager.js');
  const { RemoteAuthManager } = await import('../../remote/RemoteAuthManager.js');
  const manager = new ConnectionManager();
  const registry = new SessionRegistry({
    piExecutablePath: 'node',
    capabilities: { version: '0.85.1', supported: true, modes: ['rpc'], features: [] },
    workerIdleTimeoutMs: 60000,
    connectionManager: manager
  });

  const devFile = path.join(os.tmpdir(), `pi_remote_disp_${Date.now()}.json`);
  const authManager = new RemoteAuthManager(devFile);
  const remoteManager = new RemoteManager(undefined, authManager);
  const dispatcher = new Dispatcher(registry, manager, undefined, remoteManager);

  // Set fake listener port so remoteManager can start
  remoteManager.setListenerPort(55555);

  const ws = new MockWebSocket();
  const conn = new Connection({
    ws: ws,
    expectedToken: 'tok',
    daemonVersion: '0.1.0',
    startedAt: Date.now(),
    piInfo: { path: 'node', version: '0.85.1', supported: true },
    onCommand: async () => {},
    onClose: () => {}
  });
  conn.state = 'ready';

  function getLastResult(mockWs: MockWebSocket): SentMessage | null {
    for (let i = mockWs.sentMessages.length - 1; i >= 0; i--) {
      const msg = parseSent(mockWs.sentMessages[i]!);
      if (msg.kind === 'result') return msg;
    }
    return null;
  }

  // 1. remote.getStatus
  await dispatcher.handle(conn, {
    protocol: 1,
    kind: 'command',
    id: 'cmd_rg',
    ts: Date.now(),
    commandId: 'c_rem_get',
    type: 'remote.getStatus',
    payload: {}
  });
  const res1 = getLastResult(ws);
  assert.equal(at(res1, 'payload', 'state'), 'completed');
  assert.equal(at(res1, 'payload', 'data', 'enabled'), false);

  // 2. remote.setOptions
  await dispatcher.handle(conn, {
    protocol: 1,
    kind: 'command',
    id: 'cmd_opt',
    ts: Date.now(),
    commandId: 'c_rem_opt',
    type: 'remote.setOptions',
    payload: { defaultMode: 'control' }
  });
  const res2 = getLastResult(ws);
  assert.equal(at(res2, 'payload', 'state'), 'completed');
  assert.equal(at(res2, 'payload', 'data', 'options', 'defaultMode'), 'control');

  // Pair a test device
  const pairing = authManager.generatePairing(60000);
  const paired = authManager.pair(pairing.secret, 'Test Client', '127.0.0.1', 'view');

  // 3. Remote connection in 'view' mode:
  const remoteWs = new MockWebSocket();
  const remoteConn = new Connection({
    ws: remoteWs,
    expectedToken: 'tok',
    daemonVersion: '0.1.0',
    startedAt: Date.now(),
    piInfo: { path: 'node', version: '0.85.1', supported: true },
    remoteManager,
    onCommand: async () => {},
    onClose: () => {}
  });
  remoteConn.state = 'ready';
  remoteConn.isRemote = true;
  remoteConn.deviceId = paired.deviceId;

  // Remote attempts remote.* -> MUST BE BLOCKED
  await dispatcher.handle(remoteConn, {
    protocol: 1,
    kind: 'command',
    id: 'cmd_rem_att',
    ts: Date.now(),
    commandId: 'c_rem_att',
    type: 'remote.getStatus',
    payload: {}
  });
  const res3 = getLastResult(remoteWs);
  assert.equal(at(res3, 'payload', 'state'), 'rejected');
  assert.ok(String(at(res3, 'payload', 'error')).includes('not permitted'));

  // Remote attempts daemon.setConfig -> MUST BE BLOCKED
  await dispatcher.handle(remoteConn, {
    protocol: 1,
    kind: 'command',
    id: 'cmd_cfg_att',
    ts: Date.now(),
    commandId: 'c_cfg_att',
    type: 'daemon.setConfig',
    payload: { workerIdleTimeoutMs: 5000 }
  });
  const res4 = getLastResult(remoteWs);
  assert.equal(at(res4, 'payload', 'state'), 'rejected');

  // Remote attempts pi.packages.* -> MUST BE BLOCKED
  await dispatcher.handle(remoteConn, {
    protocol: 1,
    kind: 'command',
    id: 'cmd_pkg_att',
    ts: Date.now(),
    commandId: 'c_pkg_att',
    type: 'pi.packages.list',
    payload: {}
  });
  const res5 = getLastResult(remoteWs);
  assert.equal(at(res5, 'payload', 'state'), 'rejected');
  await dispatcher.handle(remoteConn, {
    protocol: 1,
    kind: 'command',
    id: 'cmd_pkg_check_att',
    ts: Date.now(),
    commandId: 'c_pkg_check_att',
    type: 'pi.packages.list',
    payload: { checkUpdates: true }
  });
  assert.equal(at(getLastResult(remoteWs), 'payload', 'state'), 'rejected');

  // Remote attempts pi.agents.get -> MUST BE BLOCKED
  await dispatcher.handle(remoteConn, {
    protocol: 1,
    kind: 'command',
    id: 'cmd_agents_get_att',
    ts: Date.now(),
    commandId: 'c_ag_att',
    type: 'pi.agents.get',
    payload: {}
  });
  const resAgentsGet = getLastResult(remoteWs);
  assert.equal(at(resAgentsGet, 'payload', 'state'), 'rejected');

  // Remote attempts pi.agents.update -> MUST BE BLOCKED
  await dispatcher.handle(remoteConn, {
    protocol: 1,
    kind: 'command',
    id: 'cmd_agents_upd_att',
    ts: Date.now(),
    commandId: 'c_au_att',
    type: 'pi.agents.update',
    payload: { changes: [] }
  });
  const resAgentsUpd = getLastResult(remoteWs);
  assert.equal(at(resAgentsUpd, 'payload', 'state'), 'rejected');

  // Remote in view mode attempts workspace.saveFile -> MUST BE BLOCKED
  await dispatcher.handle(remoteConn, {
    protocol: 1,
    kind: 'command',
    id: 'cmd_write_blocked',
    ts: Date.now(),
    commandId: 'c_blk_write',
    type: 'workspace.saveFile',
    payload: { path: 'a.txt', content: 'hello', revision: '0'.repeat(64) }
  });
  const res6 = getLastResult(remoteWs);
  assert.equal(at(res6, 'payload', 'state'), 'rejected');

  // Remote in view mode attempts agent.prompt -> MUST BE BLOCKED
  await dispatcher.handle(remoteConn, {
    protocol: 1,
    kind: 'command',
    id: 'cmd_prompt_blocked',
    ts: Date.now(),
    commandId: 'c_blk_prompt',
    type: 'agent.prompt',
    payload: { text: 'hello' },
    sessionId: 'sess_1'
  });
  const res7 = getLastResult(remoteWs);
  assert.equal(at(res7, 'payload', 'state'), 'rejected');

  // Local connection attempts daemon.setConfig { remote: ... } -> MUST BE BLOCKED with CONFIG_INVALID
  await dispatcher.handle(conn, {
    protocol: 1,
    kind: 'command',
    id: 'cmd_inj_cfg',
    ts: Date.now(),
    commandId: 'c_inj_cfg',
    type: 'daemon.setConfig',
    payload: { remote: { customTunnelCommand: 'calc.exe' } }
  });
  const res8 = getLastResult(ws);
  assert.equal(at(res8, 'payload', 'state'), 'rejected');
  assert.ok(String(at(res8, 'payload', 'error')).includes('cannot modify "remote"'));

  try {
    fs.unlinkSync(devFile);
  } catch {}
});

test('Dispatcher: agent.interrupt clears queues without marking the worker idle', async () => {
  const setup = createTestSetup();
  const session = await setup.registry.createSession({ cwd: os.tmpdir() });
  session.queue = { steering: ['queued steer 1'], followUp: ['queued follow-up 2'] };
  session.status = 'working';
  session.isStreaming = true;
  const commands: string[] = [];
  session.worker = fakeWorker({
    send: async ({ command }) => {
      commands.push(command);
      return { type: 'response', success: true, data: {} };
    }
  });

  const res = await sendCommand(setup, 'agent.interrupt', session.id);
  const resultMsg = res.find((m) => m.kind === 'result');
  assert.ok(resultMsg, 'must receive result');
  assert.equal(at(resultMsg, 'payload', 'state'), 'completed');
  assert.equal(at(resultMsg, 'payload', 'data', 'interrupted'), true);
  assert.deepEqual(at(resultMsg, 'payload', 'data', 'queue'), { steering: [], followUp: [] });
  assert.deepEqual(session.queue, { steering: [], followUp: [] });
  assert.deepEqual(commands, ['clear_queue', 'abort']);
  assert.equal(session.status, 'working');
  assert.equal(session.isStreaming, true);
  await setup.registry.closeAll();
});

test('Dispatcher: agent.interrupt responds before Pi finishes becoming idle', { timeout: 10_000 }, async () => {
  const setup = createTestSetup();
  const session = await setup.registry.createSession({ cwd: os.tmpdir() });
  session.status = 'working';
  session.isStreaming = true;
  let releaseAbort!: () => void;
  const abortPending = new Promise<void>((resolve) => {
    releaseAbort = resolve;
  });
  const commands: string[] = [];
  session.worker = fakeWorker({
    send: async ({ command }) => {
      commands.push(command);
      if (command === 'abort') await abortPending;
      return { type: 'response', success: true, data: {} };
    }
  });

  const responsePromise = sendCommand(setup, 'agent.interrupt', session.id);
  try {
    const response = await Promise.race([
      responsePromise,
      new Promise<null>((resolve) => setTimeout(() => resolve(null), 500))
    ]);
    assert.ok(response, 'interrupt response must not wait for Pi idle');
    const result = response.find((message) => message.kind === 'result');
    assert.equal(at(result, 'payload', 'state'), 'completed');
    assert.deepEqual(commands, ['clear_queue', 'abort']);
    assert.equal(session.status, 'working');
    assert.equal(session.isStreaming, true);
  } finally {
    releaseAbort();
    await responsePromise;
    await setup.registry.closeAll();
  }
});

test('Dispatcher: session.getHistory paginates historical entries backwards', async () => {
  const setup = createTestSetup();
  const session = await setup.registry.createSession({ cwd: os.tmpdir() });
  for (let i = 1; i <= 120; i++) {
    session.entries.push({ id: `entry_${i}`, role: i % 2 === 0 ? 'assistant' : 'user', text: `Message ${i}` });
  }

  const res1 = await sendCommand(setup, 'session.getHistory', session.id, { beforeId: 'entry_100', limit: 30 });
  const result1 = res1.find((m) => m.kind === 'result');
  assert.ok(result1, 'must receive result');
  assert.equal(at(result1, 'payload', 'state'), 'completed');
  assert.equal(at(result1, 'payload', 'data', 'entries', 'length'), 30);
  assert.equal(at(result1, 'payload', 'data', 'entries', '0', 'id'), 'entry_70');
  assert.equal(at(result1, 'payload', 'data', 'entries', '29', 'id'), 'entry_99');
  assert.equal(at(result1, 'payload', 'data', 'hasMore'), true);
  assert.equal(at(result1, 'payload', 'data', 'totalEntries'), 120);

  const res2 = await sendCommand(setup, 'session.getHistory', session.id, { beforeId: 'entry_70', limit: 100 });
  const result2 = res2.find((m) => m.kind === 'result');
  assert.equal(at(result2, 'payload', 'data', 'entries', 'length'), 69);
  assert.equal(at(result2, 'payload', 'data', 'entries', '0', 'id'), 'entry_1');
  assert.equal(at(result2, 'payload', 'data', 'hasMore'), false);
});

test('Dispatcher: paging back restores the original surface from the recorded result without a worker', async () => {
  const setup = createTestSetup();
  try {
    const session = await setup.registry.createSession({ cwd: os.tmpdir() });
    const details = {
      schemaVersion: 1,
      title: 'Queue',
      alternative: 'Two jobs',
      message: {
        version: '1.0',
        createSurface: {
          surfaceId: 'queue',
          catalogId: 'piframe:1',
          components: [{ id: 'root', component: 'Text', text: 'Jobs left: 2' }]
        }
      }
    };
    session.restoreTranscript([
      { id: 'old', role: 'user', content: 'Queue?' },
      { id: 'call', role: 'assistant', content: [{ type: 'toolCall', id: 'tc', name: 'ui_render', arguments: {} }] },
      { id: 'result', role: 'toolResult', toolCallId: 'tc', toolName: 'ui_render', content: 'Two jobs', details },
      { id: 'reply', role: 'assistant', content: 'The queue.', stopReason: 'stop' },
      ...Array.from({ length: 20 }, (_, i) => ({ id: 'later_' + i, role: 'user', content: 'Later' }))
    ]);
    const beforeId = session.getSnapshot().transcript.beforeId;
    assert.equal(beforeId, 'later_0');
    const page = await sendCommand(setup, 'session.getHistory', session.id, { unit: 'message', beforeId });
    const data = at(
      page.find((m) => m.kind === 'result'),
      'payload',
      'data'
    );
    assert.deepEqual(at(data, 'entries', '1', 'content', '0', 'arguments'), details);
    assert.equal(at(data, 'entries', '2', 'content'), 'Two jobs');
    assert.equal(session.worker, undefined);
  } finally {
    await setup.registry.closeAll();
  }
});

test('Dispatcher: conversation history includes a whole reply at the page boundary', async () => {
  const setup = createTestSetup();
  try {
    const session = await setup.registry.createSession({ cwd: os.tmpdir() });
    session.entries.push(
      { id: 'older', role: 'user', text: 'Older prompt' },
      { id: 'partial', role: 'assistant', text: 'Interrupted output', stopReason: 'aborted' },
      { id: 'prompt', role: 'user', text: 'Prompt for a long run' },
      ...Array.from({ length: 110 }, (_, index) => ({
        id: `step_${index}`,
        role: 'assistant',
        content: [
          { type: 'text', text: 'Working' },
          { type: 'toolCall', id: `call_${index}` }
        ],
        stopReason: 'toolUse'
      })),
      { id: 'answer', message: { role: 'assistant', content: [{ type: 'text', text: 'Final reply' }] } },
      ...Array.from({ length: 19 }, (_, index) => ({
        id: `steer_${index}`,
        role: 'user',
        text: 'A later user message'
      }))
    );

    const snapshot = session.getSnapshot();
    assert.equal(snapshot.transcript.entries[0]?.id, 'step_0');
    assert.equal(at(snapshot, 'transcript', 'olderMessageCount'), 2);
    assert.equal(at(snapshot, 'transcript', 'beforeId'), 'step_0');
    const page = await sendCommand(setup, 'session.getHistory', session.id, { unit: 'message', limit: 20 });
    const data = at(
      page.find((m) => m.kind === 'result'),
      'payload',
      'data'
    );
    assert.equal(at(data, 'entries', '0', 'id'), 'step_0');
    assert.equal(at(data, 'entries', 'length'), 130);
    assert.equal(at(data, 'olderMessageCount'), 2);
    assert.equal(at(data, 'beforeId'), 'step_0');

    const older = await sendCommand(setup, 'session.getHistory', session.id, {
      unit: 'message',
      limit: 20,
      beforeId: 'step_0'
    });
    const olderData = at(
      older.find((m) => m.kind === 'result'),
      'payload',
      'data'
    );
    assert.equal(at(olderData, 'entries', '0', 'id'), 'older');
    assert.equal(at(olderData, 'entries', '1', 'id'), 'partial');
    assert.equal(at(olderData, 'entries', '2', 'id'), 'prompt');
    assert.equal(at(olderData, 'olderMessageCount'), 0);
    assert.equal(at(olderData, 'hasMore'), false);
  } finally {
    await setup.registry.closeAll();
  }
});

test('Dispatcher: session.create starts the Pi worker in the background so the first prompt is not stalled', async () => {
  const repo = createGitRepo();
  const setup = createTestSetup();
  try {
    const started: string[] = [];
    setup.registry.ensureWorkerForSession = async (id: string) => {
      started.push(id);
      throw new Error('start failures must not fail session.create');
    };
    const messages = await sendCommand(setup, 'session.create', undefined, { cwd: repo.root });
    assert.equal(messages.find((m) => m.kind === 'result')?.payload.state, 'completed');
    assert.equal(started.length, 1);
  } finally {
    repo.cleanup();
  }
});

// Long enough for the default settle window plus a status read, or a poll on Linux.
const WORKSPACE_EVENT_LIMIT_MS = 15_000;
const WORKSPACE_EVENT_STEP_MS = 20;
/** How long the first edit waits for the watcher's baseline read, and how often the file is edited again after it. */
const WORKSPACE_EDIT_EVERY_MS = 1_000;

test('Dispatcher: an attached client gets workspace.changed when a file changes on disk (#161)', async () => {
  const repo = createGitRepo();
  const setup = createTestSetup();
  try {
    const session = await setup.registry.createSession({ cwd: repo.root });
    setup.manager.add(setup.conn);
    setup.conn.attachedSessions.add(session.id);
    setup.dispatcher.watchWorkspace(setup.conn, session.id);
    const changed = () =>
      setup.ws.sentMessages.map(parseSent).filter((m) => m.kind === 'event' && m.type === 'workspace.changed');
    // The watcher's first status read is the baseline. Under load it can land after an edit, which then counts as
    // baseline, and on Windows a single write can go unreported. So edit again, with new content, until an event
    // arrives: any edit the watcher sees after its baseline must send one.
    const deadline = Date.now() + WORKSPACE_EVENT_LIMIT_MS;
    let edits = 0;
    let nextEdit = Date.now() + WORKSPACE_EDIT_EVERY_MS;
    while (changed().length === 0 && Date.now() < deadline) {
      if (Date.now() >= nextEdit) {
        fs.writeFileSync(path.join(repo.root, 'file.txt'), `edited outside the agent ${++edits}\n`);
        nextEdit = Date.now() + WORKSPACE_EDIT_EVERY_MS;
      }
      await new Promise((resolve) => setTimeout(resolve, WORKSPACE_EVENT_STEP_MS));
    }
    const [event] = changed();
    assert.ok(event, 'no workspace.changed event arrived');
    assert.equal(event.sessionId, session.id);
    assert.equal(event.seq, 0);

    setup.dispatcher.unwatchWorkspace(setup.conn, session.id);
  } finally {
    await setup.dispatcher.dispose();
    repo.cleanup();
  }
});
