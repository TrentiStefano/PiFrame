// A client can list every generated surface of a session's active branch, also in history it has not loaded, and
// fetch one revision's definition when it is opened (#331, PCP spec "Listing a session's surfaces").
import test from 'node:test';
import * as assert from 'node:assert/strict';
import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';
import { Dispatcher } from '../Dispatcher.js';
import { Session } from '../../sessions/Session.js';
import { SessionIndex } from '../../sessions/SessionIndex.js';
import { deleteSurfaceHistory, inheritSurfaceHistory } from '../../sessions/surfaceHistory.js';
import type { PcpCommandType } from '@piframe/pcp-ts';
import {
  at,
  commandEnvelope,
  fakeConnection,
  fakeConnectionManager,
  fakeIndex,
  fakePiPackages,
  fakeRegistry,
  fakeRemoteManager,
  parseSent,
  type SentMessage
} from './fakes.js';

const home = fs.mkdtempSync(path.join(os.tmpdir(), 'piframe-surface-list-'));
const previousHome = process.env.PI_FRAME_HOME;
process.env.PI_FRAME_HOME = home;
test.after(() => {
  if (previousHome === undefined) delete process.env.PI_FRAME_HOME;
  else process.env.PI_FRAME_HOME = previousHome;
  fs.rmSync(home, { recursive: true, force: true, maxRetries: 5, retryDelay: 100 });
});

function definition(surfaceId: string, title: string, text: string) {
  return {
    schemaVersion: 1,
    title,
    alternative: `${title}: ${text}`,
    message: {
      version: '1.0',
      createSurface: { surfaceId, catalogId: 'piframe:1', components: [{ id: 'root', component: 'Text', text }] }
    }
  };
}

/** One answer that published one revision, as the transcript holds it. */
function published(id: string, surfaceId: string, title: string, revision: number, isError = false) {
  const call = `call-${id}`;
  return [
    { id: `u-${id}`, role: 'user', content: `Ask ${id}` },
    {
      id: `a-${id}`,
      role: 'assistant',
      content: [{ type: 'toolCall', id: call, name: 'ui_render', arguments: {} }]
    },
    {
      id: `r-${id}`,
      role: 'toolResult',
      toolName: 'ui_render',
      toolCallId: call,
      isError,
      content: [{ type: 'text', text: title }],
      details: { revision, definition: definition(surfaceId, title, `text of ${id}`) }
    }
  ];
}

const chatter = (from: number, count: number) =>
  Array.from({ length: count }, (_, i) => [
    { id: `q-${from + i}`, role: 'user', content: 'More' },
    { id: `t-${from + i}`, role: 'assistant', content: [{ type: 'text', text: 'Sure' }], stopReason: 'stop' }
  ]).flat();

let counter = 0;
function fixture(entries: Array<Record<string, unknown>>, options: { isSubsession?: boolean } = {}) {
  const session = new Session({ id: `s_list_${++counter}`, cwd: home, ...options });
  session.restoreTranscript(structuredClone(entries));
  const dispatcher = new Dispatcher(
    fakeRegistry({
      getSession: (id: string) => (id === session.id ? session : undefined),
      getIndex: () => fakeIndex(),
      getPiExecutablePath: () => 'node'
    }),
    fakeConnectionManager({ broadcast() {}, broadcastLocal() {} }),
    fakePiPackages({}),
    fakeRemoteManager({ on() {}, getAuthManager: () => ({ getDevice: () => ({ mode: 'view' }) }) })
  );
  const sent: SentMessage[] = [];
  const conn = fakeConnection({ id: 'c1', deviceId: 'd1', send: (message) => sent.push(parseSent(message)) > 0 });
  let n = 0;
  const run = async (type: PcpCommandType, payload: Record<string, unknown> = {}, isRemote = false) => {
    conn.isRemote = isRemote;
    n += 1;
    const start = sent.length;
    await dispatcher.handle(
      conn,
      commandEnvelope(type, payload, { id: `m${n}`, commandId: `cmd_${n}`, sessionId: session.id })
    );
    return sent.slice(start).find((message) => message.kind === 'result');
  };
  const list = async () => at(await run('session.listSurfaces'), 'payload', 'data');
  return { session, run, list };
}

const history = [
  ...published('1', 'cache', 'Cache', 1),
  ...published('2', 'other', 'Cache', 1),
  ...chatter(0, 40),
  ...published('3', 'cache', 'Cache path', 2),
  ...published('4', 'broken', 'Broken', 1, true)
];

test('lists every surface of the history, newest first, with its revisions and no definitions', async () => {
  const { list, session } = fixture(history);
  assert.deepEqual(await list(), {
    truncated: false,
    surfaces: [
      {
        surfaceId: 'cache',
        title: 'Cache path',
        revisions: [
          { revision: 1, entryId: 'a-1', toolCallId: 'call-1' },
          { revision: 2, entryId: 'a-3', toolCallId: 'call-3' }
        ]
      },
      { surfaceId: 'other', title: 'Cache', revisions: [{ revision: 1, entryId: 'a-2', toolCallId: 'call-2' }] }
    ]
  });
  await session.close();
});

test('returns one revision definition when it is opened, also to a view-only device', async () => {
  const { run, session } = fixture(history);
  const result = await run('session.getSurface', { toolCallId: 'call-1', revision: 1 }, true);
  assert.equal(at(result, 'payload', 'state'), 'completed');
  assert.deepEqual(at(result, 'payload', 'data'), {
    toolName: 'ui_render',
    toolCallId: 'call-1',
    revision: 1,
    definition: definition('cache', 'Cache', 'text of 1')
  });
  assert.equal(at(await run('session.listSurfaces', {}, true), 'payload', 'state'), 'completed');
  const missing = await run('session.getSurface', { toolCallId: 'call-4', revision: 1 });
  assert.equal(at(missing, 'payload', 'state'), 'rejected');
  await session.close();
});

test('never lists a surface of another branch', async () => {
  const [u, a, r] = published('old', 'old', 'Left behind', 1);
  const [u2, a2, r2] = published('new', 'new', 'Current', 1);
  const node = (message: Record<string, unknown>, parentId: string | null) => ({
    type: 'message',
    id: message.id,
    parentId,
    message
  });
  // Both prompts answer the root; the last entry of the file names the active branch.
  const raw = [
    node({ id: 'root', role: 'user', content: 'Start' }, null),
    node(u!, 'root'),
    node(a!, 'u-old'),
    node(r!, 'a-old'),
    node(u2!, 'root'),
    node(a2!, 'u-new'),
    node(r2!, 'a-new')
  ];
  const { list, run, session } = fixture(SessionIndex.projectTranscript(raw));
  assert.deepEqual(
    (at(await list(), 'surfaces') as Array<{ surfaceId: string }>).map((s) => s.surfaceId),
    ['new']
  );
  const other = await run('session.getSurface', { toolCallId: 'call-old', revision: 1 });
  assert.equal(at(other, 'payload', 'state'), 'rejected');
  await session.close();
});

test('a fork lists its own branch and keeps it after the parent is deleted', async () => {
  const parent = fixture(history);
  const branch = history.slice(0, 6);
  const forkId = `s_fork_${++counter}`;
  inheritSurfaceHistory(parent.session.id, forkId, structuredClone(branch));
  deleteSurfaceHistory(parent.session.id);
  const fork = fixture(branch);
  assert.deepEqual(
    (at(await fork.list(), 'surfaces') as Array<{ title: string }>).map((s) => s.title),
    ['Cache', 'Cache']
  );
  await parent.session.close();
  await fork.session.close();
});

test('a subagent session has no surfaces to list', async () => {
  const { list, session } = fixture(history, { isSubsession: true });
  assert.deepEqual(await list(), { truncated: false, surfaces: [] });
  await session.close();
});

test('bounds the list to the newest surfaces and revisions', async () => {
  const many = [
    ...Array.from({ length: 205 }, (_, i) => published(`s${i}`, `s${i}`, `View ${i}`, 1)).flat(),
    ...Array.from({ length: 55 }, (_, i) => published(`r${i}`, 'busy', 'Busy', i + 1)).flat()
  ];
  const { list, session } = fixture(many);
  const data = await list();
  const surfaces = at(data, 'surfaces') as Array<{ surfaceId: string; revisions: Array<{ revision: number }> }>;
  assert.equal(at(data, 'truncated'), true);
  assert.equal(surfaces.length, 200);
  assert.equal(surfaces[0]!.surfaceId, 'busy');
  assert.equal(surfaces[0]!.revisions.length, 50);
  assert.equal(surfaces[0]!.revisions.at(-1)!.revision, 55);
  await session.close();
});
