import { test, type TestContext } from 'node:test';
import * as assert from 'node:assert/strict';
import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';
import { pathToFileURL } from 'node:url';
import { type SurfaceDefinition } from '@piframe/pcp-ts';
import { ensureContextLimitExtension } from '../contextLimitExtension.js';

type Tool = { name: string; execute(id: string, args: unknown): Promise<{ content: { text: string }[] }> };
async function tools(t: TestContext, child = false) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'piframe-render-'));
  t.after(() => {
    Reflect.deleteProperty(globalThis, Symbol.for('piframe:subagent-bridge'));
  });
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const file = ensureContextLimitExtension(dir, child);
  const module: { default: (pi: object) => void } = await import(pathToFileURL(file).href);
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
const fixtures: { valid: SurfaceDefinition; incompatible: unknown; dashboard: SurfaceDefinition } = JSON.parse(
  fs.readFileSync(new URL('../../../../../packages/pcp-spec/fixtures/surfaces.json', import.meta.url), 'utf8')
);

test('main worker offers on-demand examples and returns a readable tool result', async (t) => {
  const registered = await tools(t);
  const render = registered.get('ui_render');
  const examples = registered.get('ui_examples');
  assert.ok(render && examples);
  const result = await render.execute('call', fixtures.valid);
  assert.equal(result.content[0]?.text, 'Request path\nRepeated reads bypass storage on a cache hit.');
  const example = await examples.execute('read', {});
  for (const args of JSON.parse(example.content[0]!.text)) await render.execute('example', args);
});
test('ui_render rejects incompatible, unsafe and oversized definitions with a correction', async (t) => {
  const render = (await tools(t)).get('ui_render');
  assert.ok(render);
  const valid = fixtures.valid;
  const tree = (...components: object[]) => ({
    ...valid,
    message: { ...valid.message, createSurface: { ...valid.message.createSurface, components } }
  });
  const column = (id: string, ...children: string[]) => ({ id, component: 'Column', children });
  const text = (id: string, value = 'ok') => ({ id, component: 'Text', text: value });
  const cases: [unknown, RegExp][] = [
    [fixtures.incompatible, /version.*1.0/i],
    [{ ...valid, title: ' ' }, /title/],
    [tree({ id: 'root', component: 'Script' }), /component/],
    [tree(column('root', 'root')), /cycle/i],
    [tree(column('root', 'missing')), /missing/],
    [tree(text('root'), text('root')), /duplicate/i],
    [tree(text('root'), text('orphan')), /unreachable/i],
    [tree(...Array.from({ length: 201 }, (_, i) => text('a' + i))), /200/],
    [tree(...Array.from({ length: 20 }, (_, i) => column(i ? 'a' + i : 'root', 'a' + (i + 1))), text('a20')), /20/],
    [tree(...Array.from({ length: 140 }, (_, i) => text('a' + i, 'x'.repeat(16000)))), /2 MiB/]
  ];
  for (const [input, diagnostic] of cases) await assert.rejects(render.execute('bad', input), diagnostic);
});
test('ui_render accepts a nested catalog tree and rejects unsafe images', async (t) => {
  const render = (await tools(t)).get('ui_render');
  assert.ok(render);
  const png = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGNgYGD4DwABBAEAX+XDSwAAAABJRU5ErkJggg==';
  const tree = (image: string) => ({
    ...fixtures.valid,
    message: {
      ...fixtures.valid.message,
      createSurface: {
        ...fixtures.valid.message.createSurface,
        components: [
          { id: 'root', component: 'Tabs', tabs: [{ label: 'Preview', child: 'card' }] },
          { id: 'card', component: 'Card', child: 'image' },
          { id: 'image', component: 'Image', png: image, alt: 'A sample preview' }
        ]
      }
    }
  });
  assert.match((await render.execute('ok', tree(png))).content[0]!.text, /Request path/);
  const oversized = Buffer.from(png, 'base64');
  oversized.writeUInt32BE(50_000, 16);
  await assert.rejects(render.execute('bad', tree(oversized.toString('base64'))), /512/);
  for (const resource of ['https://example.test/x.png', 'file:///secret.png', 'data:image/svg+xml;base64,AAAA']) {
    await assert.rejects(render.execute('bad', tree(resource)), /png/);
  }
  const orphan = tree(png);
  orphan.message.createSurface.components[1]!.child = 'missing';
  await assert.rejects(render.execute('bad', orphan), /missing/);
});
test('ui_render accepts partial dashboards and rejects mismatched cells and duplicate row IDs', async (t) => {
  const render = (await tools(t)).get('ui_render');
  assert.ok(render);
  const dashboard = structuredClone(fixtures.dashboard);
  assert.match((await render.execute('ok', dashboard)).content[0]!.text, /Release readiness/);
  const table = dashboard.message.createSurface.components.find((node) => node.component === 'Table');
  assert.ok(table);
  const row = table.rows[0]!;
  row.cells[1] = '12';
  await assert.rejects(render.execute('wrong-type', dashboard), /lint-linux.*Checks/);
  row.cells[1] = 12;
  table.rows.push(row);
  await assert.rejects(render.execute('duplicate', dashboard), /duplicate.*lint-linux/i);
});
test('ui_render accepts a locally editable text field and rejects an outgoing action', async (t) => {
  const render = (await tools(t)).get('ui_render');
  assert.ok(render);
  const surface = {
    ...fixtures.valid,
    message: {
      ...fixtures.valid.message,
      createSurface: {
        ...fixtures.valid.message.createSurface,
        components: [
          {
            id: 'root',
            component: 'TextField',
            label: 'Plan name',
            value: 'Canary rollout',
            required: true,
            maxLength: 80,
            disabled: false
          }
        ]
      }
    }
  };
  assert.match((await render.execute('ok', surface)).content[0]!.text, /Request path/);
  const field = surface.message.createSurface.components[0]!;
  Object.assign(field, { action: 'Submit to Pi' });
  await assert.rejects(render.execute('bad', surface), /extra fields/);
});
test('reopened child sessions get the bridge without surface tools', async (t) => {
  const child = await tools(t, true);
  assert.ok(!child.has('ui_render') && !child.has('ui_examples'));
  assert.ok(child.has('stop_subagent'));
});
test('a child inheriting the extension cannot load render tools', async (t) => {
  const before = process.env.PI_SUBAGENT_CHILD;
  process.env.PI_SUBAGENT_CHILD = '1';
  try {
    const child = await tools(t);
    assert.ok(!child.has('ui_render') && !child.has('ui_examples'));
  } finally {
    if (before === undefined) delete process.env.PI_SUBAGENT_CHILD;
    else process.env.PI_SUBAGENT_CHILD = before;
  }
});
