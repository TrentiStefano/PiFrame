// What a reader who may only look can send about a generated surface (#337): a session a terminal owns, a subagent's
// transcript and a view-only remote device. Reading is allowed; everything that changes the session or reaches Pi is not.
import test from 'node:test';
import * as assert from 'node:assert/strict';
import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';
import type { PcpCommandType } from '@piframe/pcp-ts';
import { Dispatcher } from '../Dispatcher.js';
import { Session } from '../../sessions/Session.js';
import type { StdioPiTransport } from '../../pi/StdioPiTransport.js';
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

const home = fs.mkdtempSync(path.join(os.tmpdir(), 'piframe-surface-readonly-'));
const previousHome = process.env.PI_FRAME_HOME;
process.env.PI_FRAME_HOME = home;
test.after(() => {
  if (previousHome === undefined) delete process.env.PI_FRAME_HOME;
  else process.env.PI_FRAME_HOME = previousHome;
  fs.rmSync(home, { recursive: true, force: true, maxRetries: 5, retryDelay: 100 });
});

const definition = {
  schemaVersion: 1,
  title: 'Plan',
  alternative: 'Plan: build',
  message: {
    version: '1.0',
    createSurface: {
      surfaceId: 'plan',
      catalogId: 'piframe:1',
      components: [
        { id: 'root', component: 'Button', label: 'Send', action: { type: 'submit', intent: 'Build it.' } }
      ]
    }
  }
};

const history = [
  { id: 'u-1', role: 'user', content: 'Plan it' },
  {
    id: 'a-1',
    role: 'assistant',
    content: [{ type: 'toolCall', id: 'call-1', name: 'ui_render', arguments: definition, surfaceRevision: 1 }]
  },
  {
    id: 'r-1',
    role: 'toolResult',
    toolName: 'ui_render',
    toolCallId: 'call-1',
    content: [{ type: 'text', text: 'ok' }],
    details: { revision: 1, definition }
  }
];

const data = { surfaceId: 'plan', revision: 1, toolCallId: 'call-1', values: {} };
const changes: Array<[PcpCommandType, Record<string, unknown>]> = [
  ['session.saveSurface', { surfaceId: 'plan', baseRevision: 1, definition }],
  [
    'agent.prompt',
    { text: `Build it.\n\nPiFrame data: ${JSON.stringify(data)}`, surface: { ...data, submissionId: 's1' } }
  ],
  ['surface.reportFailure', { surfaceId: 'plan', revision: 1, toolCallId: 'call-1', reason: 'error' }],
  ['surface.setPreferences', { generation: 'off' }]
];

let counter = 0;
function fixture(kind: 'writable' | 'terminal' | 'subagent' | 'viewOnly') {
  const session = new Session({ id: `s_${++counter}`, cwd: home, isSubsession: kind === 'subagent' });
  session.restoreTranscript(structuredClone(history));
  session.readOnly = kind === 'terminal';
  const reached: string[] = [];
  const worker = { send: async (command: { command: string }) => (reached.push(command.command), { data: {} }) };
  session.worker = worker as unknown as StdioPiTransport;
  const dispatcher = new Dispatcher(
    fakeRegistry({
      getSession: (wanted: string) => (wanted === session.id ? session : undefined),
      getIndex: () => fakeIndex(),
      getPiExecutablePath: () => 'node',
      ensureWorkerForSession: async () => {
        // As the registry does: a session a terminal owns never gets a worker.
        if (session.readOnly) throw new Error('External session is read-only.');
        return worker as unknown as StdioPiTransport;
      }
    }),
    fakeConnectionManager({ broadcast() {}, broadcastLocal() {} }),
    fakePiPackages({}),
    fakeRemoteManager({ on() {}, getAuthManager: () => ({ getDevice: () => ({ mode: 'view' }) }) })
  );
  const sent: SentMessage[] = [];
  const conn = fakeConnection({ id: 'c1', deviceId: 'd1', send: (message) => sent.push(parseSent(message)) > 0 });
  conn.isRemote = kind === 'viewOnly';
  const run = async (type: PcpCommandType, payload: Record<string, unknown>) => {
    sent.length = 0;
    counter += 1;
    const ids = { id: `m${counter}`, commandId: `cmd_${counter}`, sessionId: session.id };
    await dispatcher.handle(conn, commandEnvelope(type, payload, ids));
    return {
      code: at(sent.find((message) => message.kind === 'error'), 'payload', 'code'),
      data: at(sent.find((message) => message.kind === 'result'), 'payload', 'data'),
      failed: sent.some((message) => message.kind === 'error')
    };
  };
  return { session, reached, run };
}

test('the same form is accepted by a session that may be written to', async () => {
  const { run, reached } = fixture('writable');
  assert.equal((await run(...changes[1]!)).failed, false);
  assert.deepEqual(reached, ['prompt']);
});

test('a session a terminal owns refuses to save or send, and tells Pi of no failure', async () => {
  const { run, reached } = fixture('terminal');
  assert.equal((await run(...changes[0]!)).failed, true);
  assert.equal((await run(...changes[1]!)).failed, true);
  assert.deepEqual((await run(...changes[2]!)).data, { forwarded: false });
  assert.deepEqual(reached, []);
});

test("a subagent's transcript refuses to save or send, tells Pi of no failure and lists no view", async () => {
  const { run, reached } = fixture('subagent');
  assert.equal((await run(...changes[0]!)).failed, true);
  assert.equal((await run(...changes[1]!)).failed, true);
  assert.deepEqual((await run(...changes[2]!)).data, { forwarded: false });
  assert.equal((await run('session.getSurface', { toolCallId: 'call-1', revision: 1 })).failed, true);
  assert.deepEqual(at((await run('session.listSurfaces', {})).data, 'surfaces'), []);
  assert.deepEqual(reached, []);
});

/** A message that names the recorded view, as the composer writes it. */
const referencing = `Look.\n\nPiFrame references: ${JSON.stringify({
  references: [{ surfaceId: 'plan', revision: 1, toolCallId: 'call-1', title: 'Plan', type: 'native' }]
})}`;

for (const [name, kind, accepted] of [
  ['a session that may be written to accepts', 'writable', true],
  ['a session a terminal owns refuses', 'terminal', false],
  ["a subagent's transcript refuses", 'subagent', false]
] as const) {
  test(`${name} a reference to a view`, async () => {
    const { run, reached } = fixture(kind);
    for (const type of ['agent.prompt', 'agent.steer', 'agent.followUp'] as const)
      assert.equal((await run(type, { text: referencing })).failed, !accepted, type);
    assert.equal(
      (await run('agent.prompt', { text: referencing, referenceSubmissionId: 'r1' })).failed,
      !accepted
    );
    assert.equal(reached.length, accepted ? 4 : 0);
  });
}

test('a view-only device reads saved views and is refused every change', async () => {
  const { run, reached } = fixture('viewOnly');
  for (const [type, payload] of changes) assert.equal((await run(type, payload)).code, 'REMOTE_FORBIDDEN', type);
  for (const type of ['agent.steer', 'agent.followUp', 'session.fork', 'side.open', 'side.prompt'] as const)
    assert.equal((await run(type, { text: 'x', sideId: 'side_x' })).code, 'REMOTE_FORBIDDEN', type);
  assert.equal((await run('session.listSurfaces', {})).failed, false);
  assert.equal((await run('session.getSurface', { toolCallId: 'call-1', revision: 1 })).failed, false);
  assert.equal((await run('surface.validate', { definition })).failed, false);
  assert.equal((await run('surface.getPreferences', {})).failed, false);
  assert.deepEqual(reached, []);
});
