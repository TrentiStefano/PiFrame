// `ui_visualize` in the emitted worker extension (#324): the contract only. Nothing here or there runs the source.
import { test, type TestContext } from 'node:test';
import * as assert from 'node:assert/strict';
import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';
import { pathToFileURL } from 'node:url';
import { ensureContextLimitExtension } from '../contextLimitExtension.js';

type Result = { content: { text: string }[]; details?: unknown };
type Tool = {
  name: string;
  description: string;
  execute(id: string, args: unknown, ...rest: unknown[]): Promise<Result>;
};

async function tools(t: TestContext, child = false) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'piframe-visual-'));
  t.after(() => {
    Reflect.deleteProperty(globalThis, Symbol.for('piframe:subagent-bridge'));
    fs.rmSync(dir, { recursive: true, force: true });
  });
  const module: { default: (pi: object) => void } = await import(
    pathToFileURL(ensureContextLimitExtension(dir, child)).href
  );
  const registered = new Map<string, Tool>();
  module.default({
    on() {},
    registerCommand() {},
    registerTool(tool: Tool) {
      registered.set(tool.name, tool);
    }
  });
  return registered;
}
async function visualize(t: TestContext) {
  const tool = (await tools(t)).get('ui_visualize');
  assert.ok(tool);
  return tool;
}

const visual = {
  surfaceId: 'orbit',
  kind: 'canvas',
  source: 'onmessage = () => {};',
  data: { planets: [{ name: 'Mercury', radius: 4 }] }
};
const definition = (change: object = {}) => ({
  schemaVersion: 1,
  title: 'Orbit',
  alternative: 'One planet circles a star.',
  visual: { ...visual, ...change }
});

test('a complete visual publishes revision 1 with its definition, and the text alternative is the result', async (t) => {
  for (const kind of ['canvas', 'document']) {
    const result = await (await visualize(t)).execute('call', definition({ kind }));
    assert.equal(result.content[0]?.text, 'Orbit\nOne planet circles a star.');
    assert.deepEqual(result.details, { revision: 1, definition: definition({ kind }) });
  }
});

test('the guidance tells the model to pick canvas, because web and iPhone cannot show a document', async (t) => {
  const tool = await visualize(t);
  assert.match(tool.description, /canvas/);
  assert.match(tool.description, /web.*iPhone.*fallback/s);
});

test('ui_examples gives a canvas and a document visual that validate', async (t) => {
  const registered = await tools(t);
  const example = await registered.get('ui_examples')!.execute('read', {});
  const visuals = JSON.parse(example.content[0]!.text).filter((item: object) => 'visual' in item);
  assert.deepEqual(visuals.map((item: { visual: { kind: string } }) => item.visual.kind).sort(), [
    'canvas',
    'document'
  ]);
  for (const item of visuals) await registered.get('ui_visualize')!.execute('example', item);
});

test('forbidden and malformed payloads are refused with a correction', async (t) => {
  const tool = await visualize(t);
  const deep = (levels: number): object => (levels ? { next: deep(levels - 1) } : {});
  const without = (key: string) => {
    const copy: Record<string, unknown> = { ...visual };
    delete copy[key];
    return { ...definition(), visual: copy };
  };
  const cases: [unknown, RegExp][] = [
    [definition({ kind: 'webgl' }), /kind/],
    [definition({ url: 'https://example.com' }), /extra fields/],
    [{ ...definition(), actions: [] }, /extra fields/],
    [{ ...definition(), schemaVersion: 2 }, /schemaVersion/],
    [definition({ surfaceId: '../x' }), /surfaceId/],
    [without('source'), /source/],
    [without('data'), /data/],
    [definition({ source: '   ' }), /source/],
    [definition({ source: 'a\u0000b' }), /source/i],
    [definition({ source: 'a\ud800b' }), /source/i],
    [definition({ data: [1, 2] }), /data must be an object/],
    [definition({ data: 'x' }), /data must be an object/],
    [definition({ data: deep(40) }), /32 levels/]
  ];
  for (const [input, diagnostic] of cases) await assert.rejects(tool.execute('bad', input), diagnostic);
});

test('source is limited to 1 MiB and data to 2 MiB of UTF-8, counted in bytes', async (t) => {
  const tool = await visualize(t);
  const mebibyte = 1024 * 1024;
  await tool.execute('max', definition({ source: 'x'.repeat(mebibyte) }));
  await assert.rejects(tool.execute('over', definition({ source: 'x'.repeat(mebibyte + 1) })), /source.*1 MiB|1048576/);
  // Half the characters, but three bytes each.
  await assert.rejects(tool.execute('wide', definition({ source: '€'.repeat(mebibyte / 2) })), /source.*1 MiB/);
  await assert.rejects(tool.execute('data', definition({ data: { rows: 'x'.repeat(2 * mebibyte) } })), /data.*2 MiB/);
});

const call = (id: string, name: string) => ({ type: 'toolCall', id, name });
const assistant = (content: object[], stopReason = 'toolUse') => ({
  message: { role: 'assistant', content, stopReason }
});
const result = (toolCallId: string, details: unknown) => ({
  message: { role: 'toolResult', toolCallId, details, isError: false }
});

test('the same surfaceId publishes the next revision, and ui_update cannot patch a visual', async (t) => {
  const registered = await tools(t);
  const branch: object[] = [
    assistant([call('a', 'ui_visualize')]),
    result('a', { revision: 1, definition: definition() })
  ];
  const ctx = { sessionManager: { getBranch: () => branch } };
  const next = await registered
    .get('ui_visualize')!
    .execute('b', definition({ source: 'onmessage = 1;' }), undefined, undefined, ctx);
  assert.equal((next.details as { revision: number }).revision, 2);
  await assert.rejects(
    registered
      .get('ui_update')!
      .execute(
        'c',
        { surfaceId: 'orbit', baseRevision: 1, data: [{ id: 'root', fields: {} }] },
        undefined,
        undefined,
        ctx
      ),
    /custom visual.*ui_visualize/
  );
});

test('a call from a reply that was cut off is refused, even when what arrived is well formed', async (t) => {
  const tool = await visualize(t);
  for (const stopReason of ['length', 'aborted', 'error']) {
    const ctx = { sessionManager: { getBranch: () => [assistant([call('cut', 'ui_visualize')], stopReason)] } };
    await assert.rejects(tool.execute('cut', definition(), undefined, undefined, ctx), /cut off.*complete/i);
  }
});

test('ui_inspect lists a visual and reads its source back', async (t) => {
  const branch = [assistant([call('a', 'ui_visualize')]), result('a', { revision: 1, definition: definition() })];
  const inspect = (await tools(t)).get('ui_inspect')!;
  const read = async (args: object) =>
    (await inspect.execute('i', args, undefined, undefined, { sessionManager: { getBranch: () => branch } }))
      .content[0]!.text;
  assert.match(await read({}), /orbit: "Orbit", custom, revision 1/);
  assert.match(await read({ surfaceId: 'orbit' }), /onmessage = \(\) => \{\};/);
});

test('a replaced visual is left out of later requests and points to ui_inspect', async (t) => {
  type Handler = (event: { messages: object[] }) => { messages: { content: { arguments?: unknown }[] }[] };
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'piframe-visual-context-'));
  t.after(() => {
    Reflect.deleteProperty(globalThis, Symbol.for('piframe:subagent-bridge'));
    fs.rmSync(dir, { recursive: true, force: true });
  });
  const module: { default: (pi: object) => void } = await import(pathToFileURL(ensureContextLimitExtension(dir)).href);
  let context: Handler | undefined;
  module.default({
    on(name: string, handler: Handler) {
      if (name === 'context_with_system') context = handler;
    },
    registerCommand() {},
    registerTool() {}
  });
  const long = definition({ source: '// orbit\n'.repeat(400) });
  const turn = (id: string, args: object, revision: number) => [
    { role: 'user', content: 'Draw it' },
    { role: 'assistant', content: [{ type: 'toolCall', id, name: 'ui_visualize', arguments: args }] },
    { role: 'toolResult', toolCallId: id, content: [], details: { revision, definition: args }, isError: false }
  ];
  const sent = context!({
    messages: [...turn('a', long, 1), ...turn('b', definition(), 2), { role: 'user', content: 'Thanks' }]
  });
  assert.match(JSON.stringify(sent.messages[1]!.content[0]!.arguments), /custom surface.*Orbit.*ui_inspect/);
  assert.deepEqual(sent.messages[4]!.content[0]!.arguments, definition());
});

test('subagents get no ui_visualize', async (t) => {
  assert.equal((await tools(t, true)).has('ui_visualize'), false);
});

const libraries = ['d3', 'chartjs', 'mermaid', 'three', 'katex'];

test('a visual names libraries from a closed list, and one saved without the field still publishes', async (t) => {
  const tool = await visualize(t);
  const result = await tool.execute('all', definition({ kind: 'document', libraries }));
  assert.deepEqual(result.details, { revision: 1, definition: definition({ kind: 'document', libraries }) });
  await tool.execute('canvas', definition({ libraries: ['d3', 'chartjs', 'three'] }));
  await tool.execute('none', definition({ libraries: [] }));
  await tool.execute('old', definition());
});

test('unknown, addressed, versioned and repeated library names are refused with a correction', async (t) => {
  const tool = await visualize(t);
  const cases: [unknown, RegExp][] = [
    [['lodash'], /libraries\[0\].*d3.*chartjs.*mermaid.*three.*katex/],
    [['https://cdn.example/d3.js'], /libraries\[0\].*d3/],
    [['d3@6'], /libraries\[0\]/],
    [['../d3'], /libraries\[0\]/],
    [['d3', 'd3'], /libraries names d3 twice/],
    ['d3', /libraries/]
  ];
  for (const [names, diagnostic] of cases)
    await assert.rejects(tool.execute('bad', definition({ kind: 'document', libraries: names })), diagnostic);
});

test('mermaid and katex need a document, and a canvas is told so', async (t) => {
  const tool = await visualize(t);
  for (const name of ['mermaid', 'katex'])
    await assert.rejects(tool.execute('bad', definition({ libraries: [name] })), new RegExp(`${name}.*kind document`));
});

test('the declaration only names the list; ui_examples gives a working example per library on demand', async (t) => {
  const registered = await tools(t);
  const description = registered.get('ui_visualize')!.description;
  for (const name of libraries) assert.match(description, new RegExp(name));
  const read = async (components: string[]) =>
    (await registered.get('ui_examples')!.execute('read', { components })).content[0]!.text;
  for (const name of libraries) {
    const example = JSON.parse(await read([name]));
    assert.deepEqual(example.visual.libraries, [name]);
    await registered.get('ui_visualize')!.execute('example', example);
  }
  // The full set of examples does not grow with them.
  const all = JSON.parse((await registered.get('ui_examples')!.execute('all', {})).content[0]!.text);
  assert.equal(all.filter((item: { visual?: { libraries?: string[] } }) => item.visual?.libraries).length, 0);
});
