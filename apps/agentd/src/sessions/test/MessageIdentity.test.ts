// Pi's live message_end carries no id, so a live message.completed had a made-up id that a later snapshot did
// not share: nothing could point at a message that had just arrived. When a turn ends, the daemon now reads the
// entries Pi wrote and names each live message's session-file entry id (#246).
import test from 'node:test';
import * as assert from 'node:assert/strict';
import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';
import { Session } from '../Session.js';
import { WorkerSupervisor } from '../WorkerSupervisor.js';
import { readProperty } from '../../errors/errors.js';
import type { PcpEvent } from '@piframe/pcp-ts';

const root = fs.mkdtempSync(path.join(os.tmpdir(), 'pi-message-identity-'));
const previousHome = process.env.PI_FRAME_HOME;
process.env.PI_FRAME_HOME = path.join(root, 'frame');
test.after(() => {
  if (previousHome === undefined) delete process.env.PI_FRAME_HOME;
  else process.env.PI_FRAME_HOME = previousHome;
  fs.rmSync(root, { recursive: true, force: true });
});

const sessionFile = path.join(root, 'session.jsonl');
fs.writeFileSync(sessionFile, JSON.stringify({ type: 'session', id: 's_identity', cwd: root }) + '\n');

// A worker that behaves like Pi in RPC mode for one prompt of two turns: it writes each message to its entry list
// with an entry id when it sends message_end, whose message has no id, and get_entries answers after `since`
// as Pi does, refusing an id it does not know.
const workerFile = path.join(root, 'worker.cjs');
fs.writeFileSync(
  workerFile,
  `
const entries = [{ type: 'message', id: 'e_old', parentId: null, timestamp: 't', message: { role: 'user', content: 'Earlier', timestamp: 1 } }];
let next = 0;
const write = (value) => process.stdout.write(JSON.stringify(value) + '\\n');
const persist = (message) => {
  const entry = { type: 'message', id: 'e_' + (++next), parentId: entries.at(-1).id, timestamp: 't', message };
  entries.push(entry);
  write({ type: 'message_end', message });
};
let buffer = '';
process.stdin.setEncoding('utf8');
process.stdin.on('data', chunk => {
  buffer += chunk;
  while (buffer.includes('\\n')) {
    const index = buffer.indexOf('\\n');
    const request = JSON.parse(buffer.slice(0, index));
    buffer = buffer.slice(index + 1);
    if (request.type === 'get_state') {
      write({ type: 'response', id: request.id, command: 'get_state', success: true, data: { sessionFile: ${JSON.stringify(sessionFile)} } });
    } else if (request.type === 'get_entries') {
      const at = request.since === undefined ? -1 : entries.findIndex((e) => e.id === request.since);
      if (request.since !== undefined && at === -1) {
        write({ type: 'response', id: request.id, command: 'get_entries', success: false, error: 'Entry not found: ' + request.since });
      } else {
        write({ type: 'response', id: request.id, command: 'get_entries', success: true, data: { entries: entries.slice(at + 1), leafId: entries.at(-1).id } });
      }
    } else if (request.type === 'prompt') {
      write({ type: 'response', id: request.id, command: 'prompt', success: true });
      write({ type: 'agent_start' });
      write({ type: 'turn_start' });
      persist({ role: 'user', content: request.message, timestamp: 1000 });
      persist({ role: 'assistant', content: [{ type: 'toolCall', id: 'call_1', name: 'read', arguments: {} }], timestamp: 1001 });
      persist({ role: 'toolResult', toolCallId: 'call_1', content: [{ type: 'text', text: 'file' }], timestamp: 1002 });
      write({ type: 'turn_end', message: {}, toolResults: [] });
      write({ type: 'turn_start' });
      persist({ role: 'assistant', content: [{ type: 'text', text: 'The plan' }] });
      write({ type: 'turn_end', message: {}, toolResults: [] });
      write({ type: 'agent_end', messages: [] });
    } else {
      write({ type: 'response', id: request.id, command: request.type, success: true, data: {} });
    }
  }
});
`
);

/** How long the test waits for the daemon to name the entry ids, and how often it looks. */
const IDENTIFY_DEADLINE_MS = 5_000;
const IDENTIFY_POLL_MS = 20;

function identifiedEvents(session: Session): PcpEvent[] {
  return session.journal
    .getRange(session.journal.minSeq, session.journal.currentSeq)
    .filter((event) => event.type === 'message.identified');
}

async function waitForIdentified(session: Session, count: number): Promise<PcpEvent[]> {
  const deadline = Date.now() + IDENTIFY_DEADLINE_MS;
  while (Date.now() < deadline) {
    const events = identifiedEvents(session);
    if (events.length >= count) return events;
    await new Promise((resolve) => setTimeout(resolve, IDENTIFY_POLL_MS));
  }
  return identifiedEvents(session);
}

test('the live messages of a turn end with the entry ids Pi wrote, as a snapshot gives them', async () => {
  const supervisor = new WorkerSupervisor({
    piExecutablePath: workerFile,
    capabilities: { version: '0.99.2', supported: true, modes: ['rpc'], features: [] },
    defaultIdleTimeoutMs: 0,
    checkTerminalOwner: async () => false
  });
  const session = new Session({ id: 's_identity', cwd: root, sessionFile });
  try {
    const worker = await supervisor.ensureWorker(session);
    await worker.send({ command: 'prompt', arguments: { message: 'Make a plan' } });

    const events = await waitForIdentified(session, 4);
    assert.deepEqual(
      events.map((event) => event.payload),
      [
        { provisionalId: 'msg_1000', entryId: 'e_1' },
        { provisionalId: 'msg_1001', entryId: 'e_2' },
        { provisionalId: 'msg_1002', entryId: 'e_3' },
        { provisionalId: events[3]?.payload.provisionalId, entryId: 'e_4' }
      ],
      'each live message is named by its entry id, in order'
    );
    assert.match(String(events[3]?.payload.provisionalId), /^msg_/);

    const snapshotIds = session.getSnapshot().transcript.entries.map((entry) => entry.id);
    assert.deepEqual(snapshotIds, ['e_old', 'e_1', 'e_2', 'e_3', 'e_4'], 'the snapshot carries the same ids');
    assert.ok(
      session.getSnapshot().transcript.entries.every((entry) => entry.provisional === undefined),
      'no entry stays provisional'
    );
    assert.equal(session.leafId, 'e_4', 'the leaf is the stored id of the last message');
  } finally {
    await supervisor.stopAll(500);
    await session.journal.close();
  }
});

test('a live message is marked provisional until the daemon names its entry id', async () => {
  const session = new Session({ id: 's_provisional', cwd: root });
  try {
    const [completed] = session.dispatchPiEvent({
      type: 'message_end',
      message: { role: 'user', content: 'Hello', timestamp: 7 }
    });
    const message = completed?.payload.message;
    assert.equal(readProperty(message, 'id'), 'msg_7');
    assert.equal(readProperty(message, 'provisional'), true);

    session.emitCustomEvent('message.identified', { provisionalId: 'msg_7', entryId: 'e_7' });
    const [entry] = session.getSnapshot().transcript.entries;
    assert.equal(entry?.id, 'e_7');
    assert.equal(entry?.provisional, undefined);
  } finally {
    await session.journal.close();
  }
});
