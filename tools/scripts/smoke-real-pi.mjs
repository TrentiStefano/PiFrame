import assert from 'node:assert/strict';
import fs from 'node:fs';
import http from 'node:http';
import os from 'node:os';
import path from 'node:path';
import { discoverPi } from '../../apps/agentd/dist/pi/discovery.js';
import { StdioPiTransport } from '../../apps/agentd/dist/pi/StdioPiTransport.js';
import { SessionRegistry } from '../../apps/agentd/dist/sessions/SessionRegistry.js';
import { SessionIndex } from '../../apps/agentd/dist/sessions/SessionIndex.js';

// Real Pi CLI, isolated persistence, and a loopback-only mock model. No real LLM calls or user session writes.
const repo = process.cwd();
const installation = await discoverPi(process.env.PI_FRAME_REAL_PI_PATH);
assert.ok(installation.found && installation.supported, installation.hint || 'Install a supported Pi CLI');
const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'piframe-real-smoke-'));
const workspaceDir = path.join(repo, `.piframe-smoke-${process.pid}`);
fs.mkdirSync(workspaceDir);
const agentDir = path.join(directory, 'agent');
fs.mkdirSync(agentDir);
const surface = JSON.parse(fs.readFileSync(path.join(repo, 'packages/pcp-spec/fixtures/surfaces.json'), 'utf8')).valid;
const surfaceId = surface.message.createSurface.surfaceId;
const update = JSON.stringify({
  surfaceId,
  baseRevision: 1,
  title: 'Updated title',
  data: [{ id: 'root', fields: {} }]
});
const offeredTools = [];
const server = http.createServer((request, response) => {
  if (request.method !== 'POST' || !request.url.endsWith('/chat/completions')) {
    response.writeHead(404).end();
    return;
  }
  let body = '';
  request.setEncoding('utf8');
  request.on('data', (data) => {
    body += data;
  });
  request.on('end', () => {
    const { tools = [] } = JSON.parse(body);
    offeredTools.push(tools.map((tool) => tool.function?.name));
    // The first turn uses bare Pi. The fork uses PiFrame's managed worker.
    const render = offeredTools.length === 2 && offeredTools[1].includes('ui_render');
    const revise = offeredTools.length === 3 && offeredTools[2].includes('ui_update');
    const call = render || revise;
    response.writeHead(200, { 'Content-Type': 'text/event-stream' });
    const chunk = (delta, finish_reason = null) => ({
      id: 'smoke',
      object: 'chat.completion.chunk',
      created: 1,
      model: 'smoke',
      choices: [{ index: 0, delta, finish_reason }]
    });
    const definition = JSON.stringify(surface);
    const split = definition.indexOf('"components"');
    for (const frame of [
      chunk({ role: 'assistant' }),
      chunk(
        render
          ? {
              tool_calls: [
                {
                  index: 0,
                  id: 'call_surface',
                  type: 'function',
                  function: { name: 'ui_render', arguments: definition.slice(0, split) }
                }
              ]
            }
          : revise
            ? {
                tool_calls: [
                  {
                    index: 0,
                    id: 'call_update',
                    type: 'function',
                    function: { name: 'ui_update', arguments: update }
                  }
                ]
              }
            : { content: 'Real Pi transport works.' }
      ),
      ...(render ? [chunk({ tool_calls: [{ index: 0, function: { arguments: definition.slice(split) } }] })] : []),
      chunk({}, call ? 'tool_calls' : 'stop')
    ]) {
      response.write(`data: ${JSON.stringify(frame)}\n\n`);
    }
    response.end('data: [DONE]\n\n');
  });
});
await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
fs.writeFileSync(
  path.join(agentDir, 'models.json'),
  JSON.stringify({
    providers: {
      'frame-smoke': {
        baseUrl: `http://127.0.0.1:${server.address().port}/v1`,
        api: 'openai-completions',
        apiKey: 'local-test-only',
        models: [
          {
            id: 'smoke',
            name: 'Smoke',
            reasoning: false,
            input: ['text'],
            contextWindow: 32000,
            maxTokens: 512,
            cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 }
          }
        ]
      }
    }
  })
);
fs.writeFileSync(
  path.join(agentDir, 'settings.json'),
  JSON.stringify({
    defaultProvider: 'frame-smoke',
    defaultModel: 'smoke',
    packages: []
  })
);
const env = { PI_CODING_AGENT_DIR: agentDir, PI_OFFLINE: '1' };
const previousEnv = Object.fromEntries(
  ['PI_CODING_AGENT_DIR', 'PI_OFFLINE', 'PI_FRAME_HOME'].map((key) => [key, process.env[key]])
);
let registry;
let onEvent;
let transport;
try {
  transport = new StdioPiTransport({ executablePath: installation.path });
  await transport.start({
    cwd: workspaceDir,
    env,
    args: [
      '--mode',
      'rpc',
      '--offline',
      '--no-extensions',
      '--no-skills',
      '--no-prompt-templates',
      '--provider',
      'frame-smoke',
      '--model',
      'smoke',
      '--session-dir',
      path.join(agentDir, 'sessions'),
      '--session-id',
      'frame-smoke-session'
    ]
  });
  const state = (await transport.send({ command: 'get_state' })).data;
  assert.equal(state.model.provider, 'frame-smoke');
  const events = [];
  const settled = (async () => {
    for await (const event of transport.events()) {
      events.push(event);
      if (event.type === 'agent_settled') return;
    }
    throw new Error('Pi exited before settlement');
  })();
  const prompt = await transport.send({ command: 'prompt', arguments: { message: 'Reply once without tools.' } });
  assert.equal(prompt.success, true);
  await Promise.race([
    settled,
    new Promise((_, reject) => {
      const deadline = setTimeout(() => reject(new Error('Real Pi smoke timed out')), 15000);
      deadline.unref();
    })
  ]);
  assert.equal(offeredTools.length, 1);
  assert.ok(!offeredTools[0].includes('ui_render'));
  assert.ok(!offeredTools[0].includes('ui_examples'));
  assert.ok(
    events.some((e) => e.type === 'message_update' && e.assistantMessageEvent?.delta === 'Real Pi transport works.')
  );
  const history = (await transport.send({ command: 'get_entries' })).data;
  assert.ok(history.entries.some((e) => e.message?.role === 'assistant'));
  const saved = (await transport.send({ command: 'get_state' })).data.sessionFile;
  assert.ok(saved && fs.existsSync(saved));
  await assert.rejects(
    transport.send({ command: 'set_model', arguments: { provider: 'does-not-exist', modelId: 'invalid' } })
  );
  await transport.stop({ graceMs: 1000 });
  transport = new StdioPiTransport({ executablePath: installation.path });
  await transport.start({
    cwd: workspaceDir,
    env,
    args: ['--mode', 'rpc', '--offline', '--no-extensions', '--no-skills', '--no-prompt-templates', '--session', saved]
  });
  const restored = (await transport.send({ command: 'get_entries' })).data;
  assert.equal(restored.entries.length, history.entries.length);
  await transport.stop({ graceMs: 1000 });
  process.env.PI_CODING_AGENT_DIR = agentDir;
  process.env.PI_OFFLINE = '1';
  process.env.PI_FRAME_HOME = path.join(directory, 'frame');
  registry = new SessionRegistry({
    piExecutablePath: installation.path,
    capabilities: { version: installation.version, supported: true, modes: ['rpc'], features: [] },
    workerIdleTimeoutMs: 0,
    connectionManager: { getAll: () => [], broadcast: (id, event) => onEvent?.(id, event) },
    sessionIndex: new SessionIndex({ sessionsDir: path.join(agentDir, 'sessions') })
  });
  const external = await registry.openSession('frame-smoke-session');
  assert.equal(external.entries.length, 2);
  const originalBytes = fs.readFileSync(saved);
  const clone = await registry.cloneSession(external.id);
  assert.notEqual(clone.sessionFile, saved);
  assert.equal(clone.entries.length, 2);
  const fork = await registry.cloneSession(external.id, history.entries.find((e) => e.message?.role === 'user').id);
  assert.notEqual(fork.sessionFile, saved);
  const forkWorker = await registry.ensureWorkerForSession(fork.id);
  const completedTools = [];
  const surfaceCalls = new Map();
  const forkSettled = new Promise((resolve, reject) => {
    const timeout = setTimeout(() => reject(new Error('Fork did not settle')), 15000);
    onEvent = (id, event) => {
      if (id !== fork.id) return;
      const { toolCallId, toolName, delta } = event.payload;
      if (event.type === 'toolcall.started' && toolName === 'ui_render') surfaceCalls.set(toolCallId, '');
      if (event.type === 'toolcall.argsDelta' && surfaceCalls.has(toolCallId)) {
        surfaceCalls.set(toolCallId, surfaceCalls.get(toolCallId) + delta);
      }
      if (event.type === 'tool.completed') completedTools.push(event.payload);
      if (event.type === 'run.settled') {
        clearTimeout(timeout);
        resolve();
      }
    };
  });
  await forkWorker.send({ command: 'prompt', arguments: { message: 'Show a cache hit with ui_render.' } });
  await forkSettled;
  assert.ok(offeredTools[1]?.includes('ui_render'), 'Managed Pi must advertise ui_render');
  assert.ok(offeredTools[1]?.includes('ui_examples'));
  assert.ok(offeredTools[1]?.includes('ui_update'));
  assert.equal(completedTools.length, 2);
  assert.equal(surfaceCalls.size, 1);
  assert.deepEqual(JSON.parse(surfaceCalls.get(completedTools[0].toolCallId)), surface);
  assert.equal(completedTools[0].toolName, 'ui_render');
  assert.equal(completedTools[0].isError, false);
  assert.deepEqual(completedTools[0].result.details, { revision: 1, definition: surface });
  assert.equal(completedTools[1].toolName, 'ui_update');
  assert.equal(completedTools[1].isError, false, JSON.stringify(completedTools[1].result));
  assert.deepEqual(completedTools[1].result.details, {
    revision: 2,
    definition: { ...surface, title: 'Updated title' }
  });
  assert.equal(offeredTools.length, 4);
  const finalHeader = JSON.parse(fs.readFileSync(fork.sessionFile, 'utf8').split('\n')[0]);
  assert.equal(fork.id, finalHeader.id);
  const list = await registry.listSessions(undefined, 1000);
  assert.equal(list.filter((item) => item.sessionFile === fork.sessionFile).length, 1);
  assert.deepEqual(fs.readFileSync(saved), originalBytes);
  console.log(
    `Pi ${installation.version}: prompt, stream, settlement, history, reopen, failure propagation, daemon clone/fork, ui_render, ui_update PASS (loopback mock model).`
  );
} finally {
  await registry?.closeAll();
  await transport?.stop({ graceMs: 1000 });
  for (const [key, value] of Object.entries(previousEnv)) {
    if (value === undefined) delete process.env[key];
    else process.env[key] = value;
  }
  await new Promise((resolve) => server.close(resolve));
  fs.rmSync(directory, { recursive: true, force: true });
  fs.rmSync(workspaceDir, { recursive: true, force: true });
}
