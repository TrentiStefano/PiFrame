import test from 'node:test';
import * as assert from 'node:assert/strict';
import * as fs from 'node:fs';
import * as path from 'node:path';
import { fileURLToPath } from 'node:url';
import { connect, isolate, startDaemon } from './surfaceDaemon.js';

const __dirname = path.dirname(fileURLToPath(import.meta.url));

/** A session file whose history holds the form, as Pi would have written it, so that it survives a restart. */
function writeSession(home: string, sessionId: string) {
  const scenario = path.resolve(__dirname, '../../../tools/fake-pi/scenarios/surface-conflicts.json');
  const turns = (JSON.parse(fs.readFileSync(scenario, 'utf8')) as { turns: { event: Record<string, unknown> }[][] })
    .turns;
  const messages = (turns[0] ?? [])
    .filter((step) => step.event.type === 'message_end')
    .map((step) => JSON.parse(JSON.stringify(step.event.message).replaceAll('{{', '').replaceAll('"now}}"', '0')));
  const directory = path.join(home, 'agent', 'sessions', 'rollout');
  fs.mkdirSync(directory, { recursive: true });
  const entries = messages.map((message, index) => ({
    type: 'message',
    id: `entry_${index}`,
    parentId: index ? `entry_${index - 1}` : null,
    timestamp: new Date(0).toISOString(),
    message
  }));
  // Not the temporary folder: PiFrame does not list sessions that ran there.
  const header = { type: 'session', version: 3, id: sessionId, cwd: __dirname, timestamp: new Date(0).toISOString() };
  fs.writeFileSync(
    path.join(directory, `${sessionId}.jsonl`),
    [header, ...entries].map((entry) => JSON.stringify(entry)).join('\n') + '\n'
  );
}

const values = { name: 'Canary', region: 'eu', traffic: 10, checks: ['smoke'] };
const data = { surfaceId: 'rollout', revision: 1, toolCallId: 'rollout_form', values };
const text = `Form submission from the view "Release rollout".\n\nPiFrame data: ${JSON.stringify(data)}`;
const submission = (submissionId: string, known: Record<string, number> = {}) => ({
  text,
  surface: { submissionId, ...data, ...known }
});

test('E2E: two clients submit one form, through a lost reply and a daemon restart', async () => {
  const { home, restore } = isolate('pi-e2e-submission-', 'surface-update');
  const sessionId = 'rollout-session';
  writeSession(home, sessionId);
  let daemon = await startDaemon();
  try {
    const first = await connect(daemon.port);
    await first.attach(sessionId);
    const second = await connect(daemon.port);
    await second.attach(sessionId);
    // The first client loses its connection before the reply reaches it.
    first.start('agent.prompt', submission('sub_first'), sessionId);
    const racing = second.command('agent.prompt', submission('sub_racing'), sessionId);
    first.close();
    assert.equal((await racing).state, 'rejected');
    await second.waitFor(() => second.frames.some((frame) => frame.type === 'run.settled'), 'the send');
    assert.equal(second.shownSubmissions(), 1);

    // The second client has not caught up with the submission or with the revision Pi published for it.
    const stale = await second.command('agent.prompt', submission('sub_second'), sessionId);
    assert.equal(stale.state, 'rejected');
    assert.deepEqual(stale.details, { surfaceConflict: { submissions: 1, latestRevision: 2 } });

    const again = await connect(daemon.port);
    await again.attach(sessionId);
    const retry = await again.command('agent.prompt', submission('sub_first'), sessionId);
    assert.equal(retry.state, 'completed');
    assert.equal(second.shownSubmissions(), 1);

    second.close();
    again.close();
    await daemon.stop();
    daemon = await startDaemon();
    const later = await connect(daemon.port);
    const snapshot = await later.attach(sessionId);
    assert.equal(snapshot.kind, 'snapshot');
    const afterRestart = await later.command('agent.prompt', submission('sub_first'), sessionId);
    assert.equal(afterRestart.state, 'completed');
    assert.deepEqual(afterRestart.result.payload.data, retry.result.payload.data);
    assert.equal(later.shownSubmissions(), 0);
    later.close();
  } finally {
    await daemon.stop();
    restore();
  }
});

const tableDefinition = {
  schemaVersion: 1,
  title: 'Latency',
  alternative: 'Latency by service.',
  message: {
    version: '1.0',
    createSurface: {
      surfaceId: 'latency',
      catalogId: 'piframe:1',
      components: [
        {
          id: 'root',
          component: 'Table',
          columns: [{ label: 'Service', kind: 'text', total: false }],
          rows: [{ id: 'r1', cells: ['db'] }]
        }
      ]
    }
  }
};

test('E2E: a follow-up with a selection reaches Pi as sent, is checked against the recorded revision', async () => {
  const { home, restore } = isolate('pi-e2e-reference-', 'hello-world');
  const sessionId = 'reference-session';
  const directory = path.join(home, 'agent', 'sessions', 'reference');
  fs.mkdirSync(directory, { recursive: true });
  const messages = [
    { role: 'user', content: 'Show latency', timestamp: 1 },
    {
      role: 'assistant',
      content: [{ type: 'toolCall', id: 'table_call', name: 'ui_render', arguments: tableDefinition }],
      timestamp: 2
    },
    {
      role: 'toolResult',
      toolName: 'ui_render',
      toolCallId: 'table_call',
      content: [{ type: 'text', text: 'ok' }],
      details: { revision: 1, definition: tableDefinition },
      isError: false,
      timestamp: 3
    }
  ];
  fs.writeFileSync(
    path.join(directory, `${sessionId}.jsonl`),
    [
      { type: 'session', version: 3, id: sessionId, cwd: __dirname, timestamp: new Date(0).toISOString() },
      ...messages.map((message, index) => ({
        type: 'message',
        id: `entry_${index}`,
        parentId: index ? `entry_${index - 1}` : null,
        timestamp: new Date(0).toISOString(),
        message
      }))
    ]
      .map((entry) => JSON.stringify(entry))
      .join('\n') + '\n'
  );
  const reference = (cell: string) =>
    `Why is it slow?\n\nReferenced views.\n- "Latency"\n\nPiFrame references: ${JSON.stringify({
      lines: 2,
      references: [
        {
          surfaceId: 'latency',
          revision: 1,
          toolCallId: 'table_call',
          title: 'Latency',
          type: 'native',
          selection: [{ component: 'root', rows: [{ id: 'r1', cells: [cell] }] }]
        }
      ]
    })}`;
  const daemon = await startDaemon();
  try {
    const client = await connect(daemon.port);
    await client.attach(sessionId);
    const forged = await client.command(
      'agent.prompt',
      { text: reference('api'), streamingBehavior: 'followUp', referenceSubmissionId: 'ref_forged' },
      sessionId
    );
    assert.equal(forged.state, 'rejected');
    const sent = await client.command(
      'agent.prompt',
      { text: reference('db'), streamingBehavior: 'followUp', referenceSubmissionId: 'ref_1' },
      sessionId
    );
    assert.equal(sent.state, 'completed');
    await client.waitFor((frame) => frame.type === 'run.settled', 'the run');
    // What Pi was handed, read back from Pi: the accepted text, once, and nothing of the forged one.
    const held = await client.command('session.getEntries', {}, sessionId);
    const users = (
      held.result.payload.data as { entries: { message?: { role?: string; content?: unknown } }[] }
    ).entries
      .map((entry) => entry.message)
      .filter((message) => message?.role === 'user')
      .map((message) => message?.content);
    assert.deepEqual(users.slice(1), [reference('db')]);
    client.close();
  } finally {
    await daemon.stop();
    restore();
  }
});
