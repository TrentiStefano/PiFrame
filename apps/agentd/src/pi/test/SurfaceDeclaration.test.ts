// What the surface tools declare to the model in every request, and what their execute() enforces instead (#323).
import { test, type TestContext } from 'node:test';
import * as assert from 'node:assert/strict';
import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';
import { pathToFileURL } from 'node:url';
import { surfaceSchema, type SurfaceDefinition } from '@piframe/pcp-ts';
import { ensureContextLimitExtension } from '../contextLimitExtension.js';
import { eachCallInItsOwnRun } from './fakes.js';

/** Characters all ui_* declarations may add to every request. Raise it only with a measured reason. */
const DECLARATION_BUDGET = 12_000;

type Result = { content: { text: string }[] };
type Tool = {
  name: string;
  description: string;
  parameters: object;
  execute(id: string, args: unknown, ...rest: unknown[]): Promise<Result>;
};
async function tools(t: TestContext) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'piframe-declaration-'));
  t.after(() => {
    Reflect.deleteProperty(globalThis, Symbol.for('piframe:subagent-bridge'));
    fs.rmSync(dir, { recursive: true, force: true });
  });
  const module: { default: (pi: object) => void } = await import(pathToFileURL(ensureContextLimitExtension(dir)).href);
  const registered = new Map<string, Tool>();
  module.default({
    registerCommand() {},
    ...eachCallInItsOwnRun(registered)
  });
  return (name: string) => registered.get(name)!;
}
const declared = (tool: Tool) =>
  JSON.stringify({ name: tool.name, description: tool.description, parameters: tool.parameters });

const fixtures: {
  valid: SurfaceDefinition;
  incompatible: unknown;
  charts: SurfaceDefinition;
  rejectedCharts: { reason: string; chart: object }[];
  review: SurfaceDefinition;
  rejectedReviews: { reason: string; component: object }[];
  diagrams: SurfaceDefinition;
  rejectedDiagrams: { reason: string; component: object }[];
} = JSON.parse(
  fs.readFileSync(new URL('../../../../../packages/pcp-spec/fixtures/surfaces.json', import.meta.url), 'utf8')
);
const catalog = surfaceSchema.properties.message.properties.createSurface.properties.components.items.oneOf;
const withComponents = (base: SurfaceDefinition, components: object[]) => ({
  ...base,
  message: { ...base.message, createSurface: { ...base.message.createSurface, components } }
});

test('the ui_* declarations stay within their budget and are the same in every worker', async (t) => {
  const first = await tools(t);
  const second = await tools(t);
  const names = ['ui_examples', 'ui_render', 'ui_update', 'ui_inspect', 'ui_visualize'];
  const size = names.reduce((total, name) => total + declared(first(name)).length, 0);
  assert.ok(size <= DECLARATION_BUDGET, `ui_* declarations are ${size} characters`);
  for (const name of names) assert.equal(declared(first(name)), declared(second(name)));
  assert.doesNotMatch(declared(first('ui_update')), /PieChart|FileTree/, 'ui_update does not repeat the catalog');
});

test('ui_render still names every component, field and allowed value of the catalog', async (t) => {
  const render = declared((await tools(t))('ui_render'));
  for (const option of catalog) {
    const name = option.properties.component.const;
    const line = new RegExp(`${name}\\b[^\\\\]*`).exec(render.slice(render.indexOf('\\n' + name)))?.[0] ?? '';
    for (const field of Object.keys(option.properties).filter((key) => key !== 'id' && key !== 'component'))
      assert.match(line, new RegExp(`\\b${field}\\b`), `${name}.${field}`);
  }
  for (const value of ['neutral', 'branch', 'stacked', 'donut', 'renamed', 'diamond', 'upcoming', 'submit', 'reset'])
    assert.ok(render.includes(value), value);
});

test('ui_examples gives the exact shape of named components on demand', async (t) => {
  const examples = (await tools(t))('ui_examples');
  const exact = await examples.execute('read', { components: ['Slider', 'Nope'] });
  assert.match(exact.content[0]!.text, /"component":\{"const":"Slider"\}.*"minimum":-1000/);
  assert.match(exact.content[0]!.text, /No component Nope/);
});

/** Each invalid fixture as a whole definition. */
function invalid(): [string, unknown][] {
  return [
    ['incompatible', fixtures.incompatible],
    ...fixtures.rejectedCharts.map(({ reason, chart }): [string, unknown] => [
      reason,
      withComponents(fixtures.charts, [chart])
    ]),
    ...fixtures.rejectedReviews.map(({ reason, component }): [string, unknown] => [
      reason,
      withComponents(fixtures.review, [component])
    ]),
    ...fixtures.rejectedDiagrams.map(({ reason, component }): [string, unknown] => [
      reason,
      withComponents(fixtures.diagrams, [component])
    ])
  ];
}

test('every invalid fixture is refused by ui_render, a full ui_update and a patch', async (t) => {
  const tool = await tools(t);
  await tool('ui_render').execute('base', fixtures.valid);
  const { surfaceId } = fixtures.valid.message.createSurface;
  const call = { role: 'assistant', content: [{ type: 'toolCall', id: 'base', name: 'ui_render' }] };
  const ctx = { sessionManager: { getBranch: () => [{ message: call }] } };
  const update = (change: object) =>
    tool('ui_update').execute('change', { surfaceId, baseRevision: 1, ...change }, undefined, undefined, ctx);
  const cases = invalid();
  assert.ok(cases.length > 40);
  for (const [reason, definition] of cases) {
    const refusal = (error: Error) => error.message.length < 700;
    await assert.rejects(tool('ui_render').execute('bad', definition), refusal, 'render: ' + reason);
    const own = structuredClone(definition) as SurfaceDefinition;
    own.message.createSurface.surfaceId = surfaceId;
    await assert.rejects(update({ definition: own }), refusal, 'definition: ' + reason);
    // The same components as a patch on the recorded surface.
    if (reason !== 'incompatible')
      await assert.rejects(update({ components: own.message.createSurface.components }), refusal, 'patch: ' + reason);
  }
  for (const change of [
    { data: {} },
    { data: [] },
    { data: [{ id: 'root' }] },
    { data: [{ id: 'root', fields: 'text' }] },
    { data: [{ id: 'root', fields: {}, extra: 1 }] },
    { data: [{ id: 'root', fields: JSON.parse('{"__proto__":{"x":1}}') }] },
    { components: [] },
    { components: [null] },
    { components: 'root' },
    { definition: 'x' }
  ])
    await assert.rejects(update(change), /ui_update\.(data|components|definition)/, JSON.stringify(change));
});

test('a refusal names the component, the property and what it expects', async (t) => {
  const render = (await tools(t))('ui_render');
  const refused = (component: object) => render.execute('bad', withComponents(fixtures.valid, [component]));
  await assert.rejects(refused({ id: 'root', component: 'Slider', label: 'Size' }), {
    message: /components\[0\]\.value is missing; expected int -1000\.\.1000 \(Slider "root"\)/
  });
  await assert.rejects(refused({ id: 'root', component: 'Badge', text: 'x', tone: 'loud' }), {
    message: /tone.*neutral\|info.*\(Badge "root"\)/
  });
  await assert.rejects(refused({ id: 'root', component: 'Text', text: 'x', colour: 'red' }), {
    message: /extra fields: colour.*Allowed: id, component, text.*\(Text "root"\)/
  });
  await assert.rejects(refused({ id: 'x'.repeat(5000), component: 'Y'.repeat(5000) }), (error: Error) => {
    return /component is unsupported.*Column/.test(error.message) && error.message.length < 700;
  });
  // Every component refuses when its own fields are left out.
  for (const option of catalog) {
    const name = option.properties.component.const;
    if (Object.keys(option.properties).length > 2)
      await assert.rejects(refused({ id: 'root', component: name }), new RegExp(`is missing.*\\(${name} "root"\\)`));
  }
});
