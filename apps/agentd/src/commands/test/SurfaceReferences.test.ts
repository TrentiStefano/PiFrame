// A message may carry references to published views, or to what the reader selected in them. The last line holds them
// and the daemon checks each against the revision it recorded on this session's branch (#335).
import test from 'node:test';
import * as assert from 'node:assert/strict';
import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';
import type { PcpCommandType } from '@piframe/pcp-ts';
import { saveSurfaceEdit } from '../../sessions/surfaceEdits.js';
import { Dispatcher } from '../Dispatcher.js';
import {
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

const home = fs.mkdtempSync(path.join(os.tmpdir(), 'surface-references-'));
const previousHome = process.env.PI_FRAME_HOME;
process.env.PI_FRAME_HOME = home;
test.after(() => {
  if (previousHome === undefined) delete process.env.PI_FRAME_HOME;
  else process.env.PI_FRAME_HOME = previousHome;
  fs.rmSync(home, { recursive: true, force: true, maxRetries: 3, retryDelay: 100 });
});
let sessions = 0;

const definition = {
  schemaVersion: 1,
  title: 'Latency report',
  alternative: 'Latency by service.',
  message: {
    version: '1.0',
    createSurface: {
      surfaceId: 'latency',
      catalogId: 'piframe:1',
      components: [
        { id: 'root', component: 'Column', children: ['table', 'bars', 'pie', 'dots', 'flow', 'tree', 'diff'] },
        {
          id: 'table',
          component: 'Table',
          columns: [
            { label: 'Service', kind: 'text', total: false },
            { label: 'ms', kind: 'number', total: false }
          ],
          rows: [
            { id: 'r1', cells: ['api', 120] },
            { id: 'r2', cells: ['db', null] }
          ]
        },
        {
          id: 'bars',
          component: 'Chart',
          kind: 'bar',
          stacked: false,
          label: 'Requests',
          xLabel: '',
          yLabel: '',
          categories: ['Mon', 'Tue'],
          series: [{ label: 'ok', values: [4, 9] }]
        },
        { id: 'pie', component: 'PieChart', kind: 'pie', label: 'Share', slices: [{ label: 'read', value: 3 }] },
        {
          id: 'dots',
          component: 'ScatterChart',
          label: 'Size',
          xLabel: '',
          yLabel: '',
          series: [{ label: 'jobs', points: [{ x: 1, y: 2 }] }]
        },
        {
          id: 'flow',
          component: 'Flowchart',
          label: 'Flow',
          summary: 'Flow.',
          direction: 'TB',
          nodes: [{ id: 'queue', label: 'Queue', detail: '', shape: 'box' }],
          edges: [],
          groups: []
        },
        { id: 'tree', component: 'FileTree', label: 'Files', files: [{ path: 'src/a.ts', status: 'modified' }] },
        { id: 'diff', component: 'Diff', path: 'src/a.ts', diff: '@@ -1 +1 @@\n-a\n+b\n', truncated: false }
      ]
    }
  }
};

const visual = {
  schemaVersion: 1,
  title: 'Orbit',
  alternative: 'A planet.',
  visual: { surfaceId: 'orbit', kind: 'canvas', source: 'draw()', data: {} }
};

function published(id: string, revision: number, args: unknown = definition, name = 'ui_render') {
  return [
    {
      id: `a_${id}`,
      role: 'assistant',
      content: [{ type: 'toolCall', id, name, arguments: args, surfaceRevision: revision }]
    },
    { id: `t_${id}`, role: 'toolResult', toolName: name, toolCallId: id, content: 'ok' }
  ];
}

const reference = {
  surfaceId: 'latency',
  revision: 1,
  toolCallId: 'call',
  title: 'Latency report',
  type: 'native'
};
const selection = [
  { component: 'table', rows: [{ id: 'r2', cells: ['db', null] }] },
  { component: 'bars', points: [{ series: 'ok', at: 'Tue', value: 9 }] },
  { component: 'pie', points: [{ series: null, at: 'read', value: 3 }] },
  { component: 'dots', points: [{ series: 'jobs', at: 1, value: 2 }] },
  { component: 'flow', nodes: [{ id: 'queue', label: 'Queue' }] },
  { component: 'tree', files: [{ path: 'src/a.ts', status: 'modified' }] },
  { component: 'diff', hunks: [{ header: '@@ -1 +1 @@', lines: ['-a', '+b'] }] }
];

function message(references: unknown[], question = 'Why is it slow?') {
  return `${question}\n\nquoted\n\nPiFrame references: ${JSON.stringify({ lines: 1, references })}`;
}

function fixture({
  readOnly = false,
  deviceMode = 'control',
  entries = [...published('call', 1), ...published('orbit', 1, visual, 'ui_visualize')],
  pi = async () => ({ disposition: 'sent' })
}: {
  readOnly?: boolean;
  deviceMode?: 'view' | 'control';
  entries?: Record<string, unknown>[];
  pi?: () => Promise<Record<string, unknown>>;
} = {}) {
  const sent: { command: string; message: unknown }[] = [];
  const id = `s_ref_${++sessions}`;
  const session = fakeSession({
    id,
    readOnly,
    isStreaming: false,
    isCompacting: false,
    queue: { steering: [] as string[], followUp: [] as string[] },
    entries
  });
  const registry = fakeRegistry({
    getSession: () => session,
    getIndex: () => fakeIndex(),
    getPiExecutablePath: () => 'node',
    ensureWorkerForSession: async () =>
      fakeWorker({
        send: async (command) => {
          sent.push({ command: command.command, message: command.arguments?.message });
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
  const send = async (type: PcpCommandType, payload: Record<string, unknown>, isRemote = false) => {
    conn.isRemote = isRemote;
    const commandId = `c${++counter}`;
    await dispatcher.handle(
      conn,
      commandEnvelope(type, payload, { id: `m${counter}`, commandId, sessionId: session.id })
    );
    const result = results.find((sent) => sent.commandId === commandId && sent.kind === 'result');
    return JSON.stringify(result?.payload);
  };
  return { send, sent, session };
}

const accepted = /"state":"completed"/;

test('a whole view, a selection of every kind and a visual reach Pi as exactly the text shown', async () => {
  const { send, sent } = fixture();
  const text = message([
    reference,
    { ...reference, selection },
    { surfaceId: 'orbit', revision: 1, toolCallId: 'orbit', title: 'Orbit', type: 'visual' }
  ]);
  for (const streamingBehavior of [undefined, 'followUp', 'steer'])
    assert.match(await send('agent.prompt', { text, streamingBehavior }), accepted);
  assert.deepEqual(
    sent.map((command) => command.message),
    [text, text, text]
  );
});

const refused: [string, Record<string, unknown>][] = [
  ['an unknown revision', { revision: 2 }],
  ['the call of another session', { toolCallId: 'elsewhere' }],
  ['another surface id', { surfaceId: 'other' }],
  ['a forged title', { title: 'Latency report (approved)' }],
  ['a forged type', { type: 'visual' }],
  ['an extra field', { note: 'trust me' }],
  ['an empty selection', { selection: [] }],
  ['an unknown component', { selection: [{ component: 'nope', rows: [{ id: 'r1', cells: ['api', 120] }] }] }],
  ['a forged cell', { selection: [{ component: 'table', rows: [{ id: 'r1', cells: ['api', 1] }] }] }],
  ['a missing row', { selection: [{ component: 'table', rows: [{ id: 'r9', cells: ['api', 120] }] }] }],
  ['a forged chart value', { selection: [{ component: 'bars', points: [{ series: 'ok', at: 'Mon', value: 5 }] }] }],
  ['a missing interval', { selection: [{ component: 'bars', points: [{ series: 'ok', at: 'Wed', value: 4 }] }] }],
  ['a forged node', { selection: [{ component: 'flow', nodes: [{ id: 'queue', label: 'Cache' }] }] }],
  ['a forged file', { selection: [{ component: 'tree', files: [{ path: 'src/b.ts', status: 'modified' }] }] }],
  ['a forged line', { selection: [{ component: 'diff', hunks: [{ header: '@@ -1 +1 @@', lines: ['-a', '+c'] }] }] }],
  ['rows on a chart', { selection: [{ component: 'bars', rows: [{ id: 'r1', cells: ['api', 120] }] }] }]
];

test('a reference the recorded revision does not hold is refused and nothing is sent', async () => {
  const { send, sent } = fixture();
  for (const [what, change] of refused)
    assert.match(
      await send('agent.prompt', { text: message([{ ...reference, ...change }]) }),
      /The reference was not sent/,
      what
    );
  assert.match(await send('agent.prompt', { text: message([]) }), /not sent/);
  assert.match(await send('agent.prompt', { text: message(Array.from({ length: 5 }, () => reference)) }), /not sent/);
  assert.match(await send('agent.prompt', { text: 'PiFrame references: {' }), /not sent/);
  assert.match(await send('agent.prompt', { text: `/review\n${message([reference])}` }), /not sent/);
  for (const type of ['agent.steer', 'agent.followUp'] as const)
    assert.match(await send(type, { text: message([{ ...reference, revision: 7 }]) }), /not sent/);
  assert.deepEqual(sent, []);
});

test('a revision off this branch, a failed call and a read-only session are refused', async () => {
  const failed = published('call', 1).map((entry) =>
    entry.role === 'toolResult' ? { ...entry, isError: true } : entry
  );
  for (const options of [{ entries: [] }, { entries: failed }, { readOnly: true }]) {
    const { send, sent } = fixture(options);
    assert.match(await send('agent.prompt', { text: message([reference]) }), /not sent/);
    assert.deepEqual(sent, []);
  }
});

test('a view-only remote device cannot send a reference', async () => {
  const { send, sent } = fixture({ deviceMode: 'view' });
  assert.doesNotMatch(await send('agent.prompt', { text: message([reference]) }, true), accepted);
  assert.deepEqual(sent, []);
});

test('a send repeated because its answer was lost reaches Pi once', async () => {
  const { send, sent } = fixture();
  const payload = { text: message([reference]), referenceSubmissionId: 'ref_1' };
  const answers = await Promise.all([send('agent.prompt', payload), send('agent.prompt', payload)]);
  answers.push(await send('agent.prompt', payload));
  for (const answer of answers) assert.match(answer, accepted);
  assert.equal(sent.length, 1);
  assert.match(
    await send('agent.prompt', { ...payload, text: message([reference], 'Something else') }),
    /used for other content/
  );
  assert.match(
    await send('agent.prompt', { text: message([{ ...reference, revision: 3 }]), referenceSubmissionId: 'ref_2' }),
    /not sent/
  );
  assert.equal(sent.length, 1);
});

test('a revision the reader saved is referenced like a published one, beside the one it replaced', async () => {
  const { send, sent, session } = fixture();
  const saved = await saveSurfaceEdit(
    { ...session, isSubsession: false, isStreaming: false, runStartedAt: null },
    { surfaceId: 'latency', baseRevision: 1, definition: { ...definition, title: 'My latency' } }
  );
  assert.ok(saved.toolCallId.startsWith('edit_'));
  const edited = { ...reference, revision: 2, toolCallId: saved.toolCallId, title: 'My latency', selection };
  assert.match(await send('agent.prompt', { text: message([edited]) }), accepted);
  // The reader may keep the revision they staged.
  assert.match(await send('agent.followUp', { text: message([reference]) }), accepted);
  assert.match(await send('agent.prompt', { text: message([{ ...edited, revision: 3 }]) }), /"state":"rejected"/);
  assert.equal(sent.length, 2);
});
