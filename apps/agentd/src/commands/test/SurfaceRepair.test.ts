// A client reports a custom visual that failed to run; only the run that published it hears of it, once (#329).
import test from 'node:test';
import * as assert from 'node:assert/strict';
import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';
import type { PcpCommandType } from '@piframe/pcp-ts';
import { Dispatcher } from '../Dispatcher.js';
import { writeSurfacePreferences } from '../../config/surfacePreferences.js';
import { Session } from '../../sessions/Session.js';
import {
  at,
  commandEnvelope,
  fakeConnection,
  fakeConnectionManager,
  fakeIndex,
  fakePiPackages,
  fakeRegistry,
  fakeRemoteManager,
  fakeWorker,
  parseSent,
  type SentMessage
} from './fakes.js';

const home = fs.mkdtempSync(path.join(os.tmpdir(), 'surface-repair-'));
const previousHome = process.env.PI_FRAME_HOME;
process.env.PI_FRAME_HOME = home;
const opened: Session[] = [];
test.after(async () => {
  await Promise.all(opened.map((session) => session.close()));
  if (previousHome === undefined) delete process.env.PI_FRAME_HOME;
  else process.env.PI_FRAME_HOME = previousHome;
  fs.rmSync(home, { recursive: true, force: true, maxRetries: 5, retryDelay: 100 });
});
let sessions = 0;

const visual = {
  schemaVersion: 1,
  title: 'Orbit',
  alternative: 'A planet circles a star.',
  visual: { surfaceId: 'orbit', kind: 'canvas', source: 'postMessage({type:"ready"})', data: {} }
};
const result = (toolCallId: string, revision: number) => ({
  type: 'message_end',
  message: {
    role: 'toolResult',
    toolCallId,
    toolName: 'ui_visualize',
    content: [{ type: 'text', text: 'Orbit' }],
    details: { revision, definition: visual }
  }
});
const failure = { surfaceId: 'orbit', revision: 1, toolCallId: 'call-1', reason: 'error', message: 'boom' };

type Options = { readOnly?: boolean; deviceMode?: 'view' | 'control'; isSubsession?: boolean };
function fixture({ readOnly = false, deviceMode = 'control', isSubsession = false }: Options = {}) {
  const sent: { command?: unknown; arguments?: unknown }[] = [];
  const session = new Session({ id: `s_repair_${++sessions}`, cwd: home, isSubsession });
  opened.push(session);
  session.readOnly = readOnly;
  session.worker = fakeWorker({
    send: async (command) => {
      sent.push(command);
      return { type: 'response', success: true, data: { disposition: 'handled' } };
    }
  });
  const dispatcher = new Dispatcher(
    fakeRegistry({
      getSession: (id: string) => (id === session.id ? session : undefined),
      ensureWorkerForSession: async () => session.worker!,
      getIndex: () => fakeIndex(),
      getPiExecutablePath: () => 'node'
    }),
    fakeConnectionManager({ broadcast() {}, broadcastLocal() {} }),
    fakePiPackages({}),
    fakeRemoteManager({ on() {}, getAuthManager: () => ({ getDevice: () => ({ mode: deviceMode }) }) })
  );
  let counter = 0;
  const client = (isRemote = false) => {
    const received: SentMessage[] = [];
    const conn = fakeConnection({
      id: isRemote ? 'phone' : 'desktop',
      deviceId: 'd1',
      send: (text) => received.push(parseSent(text)) > 0
    });
    conn.isRemote = isRemote;
    return async (type: PcpCommandType, payload: Record<string, unknown> = {}, sessionId = session.id) => {
      counter += 1;
      const start = received.length;
      await dispatcher.handle(
        conn,
        commandEnvelope(type, payload, { id: `m${counter}`, commandId: `cmd_r${sessions}_${counter}`, sessionId })
      );
      return received.slice(start).find((message) => message.kind === 'result' || message.kind === 'error');
    };
  };
  const desktop = client();
  const report = async (payload: Record<string, unknown> = failure, sessionId?: string) =>
    at((await desktop('surface.reportFailure', payload, sessionId))?.payload, 'data', 'forwarded');
  const run = (...events: object[]) => {
    for (const event of events) session.dispatchPiEvent(event as Parameters<Session['dispatchPiEvent']>[0]);
  };
  /** The run is going and has published the first revision of the visual. */
  const publish = () => run({ type: 'agent_start' }, result('call-1', 1));
  const notes = () =>
    sent
      .filter((command) => command.command === 'prompt')
      .map((command) => String(at(command.arguments, 'message')))
      .map((text) => {
        assert.ok(text.startsWith('/piframe-surface-repair '), text);
        return JSON.parse(text.slice(text.indexOf(' ') + 1)) as Record<string, unknown>;
      });
  return { session, desktop, phone: client(true), report, run, publish, notes, sent };
}

test('a failure of a revision this run published reaches the worker once, from any number of clients', async () => {
  const { phone, report, publish, notes } = fixture();
  publish();
  assert.equal(await report(), true);
  assert.equal(await report(), false);
  assert.equal(at((await phone('surface.reportFailure', failure))?.payload, 'data', 'forwarded'), false);
  assert.deepEqual(notes(), [{ surfaceId: 'orbit', revision: 1, reason: 'error', message: 'boom' }]);
});

test('an old, foreign or unpublished revision is ignored', async () => {
  const { report, run, publish, notes } = fixture();
  assert.equal(await report(), false);
  publish();
  for (const other of [{ revision: 2 }, { surfaceId: 'other' }, { toolCallId: 'call-9' }])
    assert.equal(await report({ ...failure, ...other }), false);
  run(result('call-2', 2));
  assert.equal(await report(), false);
  assert.equal(await report({ ...failure, revision: 2, toolCallId: 'call-2' }), true);
  assert.equal(notes().length, 1);
});

test('nothing is reported once the run has ended or was cancelled, or for restored history', async () => {
  const ended = fixture();
  ended.publish();
  ended.run({ type: 'agent_settled' });
  assert.equal(await ended.report(), false);

  for (const cancel of ['agent.abort', 'agent.interrupt'] as const) {
    const cancelled = fixture();
    cancelled.publish();
    await cancelled.desktop(cancel);
    assert.equal(await cancelled.report(), false, cancel);
    cancelled.run({ type: 'agent_settled' });
    cancelled.run({ type: 'agent_start' }, result('call-3', 2));
    assert.equal(await cancelled.report({ ...failure, revision: 2, toolCallId: 'call-3' }), true, cancel);
  }

  // Stopping an idle session cancels no run, so the next one still hears of its failures.
  for (const cancel of ['agent.abort', 'agent.interrupt'] as const) {
    const idle = fixture();
    await idle.desktop(cancel);
    idle.publish();
    assert.equal(await idle.report(), true, cancel);
  }

  const restored = fixture();
  restored.session.restoreTranscript([{ ...result('call-1', 1).message, id: 'e1' }]);
  restored.run({ type: 'agent_start' });
  assert.equal(await restored.report(), false);
  assert.equal(restored.sent.length, 0);
});

test('nothing is reported with repair off, and switching it off takes effect in the running run', async (t) => {
  t.after(() => writeSurfacePreferences({ automaticRepair: true }));
  const { report, publish, sent } = fixture();
  publish();
  writeSurfacePreferences({ automaticRepair: false });
  assert.equal(await report(), false);
  assert.equal(sent.length, 0);
});

test('read-only sessions, view-only devices, subagents and side conversations cannot start a repair', async () => {
  const readOnly = fixture({ readOnly: true });
  readOnly.publish();
  assert.equal(await readOnly.report(), false);

  const viewer = fixture({ deviceMode: 'view' });
  viewer.publish();
  assert.equal(at((await viewer.phone('surface.reportFailure', failure))?.payload, 'code'), 'REMOTE_FORBIDDEN');

  const child = fixture({ isSubsession: true });
  child.publish();
  assert.equal(await child.report(), false);

  const main = fixture();
  main.publish();
  assert.notEqual(await main.report(failure, 'side_1'), true);
  assert.equal(main.sent.length + readOnly.sent.length + viewer.sent.length + child.sent.length, 0);
});

test("the visual's error text is clipped and cleaned before Pi reads it", async () => {
  const { report, publish, notes } = fixture();
  publish();
  const hostile =
    'bad\u202e\u200b\u0007\u2028line at C:\\Users\\someone\\secret.js https://example.test/x?token=1 ' +
    `/home/someone/.ssh/key sk-${'a1'.repeat(30)} ${'word '.repeat(200)}`;
  assert.equal(await report({ ...failure, message: hostile }), true);
  const [note] = notes();
  const text = String(note!.message);
  assert.ok(text.length <= 300);
  assert.doesNotMatch(text, /[\p{C}\p{Zl}\p{Zp}]/u);
  assert.doesNotMatch(text, /someone|example\.test|a1a1a1/);
  assert.match(text, /^bad line at \[path\] \[address\] \[path\] \[token\] word/);
});

test('a malformed report is rejected', async () => {
  const { desktop, publish, sent } = fixture();
  publish();
  for (const payload of [{ ...failure, reason: 'stopped' }, { ...failure, extra: 1 }, { surfaceId: 'orbit' }]) {
    const answer = await desktop('surface.reportFailure', payload);
    assert.equal(at(answer?.payload, 'code'), 'COMMAND_REJECTED');
  }
  assert.equal(sent.length, 0);
});
