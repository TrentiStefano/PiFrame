import test from 'node:test';
import * as assert from 'node:assert/strict';
import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';
import { Session } from '../Session.js';
import { SessionRegistry } from '../SessionRegistry.js';
import { ConnectionManager } from '../../server/wsServer.js';

const root = fs.mkdtempSync(path.join(os.tmpdir(), 'surface-history-'));
const previous = process.env.PI_FRAME_HOME;
process.env.PI_FRAME_HOME = root;
test.after(() => {
  if (previous === undefined) delete process.env.PI_FRAME_HOME;
  else process.env.PI_FRAME_HOME = previous;
  fs.rmSync(root, { recursive: true, force: true });
});

const definition = {
  schemaVersion: 1,
  title: 'Request',
  alternative: 'A cache hit',
  message: {
    version: '1.0',
    createSurface: {
      surfaceId: 'cache',
      catalogId: 'piframe:1',
      components: [{ id: 'root', component: 'Text', text: 'From local storage' }]
    }
  }
};
function history(args: object, details?: object) {
  return [
    { id: 'a1', role: 'assistant', content: [{ type: 'toolCall', name: 'ui_render', id: 'call', arguments: args }] },
    {
      id: 'r1',
      role: 'toolResult',
      toolName: 'ui_render',
      toolCallId: 'call',
      content: [{ type: 'text', text: 'A cache hit' }],
      details
    }
  ];
}
async function reopen(id: string, entries: Record<string, unknown>[] = history({})) {
  const events: string[] = [];
  const session = new Session({ id, cwd: root, onBroadcast: (event) => events.push(event.type) });
  session.reconcileEntries(entries);
  const transcript = session.getSnapshot().transcript;
  await session.close();
  assert.deepEqual(events, []);
  return JSON.stringify(transcript.entries);
}

test('recorded result details repair missing arguments and are sent just once', async () => {
  const entries = history({}, definition);
  const restored = await reopen('s_recovered', entries);
  assert.match(restored, /"arguments":\{"schemaVersion":1/);
  assert.equal(restored.split('From local storage').length, 2);
  assert.match(await reopen('s_recovered'), /From local storage/);
});

test('an unsuccessful result never seeds a saved definition and missing data keeps its alternative', async () => {
  const entries = history(definition);
  const failed = entries.map((e) => (e.role === 'toolResult' ? { ...e, isError: true } : e));
  await reopen('s_failed', failed);
  const missing = await reopen('s_failed');
  assert.match(missing, /A cache hit/);
  assert.doesNotMatch(missing, /From local storage/);
});

test('a committed call survives loss of worker, journal and recorded arguments, scoped to its session and Pi entry', async () => {
  const id = 's_committed';
  const live = new Session({ id, cwd: root });
  const stored = history(definition);
  for (const { id: entryId, ...message } of stored)
    live.emitCustomEvent('message.completed', { message: { ...message, id: 'msg_' + entryId, provisional: true } });
  live.identifyMessages(stored.map((message) => ({ type: 'message', id: message.id, message })));
  await live.close();
  fs.rmSync(path.join(root, 'journal', id), { recursive: true, force: true });
  assert.match(await reopen(id), /From local storage/);
  assert.doesNotMatch(await reopen('s_other'), /From local storage/);
  assert.doesNotMatch(
    await reopen(
      id,
      history({}).map((e) => ({ ...e, id: e.id + '2' }))
    ),
    /From local storage/
  );
  const registry = new SessionRegistry({
    piExecutablePath: process.execPath,
    capabilities: { version: '1.8.0', supported: true, modes: [], features: [] },
    workerIdleTimeoutMs: 1800000,
    connectionManager: new ConnectionManager()
  });
  await registry.deleteSession(id);
  await registry.closeAll();
  assert.doesNotMatch(await reopen(id), /From local storage/);
});
