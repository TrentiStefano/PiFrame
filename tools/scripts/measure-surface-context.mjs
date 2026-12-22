import assert from 'node:assert/strict';
import fs from 'node:fs';
import http from 'node:http';
import os from 'node:os';
import path from 'node:path';
import { pathToFileURL } from 'node:url';
import { ensureContextLimitExtension } from '../../apps/agentd/dist/pi/contextLimitExtension.js';
import { discoverPi } from '../../apps/agentd/dist/pi/discovery.js';
import { StdioPiTransport } from '../../apps/agentd/dist/pi/StdioPiTransport.js';

// What the installed Pi sends for one conversation with generated surfaces, with PiFrame's summaries and without.
// Loopback model servers, dummy keys and temporary folders only: no hosted provider is called.
for (const name of Object.keys(process.env))
  if (/API_KEY|_TOKEN$|^ANTHROPIC_|^OPENAI_/.test(name)) delete process.env[name];
const TURN_TIMEOUT_MS = 30000;
const installation = await discoverPi(process.env.PI_FRAME_REAL_PI_PATH);
assert.ok(installation.found && installation.supported, installation.hint || 'Install a supported Pi CLI');

const rows = (count, note) =>
  Array.from({ length: count }, (_, i) => ({ id: 'r' + i, cells: [`Service ${i} ${note}`, i * 7] }));
const surface = (title, count, note) => ({
  schemaVersion: 1,
  title,
  alternative: title + ' by service.',
  message: {
    version: '1.0',
    createSurface: {
      surfaceId: 'latency',
      catalogId: 'piframe:1',
      components: [
        {
          id: 'root',
          component: 'Table',
          columns: [
            { label: 'Service', kind: 'text', total: false },
            { label: 'Milliseconds', kind: 'number', total: true }
          ],
          rows: rows(count, note)
        }
      ]
    }
  }
});
// One user turn per entry: the tool the scripted model calls, if any, before it answers.
const turns = [
  ['ui_examples', {}],
  ['ui_render', surface('Latency', 100, 'first run')],
  [
    'ui_update',
    { surfaceId: 'latency', baseRevision: 1, definition: surface('Latency, second run', 100, 'second run') }
  ],
  ['ui_update', { surfaceId: 'latency', baseRevision: 2, title: 'Latency today', data: [{ id: 'root', fields: {} }] }],
  ['ui_inspect', { surfaceId: 'latency' }],
  ['ui_update', { surfaceId: 'latency', baseRevision: 3, definition: surface('Latency, third run', 100, 'third run') }],
  [],
  []
];

const sse = (response, frames) => {
  response.writeHead(200, { 'Content-Type': 'text/event-stream' });
  for (const [event, data] of frames) response.write(`${event ? `event: ${event}\n` : ''}data: ${data}\n\n`);
  response.end();
};
const formats = {
  'openai-completions': {
    path: '/v1',
    reply(response, call) {
      const chunk = (delta, finish_reason = null) => [
        null,
        JSON.stringify({
          id: 'm',
          object: 'chat.completion.chunk',
          created: 1,
          model: 'measure',
          choices: [{ index: 0, delta, finish_reason }]
        })
      ];
      const delta = call
        ? {
            tool_calls: [
              {
                index: 0,
                id: call.id,
                type: 'function',
                function: { name: call.name, arguments: JSON.stringify(call.args) }
              }
            ]
          }
        : { content: 'Done.' };
      sse(response, [
        chunk({ role: 'assistant' }),
        chunk(delta),
        chunk({}, call ? 'tool_calls' : 'stop'),
        [null, '[DONE]']
      ]);
    }
  },
  'anthropic-messages': {
    path: '',
    reply(response, call, thinking) {
      const event = (type, fields) => [type, JSON.stringify({ type, ...fields })];
      const blocks = [];
      if (thinking)
        blocks.push([
          { type: 'thinking', thinking: '', signature: '' },
          [
            { type: 'thinking_delta', thinking: 'Consider the table.' },
            { type: 'signature_delta', signature: 'loopback-signature' }
          ]
        ]);
      blocks.push(
        call
          ? [
              { type: 'tool_use', id: call.id, name: call.name, input: {} },
              [{ type: 'input_json_delta', partial_json: JSON.stringify(call.args) }]
            ]
          : [{ type: 'text', text: '' }, [{ type: 'text_delta', text: 'Done.' }]]
      );
      sse(response, [
        event('message_start', {
          message: {
            id: 'msg',
            type: 'message',
            role: 'assistant',
            model: 'measure',
            content: [],
            usage: { input_tokens: 1, output_tokens: 1 }
          }
        }),
        ...blocks.flatMap(([content_block, deltas], index) => [
          event('content_block_start', { index, content_block }),
          ...deltas.map((delta) => event('content_block_delta', { index, delta })),
          event('content_block_stop', { index })
        ]),
        event('message_delta', { delta: { stop_reason: call ? 'tool_use' : 'end_turn' }, usage: { output_tokens: 1 } }),
        event('message_stop', {})
      ]);
    }
  }
};

async function run({ api, summaries, thinking = false }) {
  const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'piframe-measure-'));
  const agentDir = path.join(directory, 'agent');
  fs.mkdirSync(agentDir);
  const requests = [];
  let pending;
  const server = http.createServer((request, response) => {
    let body = '';
    request.setEncoding('utf8');
    request.on('data', (data) => (body += data));
    request.on('end', () => {
      if (request.method !== 'POST') return void response.writeHead(404).end();
      requests.push(body);
      const call = pending;
      pending = undefined;
      formats[api].reply(response, call, thinking);
    });
  });
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  fs.writeFileSync(
    path.join(agentDir, 'models.json'),
    JSON.stringify({
      providers: {
        'frame-measure': {
          baseUrl: `http://127.0.0.1:${server.address().port}${formats[api].path}`,
          api,
          apiKey: 'local-test-only',
          models: [
            {
              id: 'measure',
              name: 'Measure',
              reasoning: thinking,
              input: ['text'],
              contextWindow: 200000,
              maxTokens: 4096,
              cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 }
            }
          ]
        }
      }
    })
  );
  fs.writeFileSync(path.join(agentDir, 'settings.json'), JSON.stringify({ packages: [] }));
  let extension = ensureContextLimitExtension(path.join(directory, 'frame'));
  if (!summaries) {
    // The same extension with its context hook left unregistered.
    const wrapper = path.join(directory, 'without-summaries.mjs');
    fs.writeFileSync(
      wrapper,
      `import extensions from ${JSON.stringify(pathToFileURL(extension).href)};\n` +
        'export default (pi) => extensions(new Proxy(pi, { get: (target, key) => key === "on"\n' +
        '  ? (name, handler) => name === "context_with_system" ? undefined : target.on(name, handler)\n' +
        '  : Reflect.get(target, key) }));\n'
    );
    extension = wrapper;
  }
  const transport = new StdioPiTransport({ executablePath: installation.path });
  try {
    await transport.start({
      cwd: directory,
      env: { PI_CODING_AGENT_DIR: agentDir, PI_OFFLINE: '1' },
      args: [
        '--mode',
        'rpc',
        '--offline',
        '--no-extensions',
        '--extension',
        extension,
        '--no-skills',
        '--no-prompt-templates',
        '--no-context-files',
        '--provider',
        'frame-measure',
        '--model',
        'measure',
        ...(thinking ? ['--thinking', 'low'] : []),
        '--session-dir',
        path.join(agentDir, 'sessions')
      ]
    });
    const events = transport.events()[Symbol.asyncIterator]();
    const errors = [];
    const turnRequests = [];
    for (const [index, [name, args]] of turns.entries()) {
      pending = name && { id: 'call_' + index, name, args };
      const from = requests.length;
      await transport.send({ command: 'prompt', arguments: { message: `Turn ${index + 1}.` } });
      const deadline = setTimeout(() => {
        console.error('Pi did not settle');
        process.exit(1);
      }, TURN_TIMEOUT_MS);
      for (;;) {
        const { value, done } = await events.next();
        assert.ok(!done, 'Pi exited before settlement');
        if (value.type === 'tool_execution_end' && value.isError) errors.push(JSON.stringify(value.result));
        if (value.type === 'agent_settled') break;
      }
      clearTimeout(deadline);
      turnRequests.push(requests.slice(from));
    }
    assert.deepEqual(errors, [], 'every scripted tool call succeeds');
    const { sessionFile } = (await transport.send({ command: 'get_state' })).data;
    return { requests, turnRequests, history: fs.readFileSync(sessionFile, 'utf8') };
  } finally {
    await transport.stop({ graceMs: 1000 });
    await new Promise((resolve) => server.close(resolve));
    fs.rmSync(directory, { recursive: true, force: true, maxRetries: 10, retryDelay: 100 });
  }
}

/** Every call of a request body has its result, in either format. */
function assertPaired(body) {
  const calls = [];
  const results = [];
  for (const message of JSON.parse(body).messages) {
    for (const call of message.tool_calls ?? []) calls.push(call.id);
    if (message.role === 'tool') results.push(message.tool_call_id);
    for (const block of Array.isArray(message.content) ? message.content : []) {
      if (block.type === 'tool_use') calls.push(block.id);
      if (block.type === 'tool_result') results.push(block.tool_use_id);
    }
  }
  assert.deepEqual(results, calls);
}
/** Requests whose earlier messages differ from the request before, which a prompt cache has to read again. */
function rewrites(requests) {
  // The Anthropic format marks the newest blocks for caching; the marker is not content.
  const messages = (body) =>
    JSON.parse(body).messages.map((message) =>
      JSON.stringify(message, (key, value) => (key === 'cache_control' ? undefined : value))
    );
  let count = 0;
  for (let index = 1; index < requests.length; index += 1) {
    const next = messages(requests[index]);
    if (messages(requests[index - 1]).some((message, at) => message !== next[at])) count += 1;
  }
  return count;
}
const bytes = (body) => Buffer.byteLength(body);
const sum = (requests) => requests.reduce((total, body) => total + bytes(body), 0);
const toolBytes = (body, name) =>
  bytes(JSON.stringify(JSON.parse(body).tools.find((tool) => (tool.function?.name ?? tool.name) === name)));

console.log(`Pi ${installation.version}, request bodies in bytes (no tokenizer: tokens are not reported)`);
for (const config of [
  { api: 'openai-completions' },
  { api: 'anthropic-messages' },
  { api: 'anthropic-messages', thinking: true }
]) {
  const full = await run({ ...config, summaries: false });
  const short = await run({ ...config, summaries: true });
  assert.equal(short.requests.length, full.requests.length);
  short.requests.forEach(assertPaired);
  for (const note of ['first run', 'second run', 'third run'])
    assert.ok(short.history.includes(note), 'the recorded history keeps ' + note);
  console.log(`\n${config.api}${config.thinking ? ' with signed thinking' : ''}`);
  console.log('turn  without     with');
  for (const [index, requests] of full.turnRequests.entries()) {
    const last = bytes(requests.at(-1));
    console.log(
      `${String(index + 1).padEnd(4)}  ${String(last).padStart(7)}  ${String(bytes(short.turnRequests[index].at(-1))).padStart(7)}`
    );
  }
  console.log(`all ${full.requests.length} requests: without ${sum(full.requests)}, with ${sum(short.requests)}`);
  console.log(
    `requests that changed earlier messages: without ${rewrites(full.requests)}, with ${rewrites(short.requests)}`
  );
  const part = (body, key) => bytes(JSON.stringify(JSON.parse(body)[key]));
  console.log(
    `last request: tool declarations ${part(short.requests.at(-1), 'tools')}, ` +
      `messages without ${part(full.requests.at(-1), 'messages')}, with ${part(short.requests.at(-1), 'messages')}`
  );
  console.log(`ui_inspect declaration in each request: ${toolBytes(short.requests[0], 'ui_inspect')}`);
}
