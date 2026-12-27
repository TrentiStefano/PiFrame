// Pi sees the revisions the reader saved from an edit (#332, PCP spec "Saving an edited surface"): a worker that is
// already running reads them from the daemon's files, keyed by its session and the entries of its branch.
import { test, type TestContext } from 'node:test';
import * as assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';
import { pathToFileURL } from 'node:url';
import { ensureContextLimitExtension } from '../contextLimitExtension.js';
import { eachCallInItsOwnRun } from './fakes.js';

type Result = { content: { text: string }[]; details?: unknown };
type Tool = { execute(id: string, args: unknown, ...rest: unknown[]): Promise<Result> };
type Published = { revision: number };
type Handler = (event: object, ctx: object) => { messages?: unknown[] } | undefined | void;

function plan(text: string) {
  return {
    schemaVersion: 1,
    title: 'Plan',
    alternative: 'A plan.',
    message: {
      version: '1.0',
      createSurface: {
        surfaceId: 'plan',
        catalogId: 'piframe:1',
        components: [{ id: 'root', component: 'Text', text }]
      }
    }
  };
}

/** A running worker's conversation with one surface; `userSaves` is the daemon keeping an edit meanwhile. */
async function conversation(t: TestContext) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'piframe-user-edit-'));
  t.after(() => {
    Reflect.deleteProperty(globalThis, Symbol.for('piframe:subagent-bridge'));
    fs.rmSync(dir, { recursive: true, force: true, maxRetries: 5, retryDelay: 100 });
  });
  const module: { default: (pi: object) => void } = await import(pathToFileURL(ensureContextLimitExtension(dir)).href);
  const tools = new Map<string, Tool>();
  const hooks = new Map<string, Handler[]>();
  module.default({
    ...eachCallInItsOwnRun(tools),
    on: (name: string, handler: Handler) => hooks.set(name, [...(hooks.get(name) ?? []), handler]),
    registerCommand() {}
  });
  const branch: { id: string; type: 'message'; message: Record<string, unknown> }[] = [];
  const ctx = { sessionManager: { getBranch: () => branch, getSessionId: () => 'sess' } };
  let count = 0;
  const push = (message: Record<string, unknown>) => branch.push({ id: `e${count++}`, type: 'message', message });
  async function call(name: string, args: object) {
    const id = `call-${count}`;
    push({ role: 'assistant', content: [{ type: 'toolCall', id, name, arguments: args }], stopReason: 'toolUse' });
    let result: Result | undefined;
    let failure: unknown;
    try {
      result = await tools.get(name)!.execute(id, args, undefined, undefined, ctx);
    } catch (error) {
      failure = error;
    }
    push({
      role: 'toolResult',
      toolCallId: id,
      toolName: name,
      content: result?.content ?? [{ type: 'text', text: String(failure) }],
      details: result?.details,
      isError: !result
    });
    if (!result) throw failure;
    return result;
  }
  const directory = path.join(
    dir,
    'surfaces',
    createHash('sha256')
      .update(JSON.stringify(['sess']))
      .digest('hex'),
    'edits'
  );
  function userSaves(revision: number, text: string, entryId = branch.at(-1)!.id) {
    fs.mkdirSync(directory, { recursive: true });
    const edit = { toolCallId: `edit_${revision}`, entryId, surfaceId: 'plan', revision, definition: plan(text) };
    fs.writeFileSync(path.join(directory, edit.toolCallId + '.json'), JSON.stringify(edit));
  }
  const inspect = async (args: object = { surfaceId: 'plan' }) => (await call('ui_inspect', args)).content[0]!.text;
  const update = (baseRevision: number, text: string) =>
    call('ui_update', { surfaceId: 'plan', baseRevision, data: [{ id: 'root', fields: { text } }] });
  const emit = (name: string, event: object) => hooks.get(name)!.map((handler) => handler(event, ctx));
  return { call, push, userSaves, inspect, update, emit, branch };
}

const revisionOf = (result: Result) => (result.details as Published).revision;

test('ui_inspect returns the saved edit as the latest revision, marked as the user', async (t) => {
  const { call, userSaves, inspect } = await conversation(t);
  await call('ui_render', plan('from Pi'));
  userSaves(2, 'from the user');
  const read = await inspect();
  assert.match(read, /revision 2 of 2, edited by the user/);
  assert.match(read, /from the user/);
  assert.match(await inspect({}), /revision 2, edited by the user/);
  assert.match(await inspect({ surfaceId: 'plan', revision: 1 }), /revision 1 of 2\./);
});

test('a change based on an older revision is stale, and one based on the edit publishes the next', async (t) => {
  const { call, userSaves, update } = await conversation(t);
  await call('ui_render', plan('from Pi'));
  userSaves(2, 'from the user');
  await assert.rejects(update(1, 'late'), /at revision 2, edited by the user, not 1/);
  assert.equal(revisionOf(await update(2, 'on top')), 3);
});

test('a complete replacement is refused until Pi has read what the user saved', async (t) => {
  const { call, userSaves, inspect } = await conversation(t);
  await call('ui_render', plan('from Pi'));
  userSaves(2, 'from the user');
  await assert.rejects(call('ui_render', plan('over it')), /edited by the user.*ui_inspect/s);
  await inspect();
  assert.equal(revisionOf(await call('ui_render', plan('over it'))), 3);
});

test('an edit of another branch is not seen', async (t) => {
  const { call, userSaves, update } = await conversation(t);
  await call('ui_render', plan('from Pi'));
  userSaves(2, 'elsewhere', 'not-on-this-branch');
  assert.equal(revisionOf(await update(1, 'still current')), 2);
});

test('every run is told which views the user edited', async (t) => {
  const { call, userSaves, emit, update } = await conversation(t);
  const sections: Record<string, string> = {};
  const start = () => emit('before_agent_start', { systemPromptOptions: { sections } });
  await call('ui_render', plan('from Pi'));
  start();
  assert.equal(sections['piframe-surface-edits'], undefined);
  userSaves(2, 'from the user');
  start();
  assert.match(sections['piframe-surface-edits']!, /plan.*revision 2.*ui_inspect/s);
  await update(2, 'on top');
  start();
  assert.equal(sections['piframe-surface-edits'], undefined);
});

test('the context summary of an older definition names the edit as the latest', async (t) => {
  const { call, push, userSaves, emit, branch } = await conversation(t);
  await call('ui_render', plan('long '.repeat(400)));
  userSaves(2, 'from the user');
  push({ role: 'user', content: 'Next' });
  const messages = branch.map((entry) => entry.message);
  const [result] = emit('context_with_system', { messages });
  assert.match(JSON.stringify(result?.messages), /revision 2, edited by the user, is the latest/);
  // Details are not sent to the model; the call's arguments are.
  assert.doesNotMatch(JSON.stringify(result?.messages?.[0]), /long long/);
});
