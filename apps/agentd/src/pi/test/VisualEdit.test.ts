// Changing a custom visual without sending it again (#328): exact edits of its source and a replacement of its data.
import { test, type TestContext } from 'node:test';
import * as assert from 'node:assert/strict';
import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';
import { pathToFileURL } from 'node:url';
import { ensureContextLimitExtension } from '../contextLimitExtension.js';

type Result = { content: { text: string }[]; details?: unknown };
type Tool = { execute(id: string, args: unknown, ...rest: unknown[]): Promise<Result> };
type Published = { revision: number; definition: { title: string; visual: Record<string, unknown> } };

const source = 'const speed = 1;\nconst colour = "red";\nconst again = 1;';
const definition = {
  schemaVersion: 1,
  title: 'Orbit',
  alternative: 'One planet circles a star.',
  visual: { surfaceId: 'orbit', kind: 'canvas', libraries: ['d3'], source, data: { period: 4 } }
};

/** A conversation with one visual, and its tools as a restarted worker would load them. */
async function conversation(t: TestContext) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'piframe-visual-edit-'));
  t.after(() => {
    Reflect.deleteProperty(globalThis, Symbol.for('piframe:subagent-bridge'));
    fs.rmSync(dir, { recursive: true, force: true, maxRetries: 5, retryDelay: 100 });
  });
  const module: { default: (pi: object) => void } = await import(pathToFileURL(ensureContextLimitExtension(dir)).href);
  const tools = new Map<string, Tool>();
  module.default({
    on() {},
    registerCommand() {},
    registerTool: (tool: Tool & { name: string }) => tools.set(tool.name, tool)
  });
  const branch: object[] = [];
  const ctx = { sessionManager: { getBranch: () => branch } };
  let count = 0;
  async function call(name: string, args: object, stopReason = 'toolUse') {
    const id = `call-${count++}`;
    branch.push({
      message: { role: 'assistant', content: [{ type: 'toolCall', id, name, arguments: args }], stopReason }
    });
    let result: Result | undefined;
    let failure: unknown;
    try {
      result = await tools.get(name)!.execute(id, args, undefined, undefined, ctx);
    } catch (error) {
      failure = error;
    }
    branch.push({
      message: {
        role: 'toolResult',
        toolCallId: id,
        toolName: name,
        content: result?.content ?? [{ type: 'text', text: String(failure) }],
        details: result?.details,
        isError: !result
      }
    });
    if (!result) throw failure;
    return result.details as Published;
  }
  await call('ui_visualize', definition);
  const update = (change: object) => call('ui_update', { surfaceId: 'orbit', baseRevision: 1, ...change });
  const inspect = async (args: object) =>
    (await tools.get('ui_inspect')!.execute('i', args, undefined, undefined, ctx)).content[0]!.text;
  return { call, update, inspect };
}

const edit = (oldText: string, newText: string) => ({ oldText, newText });

test('exact edits and new data publish a complete next revision and keep everything else', async (t) => {
  const { update, call } = await conversation(t);
  const next = await update({
    edits: [edit('const speed = 1;', 'const speed = 2;'), edit('"red"', '"$&"')],
    visualData: { period: 8 }
  });
  assert.equal(next.revision, 2);
  assert.deepEqual(next.definition, {
    ...definition,
    visual: {
      ...definition.visual,
      source: 'const speed = 2;\nconst colour = "$&";\nconst again = 1;',
      data: { period: 8 }
    }
  });
  // Edits follow one another, and the next update starts from the published result.
  const third = await call('ui_update', {
    surfaceId: 'orbit',
    baseRevision: 2,
    title: 'Faster orbit',
    edits: [edit('speed = 2', 'speed = 3'), edit('speed = 3', 'speed = 4')]
  });
  assert.equal(third.revision, 3);
  assert.equal(third.definition.title, 'Faster orbit');
  assert.match(String(third.definition.visual.source), /speed = 4/);
  assert.deepEqual(third.definition.visual.data, { period: 8 });
  const dataOnly = await call('ui_update', { surfaceId: 'orbit', baseRevision: 3, visualData: { period: 1 } });
  assert.equal(dataOnly.definition.visual.source, third.definition.visual.source);
});

test('a refused change says what to do and leaves the earlier revision current', async (t) => {
  const { update, call, inspect } = await conversation(t);
  const mebibyte = 1024 * 1024;
  const cases: [object, RegExp][] = [
    [{ baseRevision: 7, edits: [edit('speed', 'pace')] }, /is at revision 1, not 7/],
    [{ edits: [edit('velocity', 'pace')] }, /edits\[0\]\.oldText is not in the source.*ui_inspect/],
    [{ edits: [edit('speed', 'pace'), edit(' = 1;', ' = 2;')] }, /edits\[1\]\.oldText occurs more than once/],
    [{ edits: [edit('', 'pace')] }, /edits/],
    [{ edits: [] }, /edits/],
    [{ edits: [{ oldText: 'speed' }] }, /edits/],
    [{ edits: 'speed' }, /edits/],
    [{ visualData: [1] }, /data/],
    [{ edits: [edit('const speed', 'x'.repeat(mebibyte))] }, /source.*1 MiB/],
    [{ visualData: { rows: 'x'.repeat(2 * mebibyte) } }, /data.*2 MiB/],
    [{ edits: [edit(source, ' ')] }, /source/],
    [{ edits: [edit('speed', 'a\u0000')] }, /NUL/],
    [{ title: '   ', visualData: {} }, /title/],
    [{ data: [{ id: 'root', fields: {} }] }, /custom visual.*edits.*visualData.*ui_visualize/],
    [{ definition: {} }, /custom visual/],
    [{ title: 'Only a title' }, /edits.*visualData/]
  ];
  for (const [change, diagnostic] of cases)
    await assert.rejects(update(change), (error: Error) => {
      assert.match(error.message, diagnostic);
      assert.ok(error.message.length < 600, 'a short refusal');
      return true;
    });
  assert.match(await inspect({ surfaceId: 'orbit' }), /revision 1 of 1/);
  assert.equal((await call('ui_update', { surfaceId: 'orbit', baseRevision: 1, visualData: {} })).revision, 2);
});

test('text edits are not offered to a native surface', async (t) => {
  const { call } = await conversation(t);
  await call('ui_render', {
    schemaVersion: 1,
    title: 'Note',
    alternative: 'A note.',
    message: {
      version: '1.0',
      createSurface: {
        surfaceId: 'note',
        catalogId: 'piframe:1',
        components: [{ id: 'root', component: 'Text', text: 'Hi' }]
      }
    }
  });
  await assert.rejects(
    call('ui_update', { surfaceId: 'note', baseRevision: 1, edits: [edit('Hi', 'Ho')] }),
    /not a custom visual/
  );
});

test('an edit from a reply that was cut off is refused', async (t) => {
  const { call } = await conversation(t);
  await assert.rejects(
    call('ui_update', { surfaceId: 'orbit', baseRevision: 1, edits: [edit('"red"', '"blue"')] }, 'length'),
    /cut off/
  );
});

test('ui_inspect gives an older visual as it can be edited: the source as written, and the base revision', async (t) => {
  const { update, inspect } = await conversation(t);
  await update({ edits: [edit('"red"', '"blue"')] });
  const read = await inspect({ surfaceId: 'orbit', revision: 1 });
  assert.match(read, /revision 1 of 2/);
  assert.match(read, /baseRevision 2/);
  assert.ok(read.includes(source), 'the source is not escaped');
  assert.ok(read.includes('{"period":4}'));
});
