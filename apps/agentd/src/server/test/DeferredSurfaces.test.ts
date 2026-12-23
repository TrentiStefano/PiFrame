// Large custom visuals on the wire (#328): a snapshot or a history page names them, and `session.getSurface` sends
// each one on its own.
import test from 'node:test';
import * as assert from 'node:assert/strict';
import { Connection, type ConnectionSocket } from '../connection.js';

const mebibyte = 1024 * 1024;
const visual = (source: string) => ({
  schemaVersion: 1,
  title: 'Orbit',
  alternative: 'One planet circles a star.',
  visual: { surfaceId: 'orbit', kind: 'canvas', source, data: { rows: 'x'.repeat(2 * mebibyte - 20) } }
});
const large = visual('\u0001'.repeat(mebibyte));
const small = { ...visual('x'), visual: { surfaceId: 's', kind: 'canvas', source: 'x', data: {} } };
const block = (args: object) => ({
  type: 'toolCall',
  id: 'c',
  name: 'ui_visualize',
  surfaceRevision: 1,
  arguments: args
});
const stub = {
  schemaVersion: 1,
  title: 'Orbit',
  alternative: 'One planet circles a star.',
  deferred: true,
  visual: { surfaceId: 'orbit' }
};

/** A connection that has said hello with [capabilities], and the frames it sends after that. */
function connect(capabilities: string[]) {
  const frames: string[] = [];
  const handlers = new Map<string, (data: Buffer) => void>();
  const ws: ConnectionSocket = {
    readyState: 1,
    on(event: string, listener: (data: Buffer) => void) {
      handlers.set(event, listener);
    },
    send(data: string, cb: () => void) {
      frames.push(data);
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
  handlers.get('message')!(
    Buffer.from(
      JSON.stringify({
        protocol: 1,
        kind: 'hello',
        id: 'h',
        ts: 1,
        type: 'connection.hello',
        payload: {
          token: 'tok',
          client: { name: 't', version: '1', platform: 'desktop' },
          encoding: 'json',
          capabilities
        }
      })
    )
  );
  frames.length = 0;
  return { connection, frames };
}

const snapshot = (revisions: object[]) => ({
  protocol: 1 as const,
  kind: 'snapshot' as const,
  id: 's',
  ts: 1,
  type: 'session.snapshot',
  payload: { transcript: { entries: [{ role: 'assistant', content: revisions }] } }
});

test('a snapshot and a history page name large visuals, keep small ones and stay one small frame', (t) => {
  const { connection, frames } = connect(['chunks.v1', 'surfaces.deferred.v1']);
  t.after(() => connection.close(1000, 'done'));
  const message = snapshot([...Array.from({ length: 20 }, () => block(large)), block(small)]);
  connection.send(message);
  assert.equal(frames.length, 1);
  const sent = JSON.parse(frames[0]!).payload.transcript.entries[0].content;
  assert.deepEqual(sent[0].arguments, stub);
  assert.equal(sent[0].surfaceRevision, 1);
  assert.deepEqual(sent[20].arguments, small);
  assert.ok(Buffer.byteLength(frames[0]!) < 16 * 1024);
  // The message itself is not changed: the next client may need all of it.
  assert.deepEqual(message.payload.transcript.entries[0]!.content[0], block(large));
});

test('the definition asked for on its own arrives whole, within the frame limit', (t) => {
  const { connection, frames } = connect(['chunks.v1', 'surfaces.deferred.v1']);
  t.after(() => connection.close(1000, 'done'));
  const found = { toolName: 'ui_visualize', toolCallId: 'c', revision: 1, definition: large };
  connection.send({ protocol: 1, kind: 'result', id: 'r', ts: 1, type: 'command.result', payload: { data: found } });
  assert.ok(frames.length > 1);
  assert.ok(frames.every((frame) => Buffer.byteLength(frame) <= 4 * mebibyte));
  const joined = Buffer.concat(frames.map((frame) => Buffer.from(JSON.parse(frame).payload.data, 'base64')));
  assert.deepEqual(JSON.parse(joined.toString()).payload.data, found);
});

test('a client that cannot ask for them gets large visuals as before', (t) => {
  const { connection, frames } = connect(['chunks.v1']);
  t.after(() => connection.close(1000, 'done'));
  connection.send(snapshot([block(large)]));
  assert.ok(frames.length > 1);
});
