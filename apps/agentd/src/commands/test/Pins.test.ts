// Clients read and change a session's pinned messages over PCP; every attached client hears about a change, a
// paired device in view mode can only read them, and deleting a session deletes its pins (#247, PCP spec 4.7).
import test from 'node:test';
import * as assert from 'node:assert/strict';
import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';
import { Dispatcher } from '../Dispatcher.js';
import type { Session } from '../../sessions/Session.js';
import { readPins } from '../../sessions/pinStore.js';
import type { PcpCommandType, PcpEvent } from '@piframe/pcp-ts';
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

const home = fs.mkdtempSync(path.join(os.tmpdir(), 'piframe-pins-'));
const previousHome = process.env.PI_FRAME_HOME;
process.env.PI_FRAME_HOME = home;
test.after(() => {
  if (previousHome === undefined) delete process.env.PI_FRAME_HOME;
  else process.env.PI_FRAME_HOME = previousHome;
  fs.rmSync(home, { recursive: true, force: true });
});

let sessionCounter = 0;

function fixture(deviceMode: 'view' | 'control' = 'control') {
  sessionCounter += 1;
  const entries: Array<Record<string, unknown>> = [
    { id: 'u1', role: 'user', content: 'Make a plan', timestamp: 1 },
    { id: 'a1', role: 'assistant', content: [{ type: 'text', text: 'The plan' }], timestamp: 2 }
  ];
  // A read-only session: pins never need its worker.
  const session = { id: `s_pins_${sessionCounter}`, readOnly: true, entries } as Session;
  const broadcasts: Array<{ sessionId: string; event: PcpEvent }> = [];
  const deleted: string[] = [];
  const registry = fakeRegistry({
    getSession: (id: string) => (id === session.id ? session : undefined),
    deleteSession: async (id: string) => {
      deleted.push(id);
      return true;
    },
    getIndex: () => fakeIndex(),
    getPiExecutablePath: () => 'node'
  });
  const dispatcher = new Dispatcher(
    registry,
    fakeConnectionManager({
      broadcast: (sessionId: string, event: PcpEvent) => {
        broadcasts.push({ sessionId, event });
      },
      broadcastLocal() {}
    }),
    fakePiPackages({}),
    fakeRemoteManager({ on() {}, getAuthManager: () => ({ getDevice: () => ({ mode: deviceMode }) }) })
  );
  const sent: SentMessage[] = [];
  const conn = fakeConnection({ id: 'c1', deviceId: 'd1', send: (message) => sent.push(parseSent(message)) > 0 });
  let counter = 0;
  const run = async (type: PcpCommandType, payload: Record<string, unknown>, isRemote = false) => {
    conn.isRemote = isRemote;
    counter += 1;
    const start = sent.length;
    await dispatcher.handle(
      conn,
      commandEnvelope(type, payload, { id: `m${counter}`, commandId: `cmd_${counter}`, sessionId: session.id })
    );
    return sent.slice(start).find((message) => message.kind === 'result');
  };
  return { session, run, broadcasts, deleted };
}

test('pin and unpin return the pin rail and tell every attached client', async () => {
  const { session, run, broadcasts } = fixture();

  const empty = await run('session.getPins', {});
  assert.equal(at(empty, 'payload', 'state'), 'completed');
  assert.deepEqual(at(empty, 'payload', 'data'), {
    messageCount: 2,
    marks: [{ entryId: 'u1', role: 'user', position: 0, excerpt: 'Make a plan', timestamp: 1, pinned: false }]
  });

  const pinned = await run('session.pin', { entryId: 'a1' });
  assert.deepEqual(
    (at(pinned, 'payload', 'data', 'marks') as Array<{ entryId: string; pinned: boolean }>).map((mark) => [
      mark.entryId,
      mark.pinned
    ]),
    [
      ['u1', false],
      ['a1', true]
    ]
  );
  assert.deepEqual(
    readPins(session.id).map((pin) => pin.entryId),
    ['a1']
  );
  const [change] = broadcasts;
  assert.equal(change?.sessionId, session.id);
  assert.equal(change?.event.type, 'session.pinsChanged');
  assert.equal(change?.event.seq, 0, 'not journaled');
  assert.deepEqual(change?.event.payload, at(pinned, 'payload', 'data'));

  await run('session.unpin', { entryId: 'a1' });
  assert.deepEqual(readPins(session.id), []);
  assert.equal(broadcasts.length, 2);
});

test('a message that is not a prompt or a final answer is refused', async () => {
  const { run, broadcasts } = fixture();
  const result = await run('session.pin', { entryId: 'missing' });
  assert.notEqual(at(result, 'payload', 'state'), 'completed');
  assert.equal(broadcasts.length, 0);
});

test('a paired device in view mode reads pins but cannot change them', async () => {
  const { session, run } = fixture('view');
  assert.equal(at(await run('session.getPins', {}, true), 'payload', 'state'), 'completed');
  assert.notEqual(at(await run('session.pin', { entryId: 'u1' }, true), 'payload', 'state'), 'completed');
  assert.notEqual(at(await run('session.unpin', { entryId: 'u1' }, true), 'payload', 'state'), 'completed');
  assert.deepEqual(readPins(session.id), []);
});

test('a paired device in control mode can pin', async () => {
  const { session, run } = fixture('control');
  assert.equal(at(await run('session.pin', { entryId: 'u1' }, true), 'payload', 'state'), 'completed');
  assert.deepEqual(
    readPins(session.id).map((pin) => pin.entryId),
    ['u1']
  );
});

test('deleting a session deletes its pins', async () => {
  const { session, run, deleted } = fixture();
  await run('session.pin', { entryId: 'u1' });
  await run('session.delete', {});
  assert.deepEqual(deleted, [session.id]);
  assert.deepEqual(readPins(session.id), []);
});
