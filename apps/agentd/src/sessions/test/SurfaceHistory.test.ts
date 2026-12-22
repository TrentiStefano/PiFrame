import test from 'node:test';
import * as assert from 'node:assert/strict';
import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';
import { createHash } from 'node:crypto';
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

const revised = { ...definition, title: 'Request, revised', alternative: 'A cache miss' };
/** One answer: a surface call with its result, as Pi records them. */
function answer(n: number, name: string, args: object, details?: object, isError = false) {
  return [
    { id: 'u' + n, role: 'user', content: 'Go on' },
    { id: 'a' + n, role: 'assistant', content: [{ type: 'toolCall', name, id: 'call', arguments: args }] },
    { id: 'r' + n, role: 'toolResult', toolName: name, toolCallId: 'call', content: [], details, isError }
  ];
}
const patch = { surfaceId: 'cache', baseRevision: 1, data: [] };
const conversation = () => [
  ...answer(1, 'ui_render', definition, definition),
  ...answer(2, 'ui_update', patch, undefined, true),
  ...answer(3, 'ui_update', patch, { revision: 2, definition: revised })
];
function calls(serialized: string) {
  const entries: { content?: { arguments?: object; surfaceRevision?: number }[]; details?: unknown; role: string }[] =
    JSON.parse(serialized);
  return entries.filter((e) => e.role === 'assistant').map((e) => e.content![0]!);
}

test('each successful call restores its own immutable revision, for repeated call IDs and failed updates', async () => {
  const serialized = await reopen('s_revisions', conversation());
  const [first, failed, second] = calls(serialized);
  assert.deepEqual([first!.surfaceRevision, first!.arguments], [1, definition]);
  assert.deepEqual([failed!.surfaceRevision, failed!.arguments], [undefined, patch]);
  assert.deepEqual([second!.surfaceRevision, second!.arguments], [2, revised]);
  assert.equal(serialized.split('A cache miss').length, 2, 'the definition travels once');

  // The daemon's own copy serves a history whose results have lost their details.
  const bare = conversation().map((e) => ({ ...e, details: undefined }));
  const [, , recovered] = calls(await reopen('s_revisions', bare));
  assert.deepEqual([recovered!.surfaceRevision, recovered!.arguments], [2, revised]);
});

test('a snapshot taken before Pi names the messages already carries the revision', async () => {
  const live = new Session({ id: 's_live_update', cwd: root });
  for (const { id: entryId, ...message } of conversation())
    live.emitCustomEvent('message.completed', { message: { ...message, id: 'msg_' + entryId, provisional: true } });
  const [first, , second] = calls(JSON.stringify(live.getSnapshot().transcript.entries));
  await live.close();
  assert.equal(first!.surfaceRevision, 1);
  assert.deepEqual([second!.surfaceRevision, second!.arguments], [2, revised]);
  assert.ok(
    !fs.existsSync(path.join(root, 'surfaces', createHash('sha256').update('["s_live_update"]').digest('hex')))
  );
});

test('a definition at the size limit is served from its saved copy', async () => {
  const room = 2 * 1024 * 1024 - Buffer.byteLength(JSON.stringify(revised));
  const largest = { ...revised, alternative: revised.alternative + 'x'.repeat(room) };
  await reopen('s_largest', answer(1, 'ui_update', patch, { revision: 2, definition: largest }));
  const [recovered] = calls(await reopen('s_largest', answer(1, 'ui_update', patch)));
  assert.equal(recovered!.surfaceRevision, 2);
});
