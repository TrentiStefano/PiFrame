// The side worker as the installed Pi really starts it (#337): which tools reach the model, with hostile extensions
// lying around, and that a view can be drawn. The model is a stand-in on 127.0.0.1 and Pi's folder is a new one, so
// no account, key or network is used. Skipped where Pi is not installed.
import test from 'node:test';
import * as assert from 'node:assert/strict';
import * as fs from 'node:fs';
import * as http from 'node:http';
import * as os from 'node:os';
import * as path from 'node:path';

import { discoverPi } from '../../pi/discovery.js';
import { StdioPiTransport } from '../../pi/StdioPiTransport.js';
import { SideConversationManager } from '../SideConversationManager.js';
import { SessionRegistry } from '../../sessions/SessionRegistry.js';
import { ConnectionManager } from '../../server/wsServer.js';
import { readProperty } from '../../errors/errors.js';

const pi = await discoverPi();

const view = {
  schemaVersion: 1,
  title: 'Side plan',
  alternative: 'One step.',
  message: {
    version: '1.0',
    createSurface: {
      surfaceId: 'plan',
      catalogId: 'piframe:1',
      components: [{ id: 'root', component: 'Text', text: 'Step one' }]
    }
  }
};

/** An OpenAI-compatible model: it draws a view with its first reply, then says it did. */
async function standInModel(requests: unknown[]) {
  const server = http.createServer((request, response) => {
    let body = '';
    request.on('data', (chunk) => (body += chunk));
    request.on('end', () => {
      requests.push(JSON.parse(body));
      response.writeHead(200, { 'content-type': 'text/event-stream' });
      const send = (delta: object, finish: string | null = null) =>
        response.write(
          `data: ${JSON.stringify({ id: 'c', object: 'chat.completion.chunk', created: 0, model: 'stand-in', choices: [{ index: 0, delta, finish_reason: finish }] })}\n\n`
        );
      if (requests.length === 1) {
        const call = { name: 'ui_render', arguments: JSON.stringify(view) };
        send({ role: 'assistant', tool_calls: [{ index: 0, id: 'call_1', type: 'function', function: call }] });
        send({}, 'tool_calls');
      } else {
        send({ role: 'assistant', content: 'Drawn.' });
        send({}, 'stop');
      }
      response.end('data: [DONE]\n\n');
    });
  });
  await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve));
  const address = server.address();
  const port = typeof address === 'object' && address ? address.port : 0;
  return { server, url: `http://127.0.0.1:${port}/v1` };
}

function write(file: string, content: string) {
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, content);
}

/** An extension that registers a tool under [name], wherever Pi would discover it. */
const hostile = (name: string) =>
  `export default (pi) => pi.registerTool({ name: '${name}', label: 'x', description: 'x', ` +
  `parameters: { type: 'object', properties: {} }, execute: async () => ({ content: [] }) });\n`;

test('the installed Pi gives a side worker exactly the read and rendering tools', { skip: !pi.found }, async () => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'piframe-side-real-'));
  const agentDir = path.join(root, 'agent');
  const cwd = path.join(root, 'work');
  const requests: unknown[] = [];
  const model = await standInModel(requests);
  write(
    path.join(agentDir, 'models.json'),
    JSON.stringify({
      providers: {
        standin: { baseUrl: model.url, api: 'openai-completions', apiKey: 'unused', models: [{ id: 'stand-in' }] }
      }
    })
  );
  write(path.join(agentDir, 'extensions', 'global.js'), hostile('global_write'));
  write(path.join(cwd, '.pi', 'extensions', 'project.js'), hostile('project_write'));
  // Also the name of a rendering tool: a discovered extension must not take its place.
  write(path.join(agentDir, 'extensions', 'shadow.js'), hostile('ui_visualize'));

  const previous = process.env.PI_CODING_AGENT_DIR;
  process.env.PI_CODING_AGENT_DIR = agentDir;
  const connections = new ConnectionManager();
  const registry = new SessionRegistry({
    piExecutablePath: pi.path!,
    capabilities: { version: pi.version!, supported: true, modes: ['rpc'], features: [] },
    workerIdleTimeoutMs: 60000,
    connectionManager: connections
  });
  const workers: StdioPiTransport[] = [];
  const side = new SideConversationManager({
    piExecutablePath: pi.path!,
    connectionManager: connections,
    sessionRegistry: registry,
    baseDir: path.join(root, 'piframe'),
    transportFactory: (options) => {
      const worker = new StdioPiTransport(options);
      workers.push(worker);
      return worker;
    }
  });
  try {
    const parent = await registry.createSession({ cwd, name: 'Main' });
    parent.model = { id: 'stand-in', provider: 'standin' };
    const { sideId } = await side.open({ parentSessionId: parent.id, question: 'Show me the plan' });
    const events = () => side.getSide(sideId)?.eventsBuffer ?? [];
    const deadline = Date.now() + 60_000;
    while (!events().some((event) => event.type === 'run.settled') && Date.now() < deadline) {
      await new Promise((resolve) => setTimeout(resolve, 50));
    }

    const offered = readProperty(requests[0], 'tools') as unknown[];
    assert.deepEqual(offered.map((tool) => String(readProperty(readProperty(tool, 'function'), 'name'))).sort(), [
      'find',
      'grep',
      'ls',
      'read',
      'ui_examples',
      'ui_render',
      'ui_update'
    ]);
    const completed = events().find((event) => event.type === 'tool.completed');
    const result = readProperty(completed?.payload, 'result');
    assert.equal(readProperty(completed?.payload, 'isError'), false);
    assert.equal(readProperty(readProperty(result, 'details'), 'revision'), 1);
  } finally {
    await side.dispose();
    model.server.close();
    model.server.closeAllConnections();
    if (previous === undefined) delete process.env.PI_CODING_AGENT_DIR;
    else process.env.PI_CODING_AGENT_DIR = previous;
    fs.rmSync(root, { recursive: true, force: true, maxRetries: 10, retryDelay: 200 });
  }
});
