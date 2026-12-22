// What the emitted extension lets Pi read back, and what it leaves out of model requests (#323).
import { test, type TestContext } from 'node:test';
import * as assert from 'node:assert/strict';
import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';
import { pathToFileURL } from 'node:url';
import { ensureContextLimitExtension } from '../contextLimitExtension.js';

type Result = { content: { type: string; text: string }[]; details?: unknown };
type Tool = { name: string; execute(id: string, args: unknown, ...rest: unknown[]): Promise<Result> };
type Message = Record<string, unknown>;
type Hook = (event: { messages: Message[] }, ctx: object) => { messages: Message[] } | undefined;

/** The emitted extension, loaded the way Pi loads it. */
async function worker(t: TestContext) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'piframe-inspect-'));
  t.after(() => {
    Reflect.deleteProperty(globalThis, Symbol.for('piframe:subagent-bridge'));
    fs.rmSync(dir, { recursive: true, force: true });
  });
  const module: { default: (pi: object) => void } = await import(pathToFileURL(ensureContextLimitExtension(dir)).href);
  const tools = new Map<string, Tool>();
  const hooks: Hook[] = [];
  module.default({
    on(name: string, handler: Hook) {
      if (name === 'context_with_system') hooks.push(handler);
    },
    registerCommand() {},
    registerTool(tool: Tool) {
      tools.set(tool.name, tool);
    }
  });
  const inspect = async (history: Message[], args: object = {}) => {
    const ctx = { sessionManager: { getBranch: () => history.map((message) => ({ type: 'message', message })) } };
    const result = await tools.get('ui_inspect')!.execute('inspect', args, undefined, undefined, ctx);
    return result.content.map((part) => part.text).join('\n');
  };
  /** The messages of the next model request. Unchanged means the hook returned nothing. */
  const request = (messages: Message[]) => hooks[0]!({ messages }, {})?.messages ?? messages;
  return { tools, inspect, request };
}

const text = (id: string, value: string) => ({ id, component: 'Text', text: value });
const surface = (surfaceId: string, title: string, ...components: object[]) => ({
  schemaVersion: 1,
  title,
  alternative: title + ' in words.',
  message: { version: '1.0', createSurface: { surfaceId, catalogId: 'piframe:1', components } }
});
const user = (content: string): Message => ({ role: 'user', content });
const call = (id: string, name: string, args: object, extra: object[] = [], api = 'openai-completions'): Message => ({
  role: 'assistant',
  api,
  content: [...extra, { type: 'toolCall', id, name, arguments: args }]
});
const result = (id: string, name: string, details: unknown, content = 'done', isError = false): Message => ({
  role: 'toolResult',
  toolCallId: id,
  toolName: name,
  content: [{ type: 'text', text: content }],
  details,
  isError
});
/** A successful publishing call and its recorded result. */
const published = (id: string, definition: object, revision: number, name = 'ui_render', args = definition) => [
  call(id, name, args),
  result(id, name, { revision, definition })
];

const body = 'long '.repeat(400);
const first = surface('queue', 'Worker queue', text('root', 'first ' + body));
const second = surface('queue', 'Worker queue', text('root', 'second ' + body));
const other = surface('cache', 'Cache', text('root', 'cached'));

test('ui_inspect lists the surfaces of the branch with their latest revision', async (t) => {
  const { inspect } = await worker(t);
  assert.match(await inspect([user('hello')]), /no surfaces/i);
  const history = [
    ...published('a', first, 1),
    ...published('b', other, 1),
    ...published('c', second, 2),
    call('d', 'ui_render', surface('broken', 'Broken', text('root', 'no'))),
    result('d', 'ui_render', {}, 'refused', true)
  ];
  const listed = await inspect(history);
  assert.match(listed, /queue.*"Worker queue".*native.*revision 2/);
  assert.match(listed, /cache.*"Cache".*revision 1/);
  assert.doesNotMatch(listed, /broken|second long/);
});

test('ui_inspect returns one revision, selected components and submitted values', async (t) => {
  const { inspect } = await worker(t);
  const form = surface(
    'plan',
    'Plan',
    { id: 'root', component: 'Column', children: ['name', 'note'] },
    { id: 'name', component: 'TextField', value: 'draft' },
    text('note', 'a note')
  );
  const newer = surface('plan', 'Plan 2', text('root', 'newer'));
  const sent = JSON.stringify({ surfaceId: 'plan', revision: 1, toolCallId: 'a', values: { name: 'Rollout' } });
  const forged = JSON.stringify({ surfaceId: 'plan', revision: 1, toolCallId: 'zz', values: { name: 'Forged' } });
  const history = [
    ...published('a', form, 1),
    user('Send it\n\nPiFrame data: ' + sent),
    user('Send it\n\nPiFrame data: ' + forged),
    ...published('b', newer, 2)
  ];
  assert.match(await inspect(history, { surfaceId: 'plan' }), /revision 2 of 2[\s\S]*newer/);
  const old = await inspect(history, { surfaceId: 'plan', revision: 1, componentIds: ['name', 'gone'] });
  assert.match(old, /revision 1 of 2/);
  assert.match(old, /"value":"draft"/);
  assert.match(old, /"values":\{"name":"Rollout"\}/);
  assert.match(old, /No component gone/);
  assert.doesNotMatch(old, /a note|Forged/);
  await assert.rejects(inspect(history, { surfaceId: 'plan', revision: 7 }), /revision 7.*latest.*2/i);
  await assert.rejects(inspect(history, { surfaceId: 'elsewhere' }), /no surface elsewhere/i);
});

test('ui_inspect bounds its output and says how to read the rest, for any definition', async (t) => {
  const { inspect } = await worker(t);
  // A custom visual holds source and no component list.
  const custom = { surfaceId: 'orbit', title: 'Orbit', source: 'x'.repeat(30_000) + 'END' };
  const history = published('a', custom, 1, 'ui_visualize');
  const start = await inspect(history, { surfaceId: 'orbit' });
  assert.match(start, /custom, revision 1/);
  assert.ok(start.length < 25_000);
  const offset = Number(/offset (\d+)/.exec(start)?.[1]);
  assert.ok(offset > 0);
  assert.match(await inspect(history, { surfaceId: 'orbit', offset }), /xEND/);
});

test('a later definition leaves the earlier one as a summary, in every request after it', async (t) => {
  const { request } = await worker(t);
  const history = [user('draw'), ...published('a', first, 1), ...published('b', second, 2), user('thanks')];
  const original = structuredClone(history);
  const sent = request(history);
  assert.deepEqual(history, original, 'the recorded messages stay as they were');
  const earlier = JSON.stringify(sent[1]);
  assert.doesNotMatch(earlier, /first long/);
  assert.match(earlier, /queue.*"?Worker queue.*revision 1.*ui_inspect/);
  assert.match(earlier, /"id":"a","name":"ui_render"/);
  assert.equal(sent[3], history[3], 'the latest definition goes out whole');
  assert.deepEqual(sent[2], history[2]);
  // The same prefix on the next request keeps the prompt cache.
  const next = request([...history, ...published('c', other, 1), user('more')]);
  assert.equal(JSON.stringify(next.slice(0, sent.length)), JSON.stringify(sent));
});

test('patches keep the definition they change, and failed or repeated text is left out', async (t) => {
  const { request } = await worker(t);
  const patch = { surfaceId: 'queue', baseRevision: 1, data: [{ id: 'root', fields: { text: 'patched' } }] };
  const patched = [
    user('draw'),
    ...published('a', first, 1),
    ...published('b', second, 2, 'ui_update', patch),
    user('x')
  ];
  assert.equal(request(patched), patched);

  const examples = result('e', 'ui_examples', undefined, body);
  const history = [
    user('draw'),
    call('e', 'ui_examples', {}),
    examples,
    call('f', 'ui_render', first),
    result('f', 'ui_render', {}, 'refused', true),
    { ...examples, toolCallId: 'g' },
    ...published('a', second, 1),
    user('thanks')
  ];
  const sent = request(history);
  assert.doesNotMatch(JSON.stringify([sent[2], sent[3]]), /long long|first long/);
  assert.match(JSON.stringify(sent[3]), /call failed/i);
  assert.equal(sent[5], history[5]);
});

test('the current turn and anything signed thinking depends on go out unchanged', async (t) => {
  const { request } = await worker(t);
  const running = [user('draw'), ...published('a', first, 1), ...published('b', second, 2)];
  assert.equal(request(running), running);

  const thinking = [{ type: 'thinking', thinking: 'hm', thinkingSignature: 'signed' }];
  const signed = (api: string) => [
    user('draw'),
    ...published('a', first, 1),
    call('b', 'ui_render', second, thinking, api),
    result('b', 'ui_render', { revision: 2, definition: second }),
    user('thanks')
  ];
  const claude = signed('anthropic-messages');
  assert.equal(request(claude), claude);
  // A local model's reasoning field is not bound to the history before it.
  const local = signed('openai-completions');
  assert.doesNotMatch(JSON.stringify(request(local)[1]), /first long/);
});

test('a history the hook cannot read goes out whole', async (t) => {
  const { request } = await worker(t);
  const broken = [null, user('x')] as unknown as Message[];
  assert.equal(request(broken), broken);
});
