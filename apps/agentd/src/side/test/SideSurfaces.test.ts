// Generated surfaces in side conversations (#337, ADR 0021): PiFrame's own rendering tools and nothing else new, views
// that live only as long as the conversation, and no way to change the main session.
import test from 'node:test';
import * as assert from 'node:assert/strict';
import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';
import { createHash } from 'node:crypto';
import { pathToFileURL } from 'node:url';

import { ensureSideSurfaceExtension } from '../sideSurfaceExtension.js';
import { ensureContextLimitExtension } from '../../pi/contextLimitExtension.js';
import { listSurfaces } from '../../sessions/surfaceIndex.js';
import { errorCode, errorMessage } from '../../errors/errors.js';
import type { PiEvent } from '../../pi/piCommands.js';
import type { PcpCommandType } from '@piframe/pcp-ts';
import {
  at,
  commandEnvelope,
  fakeConnection,
  parseSent,
  type SentMessage
} from '../../commands/test/fakes.js';
import { createSideTestContext } from './fakes.js';

const home = fs.mkdtempSync(path.join(os.tmpdir(), 'piframe-side-surfaces-'));
const previousHome = process.env.PI_FRAME_HOME;
process.env.PI_FRAME_HOME = home;
test.after(() => {
  if (previousHome === undefined) delete process.env.PI_FRAME_HOME;
  else process.env.PI_FRAME_HOME = previousHome;
  fs.rmSync(home, { recursive: true, force: true, maxRetries: 5, retryDelay: 100 });
});

function native(text: string, surfaceId = 'plan') {
  return {
    schemaVersion: 1,
    title: 'Plan',
    alternative: `Plan: ${text}`,
    message: {
      version: '1.0',
      createSurface: { surfaceId, catalogId: 'piframe:1', components: [{ id: 'root', component: 'Text', text }] }
    }
  };
}

const mainHistory = [
  { id: 'u-1', role: 'user', content: 'Plan it' },
  {
    id: 'a-1',
    role: 'assistant',
    content: [{ type: 'toolCall', id: 'call-main', name: 'ui_render', arguments: native('main'), surfaceRevision: 1 }]
  },
  {
    id: 'r-1',
    role: 'toolResult',
    toolName: 'ui_render',
    toolCallId: 'call-main',
    content: [{ type: 'text', text: 'ok' }],
    details: { revision: 1, definition: native('main') }
  }
];

/** What a side worker streams when it draws the view `plan`, the ID the main session also uses. */
function sideView(): PiEvent[] {
  const definition = native('side');
  const result = { content: [{ type: 'text', text: 'ok' }], details: { revision: 1, definition } };
  return [
    { type: 'agent_start' },
    { type: 'message_end', message: { role: 'assistant', content: [] } },
    { type: 'tool_execution_start', toolName: 'ui_render', toolCallId: 'call-side', args: definition },
    { type: 'tool_execution_end', toolName: 'ui_render', toolCallId: 'call-side', result, isError: false },
    { type: 'agent_settled' }
  ] as PiEvent[];
}

async function until(condition: () => boolean): Promise<void> {
  for (let turn = 0; turn < 500 && !condition(); turn += 1) await new Promise((resolve) => setTimeout(resolve, 2));
  assert.ok(condition(), 'condition not reached');
}

/** Every file under [directory], by path, except the side worker's own runtime files. */
function files(directory: string, root = directory): Record<string, string> {
  const found: Record<string, string> = {};
  for (const entry of fs.readdirSync(directory, { withFileTypes: true })) {
    const file = path.join(directory, entry.name);
    const name = path.relative(root, file).split(path.sep).join('/');
    if (name === 'runtime/side' || name === 'runtime/side-surfaces.mjs') continue;
    if (entry.isDirectory()) Object.assign(found, files(file, root));
    else found[name] = createHash('sha256').update(fs.readFileSync(file)).digest('hex');
  }
  return found;
}

async function mainWithSideView(extra: { idleTimeoutMs?: number } = {}) {
  const ctx = createSideTestContext(extra);
  const parent = await ctx.sessionRegistry.createSession({ cwd: ctx.tmpBaseDir, name: 'Main' });
  parent.restoreTranscript(structuredClone(mainHistory));
  const sessionFile = path.join(ctx.tmpBaseDir, 'main.jsonl');
  fs.writeFileSync(sessionFile, mainHistory.map((entry) => JSON.stringify(entry)).join('\n') + '\n');
  parent.sessionFile = sessionFile;
  const { sideId } = await ctx.sideManager.open({ parentSessionId: parent.id, conn: ctx.conn });
  const transport = ctx.fakeTransports[0]!;
  const draw = async () => {
    for (const event of sideView()) transport.pushEvent(event);
    await until(() => ctx.sideManager.getSide(sideId)!.eventsBuffer.some((event) => event.type === 'run.settled'));
  };
  return { ctx, parent, sideId, transport, draw };
}

test('a side view leaves the main entries, journal, snapshot and files byte-identical', async () => {
  const ctx = createSideTestContext();
  const parent = await ctx.sessionRegistry.createSession({ cwd: ctx.tmpBaseDir, name: 'Main' });
  try {
    parent.restoreTranscript(structuredClone(mainHistory));
    const sessionFile = path.join(ctx.tmpBaseDir, 'main.jsonl');
    fs.writeFileSync(sessionFile, mainHistory.map((entry) => JSON.stringify(entry)).join('\n') + '\n');
    parent.sessionFile = sessionFile;
    const seen = () => ({
      entries: JSON.stringify(parent.entries),
      seq: parent.journal.currentSeq,
      snapshot: JSON.stringify(parent.getSnapshot()),
      surfaces: JSON.stringify(listSurfaces(parent.entries)),
      disk: files(ctx.tmpBaseDir),
      store: files(home)
    });
    // The main session's journal file appears on its own, shortly after the session is made.
    await until(() => fs.existsSync(path.join(home, 'journal', parent.id, 'events.jsonl')));
    const before = seen();

    const { sideId } = await ctx.sideManager.open({ parentSessionId: parent.id, conn: ctx.conn });
    for (const event of sideView()) ctx.fakeTransports[0]!.pushEvent(event);
    await until(() => ctx.sideManager.getSide(sideId)!.eventsBuffer.some((event) => event.type === 'run.settled'));

    const drawn = ctx.sideManager.getSide(sideId)!.eventsBuffer;
    assert.ok(drawn.some((event) => event.type === 'tool.completed'));
    assert.deepEqual(seen(), before);
    await ctx.sideManager.close(sideId, 'user');
    assert.deepEqual(seen(), before);
  } finally {
    ctx.cleanup();
  }
});

const endings: Array<[string, (made: Awaited<ReturnType<typeof mainWithSideView>>) => Promise<unknown>]> = [
  ['closed', ({ ctx, sideId }) => ctx.sideManager.close(sideId, 'user')],
  ['its parent is closed', ({ ctx, parent }) => ctx.sideManager.onParentSessionClosed(parent.id)],
  ['the daemon stops', ({ ctx }) => ctx.sideManager.dispose()]
];

for (const [name, end] of endings) {
  test(`a side view is gone when the conversation is ${name}`, async () => {
    const made = await mainWithSideView();
    const { ctx, sideId, draw } = made;
    try {
      await draw();
      await end(made);

      assert.equal(ctx.sideManager.getSide(sideId), undefined);
      assert.equal(ctx.sideManager.hasStream(sideId), false);
      assert.equal(ctx.sideManager.getActiveCount(), 0);
      await assert.rejects(ctx.sideManager.handleAttach(sideId, ctx.conn), (error: unknown) => {
        return errorCode(error) === 'SIDE_NOT_FOUND';
      });
    } finally {
      ctx.cleanup();
    }
  });
}

test('a side view is gone when the conversation expires', async () => {
  const made = await mainWithSideView({ idleTimeoutMs: 40 });
  const { ctx, sideId, draw } = made;
  try {
    await draw();
    await until(() => ctx.sideManager.getSide(sideId) === undefined);
    assert.equal(ctx.sideManager.hasStream(sideId), false);
  } finally {
    ctx.cleanup();
  }
});

const refused: Array<[string, string[] | null, RegExp]> = [
  ['the custom visual tool', ['read', 'ui_render', 'ui_visualize'], /"ui_visualize"/],
  ['the inspection tool', ['read', 'ui_inspect'], /"ui_inspect"/],
  ['a writing tool', ['read', 'write'], /"write"/],
  ['an MCP tool', ['read', 'mcp__files__read'], /"mcp__files__read"/],
  ['no report at all', null, /did not report/]
];

for (const [name, reported, message] of refused) {
  test(`a side worker is refused for ${name}`, async () => {
    const ctx = createSideTestContext({ reportedTools: reported, toolReportTimeoutMs: 50 });
    try {
      const parent = await ctx.sessionRegistry.createSession({ cwd: ctx.tmpBaseDir, name: 'Main' });
      await assert.rejects(ctx.sideManager.open({ parentSessionId: parent.id }), (error: unknown) => {
        assert.equal(errorCode(error), 'SIDE_UNSAFE_TOOLS');
        assert.match(String(errorMessage(error)), message);
        return true;
      });
      assert.equal(ctx.fakeTransports[0]!.stopCalls.length, 1);
      assert.equal(ctx.sideManager.getActiveCount(), 0);
    } finally {
      ctx.cleanup();
    }
  });
}

interface Extension {
  tools: string[];
  events: string[];
  commands: string[];
  statuses: Array<[string, string]>;
  active: string[];
}

/** Loads the side extension file into a stand-in for Pi's extension API and starts a session. */
async function load(baseDir: string, branch: unknown[] = []): Promise<Extension & { run: () => void }> {
  const file = ensureSideSurfaceExtension(baseDir);
  const module = (await import(`${pathToFileURL(file).href}?${Math.random()}`)) as { default: (pi: object) => void };
  const tools: string[] = [];
  const commands: string[] = [];
  const statuses: Array<[string, string]> = [];
  const handlers = new Map<string, Array<(event: object, ctx: object) => void>>();
  let active: string[] = [];
  module.default({
    registerTool: (tool: { name: string }) => {
      tools.push(tool.name);
      active.push(tool.name);
    },
    registerCommand: (name: string) => commands.push(name),
    on: (event: string, handler: (event: object, ctx: object) => void) =>
      handlers.set(event, [...(handlers.get(event) ?? []), handler]),
    getActiveTools: () => active,
    setActiveTools: (names: string[]) => (active = names),
    getAllTools: () => ['read', ...tools].map((name) => ({ name }))
  });
  const ctx = {
    sessionManager: { getBranch: () => branch },
    ui: { setStatus: (key: string, text: string) => statuses.push([key, text]) }
  };
  const emit = (name: string) => handlers.get(name)?.forEach((handler) => handler({}, ctx));
  emit('session_start');
  return {
    tools,
    events: [...handlers.keys()].sort(),
    commands,
    statuses,
    get active() {
      return active;
    },
    run: () => emit('before_agent_start')
  };
}

const preferences = (generation: string) =>
  fs.writeFileSync(path.join(home, 'surface-preferences.json'), JSON.stringify({ generation }));

test('the side extension registers three rendering tools, reports them and nothing else', async () => {
  preferences('automatic');
  const loaded = await load(home);

  assert.deepEqual(loaded.tools, ['ui_examples', 'ui_render', 'ui_update']);
  // No command a side message could type, and no hook on tool calls, context or failures.
  assert.deepEqual(loaded.commands, []);
  assert.deepEqual(loaded.events, ['before_agent_start', 'session_start']);
  assert.deepEqual(loaded.statuses, [['piframe-side-tools', JSON.stringify(['read', ...loaded.tools])]]);
});

test('the generation preference applies to the side worker', async () => {
  preferences('off');
  const off = await load(home);
  assert.deepEqual(off.tools, []);

  preferences('automatic');
  off.run();
  assert.deepEqual(off.active, ['ui_examples', 'ui_render', 'ui_update']);

  preferences('off');
  off.run();
  assert.deepEqual(off.active, []);
  preferences('automatic');
});

test('the side extension keeps the source free of the store, repair and custom visuals', () => {
  const source = fs.readFileSync(ensureSideSurfaceExtension(home), 'utf8');
  for (const absent of ['readdirSync', 'piframeSurfaceEditBranch', 'piframeSurfaceRepair', 'piframeVisualTool'])
    assert.ok(!source.includes(absent), absent);
});

test('subagents and workflows get no rendering tools', async () => {
  const child = fs.readFileSync(ensureContextLimitExtension(home, true), 'utf8');
  assert.ok(!child.includes('ui_render'));

  // A worker a subagent or workflow started carries its environment, whatever file it loads.
  process.env.PI_SUBAGENT_CHILD = '1';
  try {
    assert.deepEqual((await load(home)).tools, []);
  } finally {
    delete process.env.PI_SUBAGENT_CHILD;
  }
});

test("a side conversation's own question refuses references to views", async () => {
  const { ctx, parent, sideId, transport } = await mainWithSideView();
  try {
    const text = `Look.\n\nPiFrame references: ${JSON.stringify({
      references: [{ surfaceId: 'plan', revision: 1, toolCallId: 'call-main', title: 'Plan', type: 'native' }]
    })}`;
    const refusedReference = (error: unknown) => errorCode(error) === 'COMMAND_REJECTED';
    await assert.rejects(ctx.sideManager.prompt(sideId, text), refusedReference);
    await assert.rejects(ctx.sideManager.open({ parentSessionId: parent.id, question: text }), refusedReference);
    assert.ok(!transport.sentCommands.some((command) => command.command === 'prompt'));
  } finally {
    await ctx.sideManager.dispose();
    ctx.cleanup();
  }
});

test('the daemon refuses every surface command sent for a side conversation', async () => {
  const made = await mainWithSideView();
  const { ctx, sideId, draw } = made;
  try {
    await draw();
    const sent: SentMessage[] = [];
    const conn = fakeConnection({ id: 'hostile', send: (message) => sent.push(parseSent(message)) > 0 });
    const form = {
      surfaceId: 'plan',
      revision: 1,
      toolCallId: 'call-side',
      values: {},
      submissionId: 'one'
    };
    const commands: Array<[PcpCommandType, Record<string, unknown>]> = [
      ['session.saveSurface', { surfaceId: 'plan', baseRevision: 1, definition: native('forged') }],
      ['session.listSurfaces', {}],
      ['session.getSurface', { toolCallId: 'call-side', revision: 1 }],
      ['surface.validate', { definition: native('x') }],
      ['surface.reportFailure', { surfaceId: 'plan', revision: 1, toolCallId: 'call-side', reason: 'error' }],
      ['agent.prompt', { text: 'Do it', surface: form }],
      ['agent.steer', { text: 'Do it' }],
      ['agent.followUp', { text: 'Do it' }],
      ['session.pin', { entryId: 'u-1' }],
      ['session.fork', {}]
    ];
    for (const [index, [type, payload]] of commands.entries()) {
      sent.length = 0;
      await ctx.dispatcher.handle(
        conn,
        commandEnvelope(type, payload, { id: `h${index}`, commandId: `hostile_${index}`, sessionId: sideId })
      );
      const error = sent.find((message) => message.kind === 'error');
      assert.equal(at(error, 'payload', 'code'), 'SIDE_STREAM_READ_ONLY', type);
    }
  } finally {
    await ctx.sideManager.dispose();
    ctx.cleanup();
  }
});
