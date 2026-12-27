import test from 'node:test';
import * as assert from 'node:assert/strict';
import * as fs from 'node:fs';
import * as path from 'node:path';
import { fileURLToPath } from 'node:url';
import { FaultProxy } from '../../../tools/fault-proxy/dist/index.js';
import { connect, isolate, startDaemon } from './surfaceDaemon.js';
import { dataOf, type Frame } from './support.js';

// Spec #304, the way a reader goes through it: answers with views, a fork made before a view changed, a side
// conversation, a daemon restart and the loss of the parent (#340).

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const MAX_FRAME_BYTES = 4 * 1024 * 1024;
const CLIENT = ['chunks.v1', 'surfaces.deferred.v1'];

type Client = Awaited<ReturnType<typeof connect>>;
type Listed = {
  surfaces: { surfaceId: string; title: string; revisions: { revision: number; toolCallId: string }[] }[];
};

/** The messages that the first [turns] prompts of a fake-pi scenario leave in the history. */
function recorded(scenario: string, turns: number): unknown[] {
  const file = path.resolve(__dirname, `../../../tools/fake-pi/scenarios/${scenario}.json`);
  const steps = JSON.parse(fs.readFileSync(file, 'utf8')) as { turns: { event: Record<string, unknown> }[][] };
  return steps.turns
    .slice(0, turns)
    .flat()
    .filter((step) => step.event.type === 'message_end')
    .map((step) => JSON.parse(JSON.stringify(step.event.message).replaceAll('{{', '').replaceAll('"now}}"', '0')));
}

function writeSession(home: string, id: string, messages: unknown[]) {
  const folder = path.join(home, 'agent', 'sessions', 'journey');
  fs.mkdirSync(folder, { recursive: true });
  const file = path.join(folder, `${id}.jsonl`);
  const lines = [
    { type: 'session', version: 3, id, cwd: __dirname, timestamp: new Date(0).toISOString() },
    ...messages.map((message, index) => ({
      type: 'message',
      id: `entry_${index}`,
      parentId: index ? `entry_${index - 1}` : null,
      timestamp: new Date(index).toISOString(),
      message
    }))
  ];
  fs.writeFileSync(file, lines.map((line) => JSON.stringify(line)).join('\n') + '\n');
  return file;
}

async function revisions(client: Client, sessionId: string, surfaceId: string) {
  const { result } = await client.command('session.listSurfaces', {}, sessionId);
  return dataOf<Listed>(result).surfaces.find((surface) => surface.surfaceId === surfaceId)?.revisions ?? [];
}

test('E2E: a fork made before a view changed keeps its own view through a side conversation, a restart and the loss of its parent', async () => {
  const { home, restore } = isolate('pi-e2e-journey-', 'surface-update');
  const messages = recorded('surface-conflicts', 2);
  const second = messages.map((message) => (message as { role: string }).role).lastIndexOf('user');
  const parent = 'journey-parent';
  const parentFile = writeSession(home, parent, messages);
  let daemon = await startDaemon();
  try {
    const client = await connect(daemon.port, CLIENT);
    await client.attach(parent);
    assert.deepEqual(
      (await revisions(client, parent, 'rollout')).map((item) => item.revision),
      [1, 2]
    );

    const forked = await client.command('session.fork', { entryId: `entry_${second}` }, parent);
    const fork = dataOf<{ sessionId: string }>(forked.result).sessionId;
    await client.attach(fork);
    const [original, ...later] = await revisions(client, fork, 'rollout');
    assert.ok(original);
    assert.deepEqual([original.revision, later], [1, []]);

    // The parent knows a newer revision, so revision 1 is stale there. In the fork it is the latest.
    const data = {
      surfaceId: 'rollout',
      revision: 1,
      toolCallId: original.toolCallId,
      values: { name: 'Canary', region: 'eu', traffic: 10, checks: ['smoke'] }
    };
    const submission = (submissionId: string) => ({
      text: `Form submission from the view "Release rollout".\n\nPiFrame data: ${JSON.stringify(data)}`,
      surface: { submissionId, ...data }
    });
    const stale = await client.command('agent.prompt', submission('sub_parent'), parent);
    assert.equal(stale.state, 'rejected');
    assert.deepEqual(stale.details, { surfaceConflict: { submissions: 0, latestRevision: 2 } });
    assert.equal((await client.command('agent.prompt', submission('sub_fork'), fork)).state, 'completed');
    await client.waitFor((frame) => frame.sessionId === fork && frame.type === 'run.settled', 'the run of the fork');

    // A side conversation draws a view of its own and leaves nothing in the session it was opened from.
    const before = {
      file: fs.readFileSync(parentFile),
      listed: await client.command('session.listSurfaces', {}, parent)
    };
    process.env.FAKE_PI_SCENARIO = 'side-surface';
    const opened = await client.command('side.open', { sessionId: parent, question: 'Draw the options' }, parent);
    const { sideId } = dataOf<{ sideId: string }>(opened.result);
    const drawn = await client.waitFor(
      (frame) => frame.sessionId === sideId && frame.type === 'tool.completed',
      'the view of the side conversation'
    );
    assert.equal(drawn.payload.toolName, 'ui_render');
    await client.waitFor((frame) => frame.sessionId === sideId && frame.type === 'run.settled', 'the side answer');
    assert.equal((await client.command('side.close', { sideId }, sideId)).state, 'completed');
    const after = await client.command('session.listSurfaces', {}, parent);
    assert.deepEqual(after.result.payload.data, before.listed.result.payload.data);
    assert.deepEqual(fs.readFileSync(parentFile), before.file);

    client.close();
    await daemon.stop();
    daemon = await startDaemon();
    const later2 = await connect(daemon.port, CLIENT);
    await later2.attach(parent);
    assert.equal((await later2.command('session.delete', {}, parent)).state, 'completed');
    assert.equal(fs.existsSync(parentFile), false);
    await later2.attach(fork);
    const kept = await later2.command('session.getSurface', { toolCallId: original.toolCallId, revision: 1 }, fork);
    assert.equal(kept.state, 'completed');
    assert.equal(dataOf<{ definition: { title: string } }>(kept.result).definition.title, 'Release rollout');
    // What was sent from the fork is still known there, so a retry sends nothing.
    assert.equal((await later2.command('agent.prompt', submission('sub_fork'), fork)).state, 'completed');
    assert.equal(later2.shownSubmissions(), 0);
    later2.close();
  } finally {
    await daemon.stop();
    restore();
  }
});

/** The events of one session by sequence number; a repeated one must be the same event. */
function bySequence(clients: Client[], sessionId: string): Map<number, Frame> {
  const events = new Map<number, Frame>();
  for (const { frames } of clients) {
    for (const frame of frames) {
      if (frame.kind !== 'event' || frame.sessionId !== sessionId || frame.seq === undefined) continue;
      const known = events.get(frame.seq);
      if (known) assert.deepEqual(frame.payload, known.payload);
      else events.set(frame.seq, frame);
    }
  }
  return events;
}

for (const [fault, config] of [
  ['drops', { dropAfterFrames: 9 }],
  ['cuts a frame short', { corruptEveryNFrames: 9 }],
  ['repeats every frame', { duplicateFrames: true }]
] as const) {
  test(`E2E: an answer with views arrives whole over a connection that ${fault}`, async () => {
    const { home, restore } = isolate('pi-e2e-fault-', 'native-visual');
    const sessionId = 'journey-fault';
    writeSession(home, sessionId, recorded('surface-conflicts', 1));
    const daemon = await startDaemon();
    const proxy = new FaultProxy({ targetPort: daemon.port, ...config });
    try {
      const steady = await connect(daemon.port, CLIENT);
      const start = (await steady.attach(sessionId)).seq ?? 0;
      const faulty = await connect(await proxy.start(), CLIENT);
      await faulty.attach(sessionId);
      steady.start('agent.prompt', { text: 'Show the orbit' }, sessionId);
      await steady.waitFor((frame) => frame.type === 'run.settled', 'the answer');

      const clients = [faulty];
      if ('duplicateFrames' in config) {
        await faulty.waitFor((frame) => frame.type === 'run.settled', 'the repeated answer');
      } else {
        await faulty.closed;
        const seen = Math.max(start, ...bySequence([faulty], sessionId).keys());
        assert.ok(seen < Math.max(...bySequence([steady], sessionId).keys()), 'the connection broke during the answer');
        const again = await connect(daemon.port, CLIENT);
        await again.command('session.attach', { lastSeq: seen }, sessionId);
        await again.waitFor((frame) => frame.type === 'run.settled', 'the rest of the answer');
        assert.equal(again.frames.filter((frame) => frame.kind === 'snapshot').length, 0);
        clients.push(again);
      }
      // A replayed message has Pi's own IDs and times where the live one had provisional ones, so the events are
      // compared by place and type, and the views by what they hold.
      const answer = (from: Client[]) => {
        const events = [...bySequence(from, sessionId)].filter(([seq]) => seq > start).sort(([a], [b]) => a - b);
        return {
          order: events.map(([seq, frame]) => `${seq} ${frame.type}`),
          views: events
            .filter(([, frame]) => frame.type === 'tool.completed')
            .map(([, { payload }]) => [payload.toolCallId, payload.isError, payload.result])
        };
      };
      const received = answer(clients);
      assert.deepEqual(received, answer([steady]));
      assert.equal(received.views.length, 2);
      for (const client of [steady, ...clients]) client.close();
    } finally {
      await proxy.close();
      await daemon.stop();
      restore();
    }
  });
}

test('E2E: a visual at both size limits is listed by name and read whole without a frame over the limit', async () => {
  const { home, restore } = isolate('pi-e2e-limit-', 'hello-world');
  const sessionId = 'journey-limit';
  const head = 'onmessage = () => {}; //';
  const definition = {
    schemaVersion: 1,
    title: 'Everything at once',
    alternative: 'A visual as large as PiFrame accepts.',
    visual: {
      surfaceId: 'largest',
      kind: 'canvas',
      source: head + 'x'.repeat(1024 * 1024 - head.length),
      data: { rows: 'y'.repeat(2 * 1024 * 1024 - '{"rows":""}'.length) }
    }
  };
  writeSession(home, sessionId, [
    { role: 'user', content: 'Everything', timestamp: 0 },
    {
      role: 'assistant',
      content: [{ type: 'toolCall', id: 'largest_call', name: 'ui_visualize', arguments: definition }],
      timestamp: 1
    },
    {
      role: 'toolResult',
      toolName: 'ui_visualize',
      toolCallId: 'largest_call',
      content: [{ type: 'text', text: 'Everything at once' }],
      details: { revision: 1, definition },
      isError: false,
      timestamp: 2
    }
  ]);
  const daemon = await startDaemon();
  try {
    const client = await connect(daemon.port, CLIENT);
    await client.attach(sessionId);
    assert.ok(client.largestFrame() < 64 * 1024, `the snapshot took ${client.largestFrame()} bytes`);
    const read = await client.command('session.getSurface', { toolCallId: 'largest_call', revision: 1 }, sessionId);
    assert.deepEqual(dataOf<{ definition: unknown }>(read.result).definition, definition);
    assert.ok(client.largestFrame() <= MAX_FRAME_BYTES);
    client.close();
  } finally {
    await daemon.stop();
    restore();
  }
});

test('E2E: a prompt sent right behind the reattach reaches a saved chat the daemon has yet to open', async () => {
  const { home, restore } = isolate('pi-e2e-reattach-', 'hello-world');
  writeSession(home, 'journey-reattach', recorded('surface-conflicts', 1));
  const daemon = await startDaemon();
  try {
    const client = await connect(daemon.port, CLIENT);
    // After a restart the app sends both without waiting for the first.
    const [, prompt] = await Promise.all([
      client.attach('journey-reattach'),
      client.command('agent.prompt', { text: 'Go on' }, 'journey-reattach')
    ]);
    assert.equal(prompt.state, 'completed', JSON.stringify(prompt));
    client.close();
  } finally {
    await daemon.stop();
    restore();
  }
});
