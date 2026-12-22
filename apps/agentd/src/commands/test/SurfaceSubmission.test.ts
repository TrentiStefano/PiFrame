// A form submission is an ordinary prompt with structured values beside its readable text. The daemon checks the
// values against the surface it recorded, and the usual remote and read-only rules still apply (#319).
import test from 'node:test';
import * as assert from 'node:assert/strict';
import { Dispatcher } from '../Dispatcher.js';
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

function fixture({
  readOnly = false,
  deviceMode = 'control'
}: { readOnly?: boolean; deviceMode?: 'view' | 'control' } = {}) {
  const sent: unknown[] = [];
  const session = fakeSession({
    id: 's_form',
    readOnly,
    isStreaming: false,
    isCompacting: false,
    entries: [
      {
        id: 'a1',
        role: 'assistant',
        content: [{ type: 'toolCall', id: 'call', name: 'ui_render', arguments: definition, surfaceRevision: 1 }]
      }
    ]
  });
  const registry = fakeRegistry({
    getSession: () => session,
    getIndex: () => fakeIndex(),
    getPiExecutablePath: () => 'node',
    ensureWorkerForSession: async () =>
      fakeWorker({
        send: async (command) => {
          sent.push(command.arguments);
          return { type: 'response', command: command.command, success: true, data: {} };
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
  const prompt = async (payload: Record<string, unknown>, isRemote = false) => {
    conn.isRemote = isRemote;
    counter += 1;
    const start = results.length;
    await dispatcher.handle(
      conn,
      commandEnvelope('agent.prompt', payload, { id: `m${counter}`, commandId: `c${counter}`, sessionId: session.id })
    );
    return results.slice(start).find((result) => result.kind === 'result');
  };
  return { prompt, sent, session };
}

test('a valid submission reaches Pi as exactly the text shown, without the side fields', async () => {
  const { prompt, sent, session } = fixture();

  const idle = await prompt({ text: message(), surface });
  assert.equal(at(idle, 'payload', 'state'), 'completed');
  session.isStreaming = true;
  await prompt({ text: message(), surface, streamingBehavior: 'followUp' });
  await prompt({ text: message(), surface, streamingBehavior: 'steer' });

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
