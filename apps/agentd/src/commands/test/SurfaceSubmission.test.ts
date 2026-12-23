// A form submission is an ordinary prompt with structured values beside its readable text. The daemon checks the
// values against the surface it recorded, and the usual remote and read-only rules still apply (#319).
import test from 'node:test';
import * as assert from 'node:assert/strict';
import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';
import type { PcpCommandType } from '@piframe/pcp-ts';
import { Dispatcher } from '../Dispatcher.js';
import { deferLargeVisuals, inlineVisualBytes } from '../../server/deferredSurfaces.js';
import {
  deleteSurfaceHistory,
  inheritSurfaceHistory,
  restoreSurfaces,
  surfaceDirectory
} from '../../sessions/surfaceHistory.js';
import { keptSubmissions } from '../../sessions/surfaceSubmissions.js';
import {
  at,
  commandEnvelope,
  fakeConnection,
  fakeConnectionManager,
  fakeIndex,
  fakePiPackages,
  fakeRegistry,
  fakeRemoteManager,
  fakeSession,
  fakeWorker,
  parseSent,
  type SentMessage
} from './fakes.js';

// The daemon records accepted submissions under its data directory.
const home = fs.mkdtempSync(path.join(os.tmpdir(), 'surface-submission-'));
const previousHome = process.env.PI_FRAME_HOME;
process.env.PI_FRAME_HOME = home;
test.after(() => {
  if (previousHome === undefined) delete process.env.PI_FRAME_HOME;
  else process.env.PI_FRAME_HOME = previousHome;
  fs.rmSync(home, { recursive: true, force: true });
});
let sessions = 0;

const definition = {
  schemaVersion: 1,
  title: 'Release plan',
  alternative: 'Choose a rollout.',
  message: {
    version: '1.0',
    createSurface: {
      surfaceId: 'release',
      catalogId: 'piframe:1',
      components: [
        {
          id: 'root',
          component: 'Column',
          children: ['name', 'dry', 'region', 'zones', 'size', 'day', 'locked', 'todo']
        },
        {
          id: 'name',
          component: 'TextField',
          label: 'Name',
          value: '',
          required: true,
          maxLength: 8,
          disabled: false
        },
        { id: 'dry', component: 'Checkbox', label: 'Dry run', value: false, disabled: false },
        {
          id: 'region',
          component: 'Select',
          label: 'Region',
          value: 'eu',
          options: [{ label: 'Europe', value: 'eu' }],
          disabled: false
        },
        {
          id: 'zones',
          component: 'MultiSelect',
          label: 'Zones',
          value: [],
          options: [
            { label: 'A', value: 'a' },
            { label: 'B', value: 'b' }
          ],
          disabled: false
        },
        { id: 'size', component: 'Slider', label: 'Size', min: 1, max: 5, value: 2, disabled: false },
        { id: 'day', component: 'DatePicker', label: 'Day', value: '2026-01-31', disabled: false },
        { id: 'locked', component: 'Switch', label: 'Locked', value: false, disabled: true },
        {
          id: 'todo',
          component: 'Checklist',
          label: 'Follow-up work',
          value: [],
          options: [
            { label: 'Add a test', value: 'test' },
            { label: 'Document it', value: 'docs' }
          ],
          disabled: false
        }
      ]
    }
  }
};

const values = { name: 'Canary', dry: true, region: 'eu', zones: ['b'], size: 3, day: '2026-02-01', todo: ['docs'] };
const surface = { submissionId: 'sub_1', surfaceId: 'release', revision: 1, toolCallId: 'call', values };

function message(fields: Record<string, unknown> = {}, heading = 'Form submission from the view "Release plan".') {
  const { surfaceId, revision, toolCallId, values: sent } = { ...surface, ...fields };
  return `${heading}\n\nPiFrame data: ${JSON.stringify({ surfaceId, revision, toolCallId, values: sent })}`;
}

function call(id: string, revision: number, args: unknown = definition) {
  return {
    id: `a${revision}`,
    role: 'assistant',
    content: [{ type: 'toolCall', id, name: 'ui_render', arguments: args, surfaceRevision: revision }]
  };
}

function fixture({
  readOnly = false,
  deviceMode = 'control',
  id = `s_form_${++sessions}`,
  entries = [call('call', 1)],
  pi = async () => ({ disposition: 'sent' })
}: {
  readOnly?: boolean;
  deviceMode?: 'view' | 'control';
  id?: string;
  entries?: Record<string, unknown>[];
  pi?: () => Promise<Record<string, unknown>>;
} = {}) {
  const sent: unknown[] = [];
  const session = fakeSession({
    id,
    readOnly,
    isStreaming: false,
    isCompacting: false,
    queue: { steering: [] as string[], followUp: [] as string[] },
    emitCustomEvent: (type) => ({
      protocol: 1,
      kind: 'event',
      id: 'e',
      ts: 0,
      sessionId: id,
      seq: 1,
      type,
      payload: {}
    }),
    entries
  });
  const registry = fakeRegistry({
    getSession: () => session,
    getIndex: () => fakeIndex(),
    getPiExecutablePath: () => 'node',
    ensureWorkerForSession: async () =>
      fakeWorker({
        send: async (command) => {
          sent.push(command.arguments);
          return { type: 'response', command: command.command, success: true, data: await pi() };
        }
      })
  });
  const dispatcher = new Dispatcher(
    registry,
    fakeConnectionManager({ broadcast() {}, broadcastLocal() {} }),
    fakePiPackages({}),
    fakeRemoteManager({ on() {}, getAuthManager: () => ({ getDevice: () => ({ mode: deviceMode }) }) })
  );
  const results: SentMessage[] = [];
  const conn = fakeConnection({ id: 'c1', deviceId: 'd1', send: (raw) => results.push(parseSent(raw)) > 0 });
  let counter = 0;
  const command = async (type: PcpCommandType, payload: Record<string, unknown>, isRemote = false) => {
    conn.isRemote = isRemote;
    counter += 1;
    const commandId = `c${counter}`;
    await dispatcher.handle(
      conn,
      commandEnvelope(type, payload, { id: `m${counter}`, commandId, sessionId: session.id })
    );
    const own = results.filter((result) => result.commandId === commandId);
    errors.push(...own.filter((result) => result.kind === 'error'));
    return own.find((result) => result.kind === 'result');
  };
  const errors: SentMessage[] = [];
  const prompt = async (payload: Record<string, unknown>, isRemote = false) => {
    const result = await command('agent.prompt', payload, isRemote);
    // The details travel in the error envelope sent before the result.
    const error = errors.find((sent) => sent.commandId === result?.commandId);
    return (
      result && { ...result, payload: { ...(result.payload as object), details: at(error, 'payload', 'details') } }
    );
  };
  return { prompt, command, sent, session, errors };
}

test('a valid submission reaches Pi as exactly the text shown, without the side fields', async () => {
  const { prompt, sent, session } = fixture();

  const idle = await prompt({ text: message(), surface });
  assert.equal(at(idle, 'payload', 'state'), 'completed');
  session.isStreaming = true;
  const again = (submissionId: string, knownSubmissions: number) => ({ ...surface, submissionId, knownSubmissions });
  await prompt({ text: message(), surface: again('sub_2', 1), streamingBehavior: 'followUp' });
  await prompt({ text: message(), surface: again('sub_3', 2), streamingBehavior: 'steer' });

  assert.deepEqual(sent, [
    { message: message(), images: undefined },
    { message: message(), images: undefined, streamingBehavior: 'followUp' },
    { message: message(), images: undefined, streamingBehavior: 'steer' }
  ]);
});

test('the daemon refuses values its recorded surface cannot hold', async () => {
  const { prompt, sent } = fixture();
  const refused: Record<string, unknown>[] = [
    { surfaceId: 'other' },
    { revision: 2 },
    { toolCallId: 'unknown' },
    { values: { ...values, name: '' } },
    { values: { ...values, name: 'far too long' } },
    { values: { ...values, dry: 'yes' } },
    { values: { ...values, region: 'mars' } },
    { values: { ...values, zones: ['a', 'a'] } },
    { values: { ...values, todo: ['gone'] } },
    { values: { ...values, todo: ['docs', 'docs'] } },
    { values: { ...values, todo: 'docs' } },
    { values: { ...values, size: 9 } },
    { values: { ...values, day: '2026-02-31' } },
    { values: { ...values, locked: true } },
    { values: { ...values, extra: 'x' } },
    { values: { dry: true } }
  ];
  for (const fields of refused) {
    const result = await prompt({ text: message(fields), surface: { ...surface, ...fields } });
    assert.equal(at(result, 'payload', 'state'), 'rejected', JSON.stringify(fields));
  }
  assert.deepEqual(sent, []);
});

test('the daemon bounds the submission and matches it to the text', async () => {
  const { prompt, sent } = fixture();
  const refused: Record<string, unknown>[] = [
    { text: message({ values: { ...values, size: 4 } }), surface },
    { text: 'Deploy now', surface },
    { text: `/reload\n${message()}`, surface },
    { text: message({}, 'x'.repeat(200_000)), surface },
    { text: message(), surface: { ...surface, submissionId: '' } },
    { text: message(), surface: { ...surface, approved: true } },
    { text: message(), surface: 'release' },
    { text: message(), surface, images: [{ type: 'image', data: 'AA==' }] }
  ];
  for (const payload of refused) {
    const result = await prompt(payload);
    assert.equal(at(result, 'payload', 'state'), 'rejected', JSON.stringify(payload).slice(0, 200));
  }
  assert.deepEqual(sent, []);
});

test('a view-only device and a read-only session cannot submit', async () => {
  const viewer = fixture({ deviceMode: 'view' });
  const forbidden = await viewer.prompt({ text: message(), surface }, true);
  assert.equal(at(forbidden, 'payload', 'state'), 'rejected');
  assert.match(String(at(forbidden, 'payload', 'error')), /view. mode/);

  const readOnly = fixture({ readOnly: true });
  const refused = await readOnly.prompt({ text: message(), surface });
  assert.equal(at(refused, 'payload', 'state'), 'rejected');
  assert.deepEqual([...viewer.sent, ...readOnly.sent], []);
});

const state = (result: unknown) => at(result, 'payload', 'state');
const reason = (result: unknown) => String(at(result, 'payload', 'error'));

test('a repeated submission reaches Pi once and gets the first answer, even where it could not be sent now', async () => {
  const { prompt, sent, session } = fixture();

  const first = await prompt({ text: message(), surface });
  const retry = await prompt({ text: message(), surface });
  session.isStreaming = true;
  session.readOnly = true;
  const late = await prompt({ text: message(), surface });

  assert.equal(sent.length, 1);
  for (const result of [first, retry, late]) {
    assert.equal(state(result), 'completed');
    assert.deepEqual(at(result, 'payload', 'data'), { disposition: 'sent' });
  }
});

const conflictOf = (error: unknown) => at(error, 'payload', 'details', 'surfaceConflict');

test('concurrent repeats share one delivery, and an ID cannot be reused for other content', async () => {
  let release!: () => void;
  const held = new Promise<void>((resolve) => (release = resolve));
  const { prompt, sent } = fixture({
    pi: async () => {
      await held;
      return { disposition: 'sent' };
    }
  });

  const both = Promise.all([prompt({ text: message(), surface }), prompt({ text: message(), surface })]);
  const other = { ...surface, values: { ...values, size: 4 } };
  const reused = await prompt({ text: message({ values: other.values }), surface: other });
  release();

  assert.deepEqual((await both).map(state), ['completed', 'completed']);
  assert.equal(state(reused), 'rejected');
  assert.match(reason(reused), /used for other content/);
  assert.equal(sent.length, 1);
});

test('two clients submitting one form revision at once: one is sent, the other is told', async () => {
  const { prompt, sent, errors } = fixture();

  const [first, second] = await Promise.all([
    prompt({ text: message(), surface }),
    prompt({ text: message(), surface: { ...surface, submissionId: 'sub_2' } })
  ]);

  assert.equal(state(first), 'completed');
  assert.equal(state(second), 'rejected');
  assert.match(reason(second), /already submitted/);
  assert.deepEqual(conflictOf(errors.at(-1)), { submissions: 1, latestRevision: 1 });
  const onPurpose = await prompt({
    text: message(),
    surface: { ...surface, submissionId: 'sub_3', knownSubmissions: 1 }
  });
  assert.equal(state(onPurpose), 'completed');
  assert.equal(sent.length, 2);
});

test('a submission found only in the history is a conflict too, as in a fork or an older record', async () => {
  const { prompt, sent } = fixture({
    entries: [call('call', 1), { id: 'u1', role: 'user', content: [{ type: 'text', text: message() }] }]
  });

  const stale = await prompt({ text: message(), surface });
  assert.equal(state(stale), 'rejected');
  assert.match(reason(stale), /already submitted/);
  assert.equal(sent.length, 0);
});

test('a client that has not seen a newer revision is refused until it says it has', async () => {
  const { prompt, sent, errors } = fixture({ entries: [call('call', 1), call('call_2', 2)] });

  const stale = await prompt({ text: message(), surface });
  assert.equal(state(stale), 'rejected');
  assert.match(reason(stale), /newer version/);
  assert.deepEqual(conflictOf(errors.at(-1)), { submissions: 0, latestRevision: 2 });

  const older = await prompt({ text: message(), surface: { ...surface, knownRevision: 2 } });
  assert.equal(state(older), 'completed');
  assert.equal(sent.length, 1);
});

test('nothing is recorded when Pi refuses, so the same submission can be sent again', async () => {
  let refuse = true;
  const { prompt, sent } = fixture({
    pi: async () => {
      if (refuse) throw Object.assign(new Error('No API key'), { refusedByPi: true });
      return {};
    }
  });

  assert.equal(state(await prompt({ text: message(), surface })), 'failed');
  refuse = false;
  assert.equal(state(await prompt({ text: message(), surface })), 'completed');
  assert.equal(sent.length, 2);
});

test('after a restart an unconfirmed submission is not sent again unless the history shows nothing and the user insists', async () => {
  const lost = fixture({
    pi: async () => {
      throw new Error('worker exited');
    }
  });
  assert.equal(state(await lost.prompt({ text: message(), surface })), 'failed');

  // A new daemon on the same data directory, and Pi recorded no message.
  const unseen = fixture({ id: lost.session.id });
  const retry = await unseen.prompt({ text: message(), surface });
  assert.equal(state(retry), 'rejected');
  assert.match(reason(retry), /may or may not have arrived/);
  assert.equal(unseen.sent.length, 0);
  const insisted = await unseen.prompt({
    text: message(),
    surface: { ...surface, submissionId: 'sub_2', knownSubmissions: 1 }
  });
  assert.equal(state(insisted), 'completed');
  assert.equal(unseen.sent.length, 1);
});

test('after a restart the history confirms a submission that reached Pi', async () => {
  const lost = fixture({
    pi: async () => {
      throw new Error('worker exited');
    }
  });
  await lost.prompt({ text: message(), surface });

  const restarted = fixture({
    id: lost.session.id,
    entries: [call('call', 1), { id: 'u1', role: 'user', content: message() }]
  });
  assert.equal(state(await restarted.prompt({ text: message(), surface })), 'completed');
  assert.equal(restarted.sent.length, 0);
});

test('records stay bounded and go with the session', async () => {
  const { prompt, session } = fixture();
  for (let index = 0; index <= keptSubmissions; index += 1)
    await prompt({
      text: message(),
      surface: { ...surface, submissionId: `many_${index}`, knownSubmissions: index }
    });
  const file = path.join(surfaceDirectory(session.id), 'submissions.json');
  assert.equal(JSON.parse(fs.readFileSync(file, 'utf8')).length, keptSubmissions);

  deleteSurfaceHistory(session.id);
  assert.equal(fs.existsSync(file), false);
});

test('a queued submission the user takes back can be sent again', async () => {
  let queue: () => void = () => {};
  const { prompt, sent, command, session } = fixture({
    pi: async () => {
      queue();
      return {};
    }
  });
  session.isStreaming = true;
  await prompt({ text: message(), surface, streamingBehavior: 'followUp' });
  session.queue = { steering: [], followUp: [message()] };
  // Pi reports the emptied queue before it answers clear_queue.
  queue = () => (session.queue = { steering: [], followUp: [] });

  await command('agent.clearQueue', {});
  queue = () => {};
  const again = await prompt({ text: message(), surface, streamingBehavior: 'followUp' });

  assert.equal(state(again), 'completed');
  assert.equal(sent.filter((args) => args !== undefined).length, 2);
});

test('a fork takes what was sent from its own history, not the parent records', async () => {
  const parent = fixture();
  await parent.prompt({ text: message(), surface });
  const entries = [call('call', 1), { id: 'u1', role: 'user', content: message() }];
  const id = `${parent.session.id}_fork`;
  inheritSurfaceHistory(parent.session.id, id, entries);

  const fork = fixture({ id, entries });
  const repeated = await fork.prompt({ text: message(), surface });
  assert.equal(state(repeated), 'rejected');
  assert.match(reason(repeated), /already submitted/);

  // A fork from before the message has sent nothing.
  const earlier = fixture({ id: `${id}_earlier` });
  assert.equal(state(await earlier.prompt({ text: message(), surface })), 'completed');
});

const visual = {
  schemaVersion: 1,
  title: 'Queue',
  alternative: 'A queue fills up.',
  visual: { surfaceId: 'queue', kind: 'canvas', source: 'postMessage({type: "ready"});', data: {} }
};

function visualCall(id: string, revision: number) {
  const block = { type: 'toolCall', id, name: 'ui_visualize', arguments: visual, surfaceRevision: revision };
  return { id: `v${revision}`, role: 'assistant', content: [block] };
}

const proposed = { submissionId: 'sub_v', surfaceId: 'queue', revision: 1, toolCallId: 'seen' };

function proposalPayload(sent: Record<string, unknown>, more: Record<string, unknown> = {}) {
  const fields = { surfaceId: 'queue', revision: 1, toolCallId: 'seen', values: sent };
  return {
    text: `Action proposed by the custom visual "Queue".\n\nPiFrame data: ${JSON.stringify(fields)}`,
    surface: { ...proposed, values: sent, ...more }
  };
}

test("a custom visual's proposal is sent with bounded structured values only", async () => {
  const { prompt, sent } = fixture({ entries: [visualCall('seen', 1)] });
  for (const bad of [
    { nested: { a: 1 } },
    { list: [1] },
    { none: null },
    { 'bad key': 1 },
    { long: 'a'.repeat(501) },
    { huge: 1e300 },
    Object.fromEntries(Array.from({ length: 17 }, (_, index) => [`k${index}`, index])),
    Object.fromEntries(Array.from({ length: 16 }, (_, index) => [`k${index}`, 'x'.repeat(200)]))
  ]) {
    const result = await prompt(proposalPayload(bad));
    assert.equal(at(result, 'payload', 'state'), 'rejected', JSON.stringify(bad).slice(0, 100));
  }
  assert.deepEqual(sent, []);

  const payload = proposalPayload({ workers: 4, ratio: 0.5, drain: true, zone: 'eu', queues: ['a'] });
  assert.equal(at(await prompt(payload), 'payload', 'state'), 'completed');
  assert.deepEqual(sent, [{ message: payload.text, images: undefined }]);
});

test("a newer revision of a visual is a conflict for an older one's proposal", async () => {
  const { prompt, sent } = fixture({ entries: [visualCall('seen', 1), visualCall('next', 2)] });
  const refused = await prompt(proposalPayload({}));
  assert.equal(at(refused, 'payload', 'details', 'surfaceConflict', 'latestRevision'), 2);
  assert.deepEqual(sent, []);
  const known = await prompt(proposalPayload({}, { knownRevision: 2 }));
  assert.equal(at(known, 'payload', 'state'), 'completed');
});

test('a visual of another schema version accepts no submission', async () => {
  const block = visualCall('seen', 1);
  // What readSurface keeps of it: the program as text, under its own version.
  block.content[0]!.arguments = { ...visual, schemaVersion: 2, visual: { surfaceId: 'queue', source: 'x' } } as never;
  const { prompt, sent } = fixture({ entries: [block] });
  assert.equal(at(await prompt(proposalPayload({})), 'payload', 'state'), 'rejected');
  assert.deepEqual(sent, []);
});

/** Pi's record of a call that published [definition] as [revision], restored as a session restores it. */
function published(sessionId: string, name: string, id: string, revision: number, args: object, definition: object) {
  const entries: Record<string, unknown>[] = [
    { id: `a-${id}`, role: 'assistant', content: [{ type: 'toolCall', id, name, arguments: args }] },
    { id: `r-${id}`, role: 'toolResult', toolCallId: id, toolName: name, details: { revision, definition } }
  ];
  restoreSurfaces(sessionId, entries);
  return entries;
}

test('a visual revised by ui_update is a newer revision for a proposal from the older one', async () => {
  const id = 's_revised';
  const source = 'postMessage({type: "ready"}); // again';
  const revised = { ...visual, visual: { ...visual.visual, source } };
  const edits = { surfaceId: 'queue', edits: [{ oldText: 'x', newText: 'y' }] };
  const { prompt, sent } = fixture({
    id,
    entries: [
      ...published(id, 'ui_visualize', 'seen', 1, visual, visual),
      ...published(id, 'ui_update', 'next', 2, edits, revised)
    ]
  });
  const refused = await prompt(proposalPayload({}));
  assert.equal(at(refused, 'payload', 'details', 'surfaceConflict', 'latestRevision'), 2);
  assert.deepEqual(sent, []);
});

test('a proposal from a large visual, sent to clients by name only, is accepted', async () => {
  const id = 's_large';
  const large = { ...visual, visual: { ...visual.visual, data: { rows: 'r'.repeat(inlineVisualBytes) } } };
  const entries = published(id, 'ui_visualize', 'seen', 1, large, large);
  assert.match(JSON.stringify(entries, deferLargeVisuals), /"deferred":true/);
  const { prompt, sent } = fixture({ id, entries });
  assert.equal(at(await prompt(proposalPayload({ workers: 2 })), 'payload', 'state'), 'completed');
  assert.equal(sent.length, 1);
});
