// Custom visuals in the daemon (#324): history, deletion, submissions and frames. The source is only ever data.
import test from 'node:test';
import * as assert from 'node:assert/strict';
import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';
import { adaptPiEvent } from '../../pi/PiEventAdapter.js';
import { SnapshotBuilder } from '../../journal/SnapshotBuilder.js';
import { Connection, type ConnectionSocket } from '../../server/connection.js';
import { Session } from '../Session.js';
import { deleteSurfaceHistory, inheritSurfaceHistory } from '../surfaceHistory.js';
import { findSurface, listSurfaces } from '../surfaceIndex.js';
import { assertSurfaceSubmission } from '../surfaceSubmission.js';

const root = fs.mkdtempSync(path.join(os.tmpdir(), 'visual-history-'));
const previous = process.env.PI_FRAME_HOME;
process.env.PI_FRAME_HOME = root;
test.after(() => {
  if (previous === undefined) delete process.env.PI_FRAME_HOME;
  else process.env.PI_FRAME_HOME = previous;
  fs.rmSync(root, { recursive: true, force: true, maxRetries: 5, retryDelay: 100 });
});

const definition = (source = 'onmessage = () => {};', data: object = { period: 4 }) => ({
  schemaVersion: 1,
  title: 'Orbit',
  alternative: 'One planet circles a star.',
  visual: { surfaceId: 'orbit', kind: 'canvas', source, data }
});

function history(args: object, details?: object, isError = false) {
  return [
    { id: 'a1', role: 'assistant', content: [{ type: 'toolCall', name: 'ui_visualize', id: 'call', arguments: args }] },
    { id: 'r1', role: 'toolResult', toolName: 'ui_visualize', toolCallId: 'call', content: [], details, isError }
  ];
}

type Call = { arguments: object; surfaceRevision?: number };
async function reopen(id: string, entries: Record<string, unknown>[]) {
  const session = new Session({ id, cwd: root });
  session.reconcileEntries(entries);
  const transcript = session.getSnapshot().transcript.entries as { role: string; content: Call[]; details?: unknown }[];
  await session.close();
  return { call: transcript.find((entry) => entry.role === 'assistant')!.content[0]!, transcript };
}

test('replay restores a numbered visual, sends it once and recovers it from the saved copy at the size limits', async () => {
  // Control characters are the longest a source gets on disk: six bytes for one.
  const largest = definition('\u0001'.repeat(1024 * 1024), { rows: 'x'.repeat(2 * 1024 * 1024 - 11) });
  const { call, transcript } = await reopen('s_visual', history(largest, { revision: 1, definition: largest }));
  assert.equal(call.surfaceRevision, 1);
  assert.deepEqual(call.arguments, largest);
  assert.ok(transcript.every((entry) => entry.details === undefined));
  const bare = await reopen('s_visual', history({}));
  assert.deepEqual([bare.call.surfaceRevision, bare.call.arguments], [1, largest]);
});

test('a failed call and a deleted session restore no visual, and an oversized one keeps only its summary', async () => {
  const failed = await reopen('s_failed', history(definition(), undefined, true));
  assert.equal(failed.call.surfaceRevision, undefined);
  const summary = {
    schemaVersion: 1,
    title: 'Orbit',
    alternative: 'One planet circles a star.',
    message: { createSurface: { surfaceId: 'orbit', components: [] } }
  };
  for (const [id, over] of [
    ['s_over', definition('x'.repeat(1024 * 1024 + 1))],
    ['s_wide', definition('x', { rows: 'x'.repeat(2 * 1024 * 1024) })]
  ] as const) {
    const { call } = await reopen(id, history(over, { revision: 1, definition: over }));
    assert.deepEqual([call.surfaceRevision, call.arguments], [1, summary]);
  }

  await reopen('s_deleted', history(definition(), { revision: 1, definition: definition() }));
  deleteSurfaceHistory('s_deleted');
  assert.equal((await reopen('s_deleted', history({}))).call.surfaceRevision, undefined);
});

test('the snapshot keeps only the text of a visual result', () => {
  const entry = { role: 'toolResult', toolName: 'ui_visualize', details: { definition: definition() } };
  assert.equal(SnapshotBuilder.sanitizeEntry(entry).details, undefined);
});

test('a visual announces its progress and streams none of its source', () => {
  const ctx = { sessionId: 'live' };
  const update = (type: string, fields: Record<string, string>) =>
    adaptPiEvent({ type: 'message_update', assistantMessageEvent: { type, contentIndex: 0, ...fields } }, ctx);
  assert.deepEqual(update('toolcall_start', { id: 'v', toolName: 'ui_visualize' }), [
    { type: 'toolcall.started', payload: { contentIndex: 0, toolCallId: 'v', toolName: 'ui_visualize' } }
  ]);
  assert.deepEqual(update('toolcall_delta', { delta: '{"visual":{"source":"', toolCallId: 'v' }), []);
  update('toolcall_start', { id: 'w', toolName: 'write' });
  assert.equal(update('toolcall_delta', { delta: '{' }).length, 1);
});

test('a visual takes only a bounded proposal, for a revision that a client can run', async () => {
  let submitted = 0;
  const submit = async (definitionShown: object, revision: number, values: object) => {
    // A session of its own: the daemon keeps the first copy of a call it saw.
    const session = new Session({ id: 's_submit_' + ++submitted, cwd: root });
    session.reconcileEntries(history(definitionShown, { revision: 1, definition: definitionShown }));
    const data = { surfaceId: 'orbit', revision, toolCallId: 'call', values };
    const payload = { text: 'Run it\nPiFrame data: ' + JSON.stringify(data), surface: { ...data, submissionId: 's1' } };
    try {
      assertSurfaceSubmission(session, payload);
    } finally {
      await session.close();
    }
  };
  await assert.doesNotReject(submit(definition(), 1, { period: 4 }));
  await assert.rejects(submit(definition(), 2, {}), /no such view revision/);
  await assert.rejects(submit(definition(), 1, { nested: { a: 1 } }), /out of bounds/);
  // Kept only as its summary, it was never shown running.
  await assert.rejects(submit(definition('x'.repeat(1024 * 1024 + 1)), 1, {}), /no such view revision/);
});

test('a client without chunked transfer gets the frame without the visual instead of one over 4 MiB', () => {
  const sent: string[] = [];
  const handlers = new Map<string, (data: Buffer) => void>();
  const ws: ConnectionSocket = {
    readyState: 1,
    on(event: string, listener: (data: Buffer) => void) {
      handlers.set(event, listener);
    },
    send(data: string, cb: () => void) {
      sent.push(data);
      cb();
    },
    close() {}
  };
  const connection = new Connection({
    ws,
    expectedToken: 'tok',
    daemonVersion: '0.1.0',
    startedAt: Date.now(),
    piInfo: { path: 'pi', version: '0.85.1', supported: true },
    onCommand: async () => {},
    onClose: () => {}
  });
  const large = definition('x'.repeat(1024 * 1024), { rows: 'é'.repeat(1024 * 1024), more: 'x'.repeat(1024 * 1024) });
  connection.send({
    protocol: 1,
    kind: 'event',
    id: 'e',
    ts: 1,
    sessionId: 's',
    seq: 1,
    type: 'tool.started',
    payload: { args: large }
  });
  assert.equal(sent.length, 1);
  assert.ok(Buffer.byteLength(sent[0]!) < 1024);
});

/** Two revisions of one visual: the second made by edits, so only its result holds the complete definition. */
function revised() {
  const first = { ...definition(), visual: { ...definition().visual, libraries: ['d3', 'three'] } };
  const second = { ...first, visual: { ...first.visual, source: 'onmessage = () => 2;', data: { period: 8 } } };
  const call = (n: number, name: string, args: object, details?: object) => [
    { id: `a${n}`, role: 'assistant', content: [{ type: 'toolCall', name, id: `call${n}`, arguments: args }] },
    { id: `r${n}`, role: 'toolResult', toolName: name, toolCallId: `call${n}`, content: [], details, isError: false }
  ];
  const edit = { surfaceId: 'orbit', baseRevision: 1, visualData: second.visual.data };
  const entries = (withResults: boolean) =>
    structuredClone([
      ...call(1, 'ui_visualize', first, withResults ? { revision: 1, definition: first } : undefined),
      ...call(2, 'ui_update', edit, withResults ? { revision: 2, definition: second } : undefined)
    ]);
  return { first, second, entries };
}

test('every revision comes back with its source, data, kind and libraries after a restart and in a fork', async () => {
  const { first, second, entries } = revised();
  const read = async (id: string, recorded: Record<string, unknown>[]) => {
    const session = new Session({ id, cwd: root });
    session.reconcileEntries(recorded);
    const found = [1, 2].map((revision) => findSurface(session.entries, `call${revision}`, revision)?.definition);
    const listed = listSurfaces(session.entries).surfaces[0]!;
    await session.close();
    return { found, revisions: listed.revisions.map((item) => item.revision) };
  };
  const expected = { found: [first, second], revisions: [1, 2] };
  assert.deepEqual(await read('s_rev', entries(true)), expected);
  // A new daemon process reads what it saved, even from a Pi record that lost its results.
  assert.deepEqual(await read('s_rev', entries(false)), expected);

  inheritSurfaceHistory('s_rev', 's_fork', entries(false));
  deleteSurfaceHistory('s_rev');
  assert.deepEqual(await read('s_fork', entries(false)), expected);
});

test('a visual from a newer schema keeps its title, summary and source', async () => {
  const newer = { ...definition(), schemaVersion: 2 };
  const { call } = await reopen('s_newer', history(newer, { revision: 1, definition: newer }));
  assert.deepEqual(call.arguments, {
    schemaVersion: 2,
    title: 'Orbit',
    alternative: 'One planet circles a star.',
    visual: { surfaceId: 'orbit', source: 'onmessage = () => {};' }
  });
});
