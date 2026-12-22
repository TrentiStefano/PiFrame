import { test, type TestContext } from 'node:test';
import * as assert from 'node:assert/strict';
import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';
import { pathToFileURL } from 'node:url';
import { type SurfaceDefinition } from '@piframe/pcp-ts';
import { ensureContextLimitExtension } from '../contextLimitExtension.js';

type Result = { content: { text: string }[]; details?: unknown };
type Tool = { name: string; execute(id: string, args: unknown, ...rest: unknown[]): Promise<Result> };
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
const fixtures: {
  valid: SurfaceDefinition;
  incompatible: unknown;
  dashboard: SurfaceDefinition;
  charts: SurfaceDefinition;
  rejectedCharts: { reason: string; chart: object }[];
  review: SurfaceDefinition;
  rejectedReviews: { reason: string; component: object }[];
  diagrams: SurfaceDefinition;
  rejectedDiagrams: { reason: string; component: object }[];
} = JSON.parse(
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
  for (const args of JSON.parse(example.content[0]!.text)) if ('message' in args) await render.execute('example', args);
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
test('a Button may ask to submit with an intent, and with nothing else', async (t) => {
  const render = (await tools(t)).get('ui_render');
  assert.ok(render);
  const submit = (action: unknown) => ({
    ...fixtures.valid,
    message: {
      ...fixtures.valid.message,
      createSurface: {
        ...fixtures.valid.message.createSurface,
        components: [{ id: 'root', component: 'Button', label: 'Send', action, disabled: false }]
      }
    }
  });
  await render.execute('ok', submit({ type: 'submit', intent: 'Apply these settings.' }));
  for (const action of [
    'submit',
    { type: 'submit' },
    { type: 'submit', intent: '  ' },
    { type: 'submit', intent: 'x'.repeat(501) },
    { type: 'submit', intent: 'Deploy', command: '/deploy' },
    { type: 'approve', intent: 'Deploy' }
  ])
    await assert.rejects(render.execute('bad', submit(action)), /action needs one of/);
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

/** Pi's recorded branch, the only state that outlives a worker. */
function conversation() {
  const branch: object[] = [];
  const ctx = { sessionManager: { getBranch: () => branch } };
  async function call(registered: Map<string, Tool>, id: string, name: string, args: unknown) {
    branch.push({ type: 'message', message: { role: 'assistant', content: [{ type: 'toolCall', id, name }] } });
    const tool = registered.get(name);
    assert.ok(tool);
    let result: Result | undefined;
    try {
      result = await tool.execute(id, args, undefined, undefined, ctx);
      return result;
    } finally {
      branch.push({
        type: 'message',
        message: { role: 'toolResult', toolCallId: id, toolName: name, isError: !result, details: result?.details }
      });
    }
  }
  return { branch, ctx, call };
}
const plan = {
  ...fixtures.valid,
  message: {
    version: '1.0',
    createSurface: {
      surfaceId: 'plan',
      catalogId: 'piframe:1',
      components: [
        { id: 'root', component: 'Column', children: ['intro', 'limit'] },
        { id: 'intro', component: 'Text', text: 'Eight requests wait.' },
        { id: 'limit', component: 'Slider', label: 'Queue limit', min: 1, max: 20, value: 8, disabled: false }
      ]
    }
  }
};
const update = (baseRevision: number, change: object) => ({ surfaceId: 'plan', baseRevision, ...change });

test('ui_update changes data, replaces components and regenerates from recorded history', async (t) => {
  const { call } = conversation();
  const first = await tools(t);
  const rendered = await call(first, 'a', 'ui_render', plan);
  assert.deepEqual(rendered.details, { revision: 1, definition: plan });
  assert.match(rendered.content[1]!.text, /plan, revision 1/);

  const changed = await call(
    first,
    'b',
    'ui_update',
    update(1, {
      alternative: 'Twelve requests wait.',
      data: [{ id: 'intro', fields: { text: 'Twelve requests wait.' } }]
    })
  );
  assert.match(changed.content[1]!.text, /plan, revision 2/);
  assert.match(JSON.stringify(changed.details), /"revision":2.*Twelve requests wait/);

  // A new worker has nothing in memory.
  const restarted = await tools(t);
  const replaced = await call(
    restarted,
    'c',
    'ui_update',
    update(2, {
      components: [
        { id: 'root', component: 'Column', children: ['limit', 'note'] },
        { id: 'note', component: 'Text', text: 'Workers were added.' }
      ]
    })
  );
  const third = JSON.stringify(replaced.details);
  assert.match(third, /"revision":3.*Workers were added/);
  assert.doesNotMatch(third, /intro/);
  assert.match(third, /Twelve requests wait/);

  const next = structuredClone(plan);
  next.title = 'New plan';
  const regenerated = await call(restarted, 'd', 'ui_update', update(3, { definition: next }));
  assert.deepEqual(regenerated.details, { revision: 4, definition: next });
  // Reusing the identity in ui_render adds a revision too.
  const again = await call(restarted, 'e', 'ui_render', plan);
  assert.deepEqual(again.details, { revision: 5, definition: plan });
});

test('ui_update rejects stale bases and invalid results and keeps the last good revision', async (t) => {
  const { call, branch } = conversation();
  const registered = await tools(t);
  await call(registered, 'a', 'ui_render', plan);
  await call(registered, 'b', 'ui_update', update(1, { data: [{ id: 'limit', fields: { value: 10 } }] }));
  const data = (id: string, fields: object) => ({ data: [{ id, fields }] });
  const cases: [object, RegExp][] = [
    [update(1, data('limit', { value: 9 })), /plan is at revision 2, not 1.*baseRevision 2/],
    [{ ...update(2, data('limit', { value: 9 })), surfaceId: 'other' }, /No surface other.*ui_render/],
    [update(2, {}), /exactly one of data, components or definition/],
    [update(2, { ...data('limit', { value: 9 }), definition: plan }), /exactly one/],
    [update(2, data('limit', { value: 99 })), /limit.*range.*Revision 2 is unchanged/s],
    [update(2, data('missing', { text: 'x' })), /missing/],
    [update(2, data('root', { children: ['intro'] })), /children.*components/],
    [update(2, data('limit', { component: 'Text' })), /component/],
    [update(2, data('limit', { colour: 'x' })), /extra fields/],
    [update(2, { components: [{ id: 'orphan', component: 'Text', text: 'x' }] }), /unreachable/i],
    [update(2, { components: [{ id: 'root', component: 'Column', children: ['gone'] }] }), /gone/],
    [update(2, { definition: fixtures.valid }), /surfaceId plan/],
    [{ ...update(2, data('limit', { value: 9 })), extra: true }, /extra/]
  ];
  for (const [index, [args, diagnostic]] of cases.entries())
    await assert.rejects(call(registered, 'bad' + index, 'ui_update', args), diagnostic);
  const good = await call(registered, 'c', 'ui_update', update(2, data('limit', { value: 11 })));
  assert.match(JSON.stringify(good.details), /"revision":3.*"value":11/);

  // An abandoned branch takes its revisions with it.
  branch.length = 2;
  const forked = await call(await tools(t), 'd', 'ui_update', update(1, data('limit', { value: 3 })));
  assert.match(JSON.stringify(forked.details), /"revision":2.*"value":3/);
});

test('two forks of one branch each continue from the inherited revision', async (t) => {
  const parent = conversation();
  await parent.call(await tools(t), 'a', 'ui_render', plan);
  const published = [];
  for (const limit of [3, 12]) {
    const fork = conversation();
    fork.branch.push(...structuredClone(parent.branch));
    const change = update(1, { data: [{ id: 'limit', fields: { value: limit } }] });
    published.push(JSON.stringify((await fork.call(await tools(t), 'b', 'ui_update', change)).details));
  }
  assert.match(published[0]!, /"revision":2.*"value":3/);
  assert.match(published[1]!, /"revision":2.*"value":12/);
  assert.equal(parent.branch.length, 2);
});

test('updates in one assistant message build on each other before Pi records their results', async (t) => {
  const registered = await tools(t);
  const branch = [
    {
      type: 'message',
      message: {
        role: 'assistant',
        content: ['a', 'b', 'c'].map((id) => ({ type: 'toolCall', id, name: id === 'a' ? 'ui_render' : 'ui_update' }))
      }
    }
  ];
  const ctx = { sessionManager: { getBranch: () => branch } };
  await registered.get('ui_render')!.execute('a', plan, undefined, undefined, ctx);
  const change = update(1, { data: [{ id: 'limit', fields: { value: 4 } }] });
  await registered.get('ui_update')!.execute('b', change, undefined, undefined, ctx);
  await assert.rejects(registered.get('ui_update')!.execute('c', change, undefined, undefined, ctx), /revision 2/);
});

test('ui_render accepts every chart type and rejects data a chart cannot show', async (t) => {
  const render = (await tools(t)).get('ui_render');
  assert.ok(render);
  await render.execute('charts', fixtures.charts);
  for (const { reason, chart } of fixtures.rejectedCharts) {
    const surface = { ...fixtures.charts.message.createSurface, components: [chart] };
    const definition = { ...fixtures.charts, message: { ...fixtures.charts.message, createSurface: surface } };
    await assert.rejects(render.execute('bad', definition), new RegExp(reason, 'i'), reason);
  }
});
test('ui_render accepts a change review and rejects unsafe paths, diffs and ticks', async (t) => {
  const render = (await tools(t)).get('ui_render');
  assert.ok(render);
  assert.match((await render.execute('ok', fixtures.review)).content[0]!.text, /Cache change/);
  for (const { reason, component } of fixtures.rejectedReviews) {
    const surface = structuredClone(fixtures.review);
    Reflect.set(surface.message.createSurface, 'components', [component]);
    await assert.rejects(render.execute('bad', surface), reason);
  }
});

test('ui_render accepts flowcharts, timelines and Mermaid source and rejects broken diagrams', async (t) => {
  const render = (await tools(t)).get('ui_render');
  assert.ok(render);
  assert.match((await render.execute('ok', fixtures.diagrams)).content[0]!.text, /How requests are served/);
  for (const { reason, component } of fixtures.rejectedDiagrams) {
    const definition = structuredClone(fixtures.diagrams);
    definition.message.createSurface.components = [component as never];
    await assert.rejects(render.execute('bad', definition), Error, reason);
  }
  // Mermaid outside the documented subset still publishes: the reader gets its summary and source.
  const sequence = structuredClone(fixtures.diagrams);
  sequence.message.createSurface.components = [
    { id: 'root', component: 'Mermaid', label: 'Calls', summary: 'A calls B.', source: 'sequenceDiagram\n  A->>B: hi' }
  ];
  await render.execute('sequence', sequence);
});
