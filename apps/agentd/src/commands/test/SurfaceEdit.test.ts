// The reader saves an edited surface as a new revision (#332, PCP spec "Saving an edited surface"): the daemon keeps
// it, checks it again, and it behaves as any revision does. Pi's session files are never written.
import test from 'node:test';
import * as assert from 'node:assert/strict';
import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';
import { Dispatcher } from '../Dispatcher.js';
import { Session } from '../../sessions/Session.js';
import { deleteSurfaceHistory, inheritSurfaceHistory } from '../../sessions/surfaceHistory.js';
import { inheritSurfaceEdits } from '../../sessions/surfaceEdits.js';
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

const home = fs.mkdtempSync(path.join(os.tmpdir(), 'piframe-surface-edit-'));
const previousHome = process.env.PI_FRAME_HOME;
process.env.PI_FRAME_HOME = home;
test.after(() => {
  if (previousHome === undefined) delete process.env.PI_FRAME_HOME;
  else process.env.PI_FRAME_HOME = previousHome;
  fs.rmSync(home, { recursive: true, force: true, maxRetries: 5, retryDelay: 100 });
});

function native(text: string, surfaceId = 'plan') {
  return {
    schemaVersion: 1,
    title: 'Plan',
    alternative: `Plan: ${text}`,
    message: {
      version: '1.0',
      createSurface: { surfaceId, catalogId: 'piframe:1', components: [{ id: 'root', component: 'Text', text }] }
    }
  };
}

function visual(source: string) {
  return {
    schemaVersion: 1,
    title: 'Orbit',
    alternative: 'A planet.',
    visual: { surfaceId: 'orbit', kind: 'canvas', source, data: { period: 4 } }
  };
}

/** One answer that published one revision, as the transcript holds it. */
function published(id: string, definition: object, revision = 1, name = 'ui_render') {
  const call = `call-${id}`;
  return [
    { id: `u-${id}`, role: 'user', content: `Ask ${id}` },
    { id: `a-${id}`, role: 'assistant', content: [{ type: 'toolCall', id: call, name, arguments: {} }] },
    {
      id: `r-${id}`,
      role: 'toolResult',
      toolName: name,
      toolCallId: call,
      content: [{ type: 'text', text: 'ok' }],
      details: { revision, definition }
    }
  ];
}

const history = [...published('1', native('first'))];

let counter = 0;
function fixture(entries: Array<Record<string, unknown>>, id = `s_edit_${++counter}`) {
  const session = new Session({ id, cwd: home });
  session.restoreTranscript(structuredClone(entries));
  const dispatcher = new Dispatcher(
    fakeRegistry({
      getSession: (wanted: string) => (wanted === session.id ? session : undefined),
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
    const commandId = `cmd_${n}`;
    await dispatcher.handle(conn, commandEnvelope(type, payload, { id: `m${n}`, commandId, sessionId: session.id }));
    const answers = sent.filter(
      (message) => at(message, 'commandId') === commandId || at(message, 'payload', 'commandId') === commandId
    );
    const error = answers.find((message) => message.kind === 'error');
    // A refusal is an error message followed by the result: both, for the assertions.
    return { ...answers.find((message) => message.kind === 'result'), error: at(error, 'payload') };
  };
  const save = (definition: object, baseRevision: number, surfaceId = 'plan', isRemote = false) =>
    run('session.saveSurface', { surfaceId, baseRevision, definition }, isRemote);
  const list = async () => at(await run('session.listSurfaces'), 'payload', 'data', 'surfaces') as Listed[];
  return { session, run, save, list };
}

type Listed = {
  surfaceId: string;
  revisions: Array<{ revision: number; entryId: string; toolCallId: string; editedByUser?: boolean }>;
};
const revisionsOf = (surfaces: Listed[]) => surfaces[0]!.revisions.map((r) => [r.revision, r.editedByUser ?? false]);
const state = (result: unknown) => at(result, 'payload', 'state');

test('a saved edit is the next revision: listed, readable, in the snapshot and announced', async () => {
  const { session, save, list, run } = fixture(history);
  const events: unknown[] = [];
  const append = session.journal.append.bind(session.journal);
  session.journal.append = (event) => {
    events.push(event);
    return append(event);
  };
  const result = await save(native('mine'), 1);
  assert.equal(state(result), 'completed');
  assert.equal(at(result, 'payload', 'data', 'revision'), 2);
  const toolCallId = at(result, 'payload', 'data', 'toolCallId') as string;
  assert.deepEqual(revisionsOf(await list()), [
    [1, false],
    [2, true]
  ]);
  const read = await run('session.getSurface', { toolCallId, revision: 2 });
  assert.deepEqual(at(read, 'payload', 'data', 'definition'), native('mine'));
  const summary = {
    surfaceId: 'plan',
    revision: 2,
    toolCallId,
    entryId: 'r-1',
    title: 'Plan',
    alternative: 'Plan: mine',
    custom: false
  };
  assert.deepEqual(events, [{ type: 'surface.edited', payload: summary }]);
  assert.deepEqual(session.getSnapshot().surfaceEdits, [summary]);
  // Nothing is added to the transcript as if Pi had written it, and the answer keeps its own revision.
  assert.equal(session.entries.length, 3);
  assert.deepEqual(at(session.entries[1], 'content', '0', 'arguments'), native('first'));
  await session.close();
});

test('the edit is still there for a daemon that restarts, and goes with the session', async () => {
  const before = fixture(history);
  await before.save(native('mine'), 1);
  await before.session.close();
  const after = fixture(history, before.session.id);
  assert.deepEqual(revisionsOf(await after.list()), [
    [1, false],
    [2, true]
  ]);
  deleteSurfaceHistory(after.session.id);
  assert.deepEqual(revisionsOf(await after.list()), [[1, false]]);
  await after.session.close();
});

test('a newer revision makes a save a conflict, whether Pi or another client made it', async () => {
  const pi = fixture([...history, ...published('2', native('from Pi'), 2, 'ui_update')]);
  const late = await pi.save(native('mine'), 1);
  assert.equal(state(late), 'rejected');
  assert.deepEqual(at(late, 'error', 'details', 'surfaceConflict'), { latestRevision: 2 });
  // The reader chooses to save over what Pi made.
  assert.equal(at(await pi.save(native('mine'), 2), 'payload', 'data', 'revision'), 3);

  const two = fixture(history);
  const [first, second] = await Promise.all([two.save(native('one'), 1), two.save(native('two'), 1)]);
  assert.deepEqual([state(first), state(second)].sort(), ['completed', 'rejected']);
  assert.deepEqual(revisionsOf(await two.list()), [
    [1, false],
    [2, true]
  ]);
  await pi.session.close();
  await two.session.close();
});

test('a repeat of a save that got no answer returns the revision it made', async () => {
  const { session, save, list } = fixture(history);
  const first = await save(native('mine'), 1);
  const again = await save(native('mine'), 1);
  assert.equal(state(again), 'completed');
  assert.equal(at(again, 'payload', 'data', 'toolCallId'), at(first, 'payload', 'data', 'toolCallId'));
  assert.equal((await list())[0]!.revisions.length, 2);
  await session.close();
});

test('a custom visual is saved with its edited program', async () => {
  const { session, save, run } = fixture(published('v', visual('one()'), 1, 'ui_visualize'));
  const result = await save(visual('two()'), 1, 'orbit');
  assert.equal(at(result, 'payload', 'data', 'revision'), 2);
  const toolCallId = at(result, 'payload', 'data', 'toolCallId') as string;
  const read = await run('session.getSurface', { toolCallId, revision: 2 });
  assert.equal(at(read, 'payload', 'data', 'toolName'), 'ui_visualize');
  assert.equal(at(read, 'payload', 'data', 'definition', 'visual', 'source'), 'two()');
  await session.close();
});

test('a read-only session and a view-only device may check a definition but not save it', async () => {
  const { session, save, run, list } = fixture(history);
  const viewOnly = await save(native('mine'), 1, 'plan', true);
  assert.equal(state(viewOnly), 'rejected');
  assert.equal(at(viewOnly, 'error', 'code'), 'REMOTE_FORBIDDEN');
  const checked = await run('surface.validate', { definition: native('mine') }, true);
  assert.deepEqual(at(checked, 'payload', 'data'), { error: null });
  session.readOnly = true;
  assert.equal(state(await save(native('mine'), 1)), 'rejected');
  assert.equal((await list())[0]!.revisions.length, 1);
  await session.close();
});

test('a save waits for Pi to finish', async () => {
  const { session, save } = fixture(history);
  session.emitCustomEvent('run.started', {});
  const busy = await save(native('mine'), 1);
  assert.equal(state(busy), 'rejected');
  assert.match(String(at(busy, 'error', 'message')), /Pi is working/);
  await session.close();
});

test('refuses definitions sent straight to the daemon that no published revision could hold', async () => {
  const { session, save, run, list } = fixture(history);
  const big = 'x'.repeat(2 * 1024 * 1024 + 1);
  const cycle = native('mine');
  cycle.message.createSurface.components = [{ id: 'root', component: 'Column', children: ['root'] }] as never;
  const hostile: Array<[object | string, RegExp]> = [
    [{}, /definition/],
    ['text', /malformed|definition/],
    [{ ...native('mine'), extra: true }, /extra fields: extra/],
    [{ ...native('mine'), schemaVersion: 2 }, /schemaVersion/],
    [cycle, /Cycle/],
    [{ ...native(big), alternative: 'big' }, /2 MiB|components\[0\]\.text/],
    [native('mine', 'another'), /surfaceId/],
    [visual('a()'), /surfaceId/],
    [{ ...visual('a()'), visual: { ...visual('a()').visual, surfaceId: 'plan' } }, /native/]
  ];
  for (const [definition, reason] of hostile) {
    const result = await save(definition as object, 1);
    assert.equal(state(result), 'rejected', String(reason));
    assert.match(String(at(result, 'error', 'message')), reason);
  }
  assert.equal(state(await save(native('mine', 'missing'), 1, 'missing')), 'rejected');
  assert.equal((await list())[0]!.revisions.length, 1);
  // The same rules, with the place and the problem named, for a preview.
  const invalid = await run('surface.validate', { definition: native('') });
  assert.match(String(at(invalid, 'payload', 'data', 'error')), /components\[0\]\.text/);
  const source = await run('surface.validate', { definition: visual('a\u0000') });
  assert.match(String(at(source, 'payload', 'data', 'error')), /visual\.source/);
  await session.close();
});

test('a fork holds a saved edit only when it was saved before its branch point', async () => {
  const parent = fixture(history);
  await parent.save(native('mine'), 1);
  const later = [...history, ...published('2', native('from Pi', 'other'))];
  // Saved after the first answer: a fork that ends there holds it, one that ends before it does not.
  const withIt = `s_fork_${++counter}`;
  inheritSurfaceHistory(parent.session.id, withIt, structuredClone(later));
  inheritSurfaceEdits(parent.session.id, withIt, structuredClone(later));
  const without = `s_fork_${++counter}`;
  inheritSurfaceHistory(parent.session.id, without, structuredClone(history.slice(0, 2)));
  inheritSurfaceEdits(parent.session.id, without, structuredClone(history.slice(0, 2)));
  deleteSurfaceHistory(parent.session.id);
  const kept = fixture(later, withIt);
  assert.equal((await kept.list()).find((s) => s.surfaceId === 'plan')!.revisions.length, 2);
  const early = fixture(history.slice(0, 2), without);
  assert.deepEqual(await early.list(), []);
  // Another branch does not show it either.
  const other = fixture(published('9', native('elsewhere')), withIt);
  assert.equal((await other.list())[0]!.revisions.length, 1);
  await Promise.all([parent, kept, early, other].map((f) => f.session.close()));
});

test('a form of a saved edit can be submitted', async () => {
  const form = {
    ...native('x'),
    message: {
      version: '1.0',
      createSurface: {
        surfaceId: 'plan',
        catalogId: 'piframe:1',
        components: [{ id: 'root', component: 'Checkbox', label: 'Yes', value: false, disabled: false }]
      }
    }
  };
  const { session, save } = fixture(history);
  const toolCallId = at(await save(form, 1), 'payload', 'data', 'toolCallId') as string;
  const { assertSurfaceSubmission } = await import('../../sessions/surfaceSubmission.js');
  const { withSurfaceEdits } = await import('../../sessions/surfaceEdits.js');
  const data = { surfaceId: 'plan', revision: 2, toolCallId, values: { root: true } };
  const payload = { text: `Send\nPiFrame data: ${JSON.stringify(data)}`, surface: { ...data, submissionId: 'a' } };
  assert.doesNotThrow(() =>
    assertSurfaceSubmission({ readOnly: false, entries: withSurfaceEdits(session.id, session.entries) }, payload)
  );
  await session.close();
});
