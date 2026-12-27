import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { parseArgs } from 'node:util';
import { ensureContextLimitExtension } from '../../apps/agentd/dist/pi/contextLimitExtension.js';
import { discoverPi } from '../../apps/agentd/dist/pi/discovery.js';
import { StdioPiTransport } from '../../apps/agentd/dist/pi/StdioPiTransport.js';

// Asks a real model for generated surfaces through the installed Pi and PiFrame's extension, and reports whether it
// drew what was asked, how many calls were refused on the way and how long it took (#340). The prompts are made up.
//
//   node tools/scripts/check-surface-models.mjs --model anthropic/claude-haiku-5-5
//   PF_LOCAL_MODEL_TOKEN=... node tools/scripts/check-surface-models.mjs --base-url http://127.0.0.1:1234/v1 --model <id>
//
// It calls the model, so a hosted one uses your own account: nothing runs it for you. A hosted model signs in as your
// Pi does; your other extensions, skills and sessions are left out. --out <folder> keeps the definitions it drew.
const TASK_TIMEOUT_MS = 240_000;
const { values: options } = parseArgs({
  options: { model: { type: 'string' }, 'base-url': { type: 'string' }, out: { type: 'string' } }
});
assert.ok(options.model, 'Name a model: --model provider/id, or --base-url <url> --model <id>');

const components = (call) => call.definition?.message?.createSurface.components ?? [];
const drew = (call, name, test) => call.name === name && test(call);
/** Each task has its prompts, sent in order in one session, and what a useful answer has drawn by the end. */
const tasks = {
  chart: {
    prompts: [
      'Last week the p95 latency was 42 ms for the API, 210 ms for the database and 3 ms for the cache. Chart it.'
    ],
    done: (calls) =>
      calls.some((call) => drew(call, 'ui_render', () => components(call).some((c) => c.component.includes('Chart'))))
  },
  form: {
    prompts: [
      'Give me a form I can fill in and send back to you to plan a rollout: a plan name, a first region (Europe or ' +
        'North America) and the initial traffic in percent.'
    ],
    done: (calls) =>
      calls.some((call) => drew(call, 'ui_render', () => components(call).some((c) => c.action?.type === 'submit')))
  },
  simulation: {
    prompts: [
      'Draw me an animated simulation, as your own custom visual, of how a queue fills when tasks arrive faster than ' +
        'one worker takes them. Let me change the arrival rate.'
    ],
    done: (calls) => calls.some((call) => drew(call, 'ui_visualize', () => true))
  },
  update: {
    prompts: [
      'Show a table of three services with their p95 latency: API 42 ms, database 210 ms, cache 3 ms.',
      'The cache is at 5 ms now. Update that table in place.'
    ],
    done: (calls) => calls.some((call) => drew(call, 'ui_update', () => call.revision > 1))
  },
  prose: { prompts: ['What does HTTP status 404 mean?'], done: (calls) => calls.length === 0 }
};

const installation = await discoverPi(process.env.PI_FRAME_REAL_PI_PATH);
assert.ok(installation.found && installation.supported, installation.hint || 'Install a supported Pi CLI');
const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'piframe-models-'));
const workspace = path.join(directory, 'workspace');
fs.mkdirSync(workspace);
const extension = ensureContextLimitExtension(path.join(directory, 'frame'));
const env = {};
let model = ['--model', options.model];
if (options['base-url']) {
  const agent = path.join(directory, 'agent');
  fs.mkdirSync(agent);
  const provider = {
    baseUrl: options['base-url'],
    api: 'openai-completions',
    // Read from the environment by Pi, so the token is not written to disk.
    apiKey: '$PF_LOCAL_MODEL_TOKEN',
    models: [
      {
        id: options.model,
        name: options.model,
        reasoning: false,
        input: ['text'],
        contextWindow: 32768,
        maxTokens: 8192
      }
    ]
  };
  fs.writeFileSync(path.join(agent, 'models.json'), JSON.stringify({ providers: { 'local-check': provider } }));
  fs.writeFileSync(path.join(agent, 'settings.json'), JSON.stringify({ packages: [] }));
  env.PI_CODING_AGENT_DIR = agent;
  env.PF_LOCAL_MODEL_TOKEN = process.env.PF_LOCAL_MODEL_TOKEN || 'none';
  model = ['--provider', 'local-check', '--model', options.model];
}

async function run(name, { prompts, done }) {
  const transport = new StdioPiTransport({ executablePath: installation.path });
  const started = Date.now();
  const calls = [];
  const refused = [];
  let text = '';
  let failure;
  const deadline = setTimeout(() => {
    failure = 'timed out';
    void transport.stop({ graceMs: 1000 });
  }, TASK_TIMEOUT_MS);
  try {
    await transport.start({
      cwd: workspace,
      env,
      // prettier-ignore
      args: ['--mode', 'rpc', '--no-extensions', '--extension', extension, '--no-skills', '--no-prompt-templates',
        '--no-context-files', '--no-builtin-tools', '--no-mcp', '--session-dir', path.join(directory, name), ...model]
    });
    const events = transport.events()[Symbol.asyncIterator]();
    for (const message of prompts) {
      await transport.send({ command: 'prompt', arguments: { message } });
      for (;;) {
        const { value, done: ended } = await events.next();
        if (ended) throw new Error(failure ?? 'Pi exited');
        if (value.type === 'tool_execution_end' && /^ui_(render|visualize|update)$/.test(value.toolName)) {
          if (value.isError) refused.push(`${value.toolName}: ${value.result?.content?.[0]?.text ?? ''}`);
          else calls.push({ name: value.toolName, ...value.result.details });
        }
        if (value.type === 'message_end' && value.message.role === 'assistant') {
          if (value.message.stopReason === 'error') failure = value.message.errorMessage;
          text = value.message.content.map((part) => part.text ?? '').join('');
        }
        if (value.type === 'agent_settled') break;
      }
    }
  } catch (error) {
    failure ??= error.message;
  } finally {
    clearTimeout(deadline);
    await transport.stop({ graceMs: 1000 });
  }
  return {
    name,
    passed: !failure && done(calls),
    calls,
    refused,
    text,
    failure,
    seconds: (Date.now() - started) / 1000
  };
}

try {
  // A local server takes one request at a time; a hosted one answers all tasks at once.
  const results = [];
  if (options['base-url']) for (const [name, task] of Object.entries(tasks)) results.push(await run(name, task));
  else results.push(...(await Promise.all(Object.entries(tasks).map(([name, task]) => run(name, task)))));
  console.log(`${options.model}, Pi ${installation.version}`);
  for (const { name, passed, calls, refused, failure, seconds } of results) {
    const drawn = calls.map((call) => call.name).join(', ') || 'nothing drawn';
    console.log(`${passed ? 'ok  ' : 'MISS'} ${name} | ${drawn} | ${refused.length} refused | ${seconds.toFixed(0)} s`);
    for (const reason of [...refused, ...(failure ? [failure] : [])]) console.log(`       ${reason.slice(0, 300)}`);
  }
  console.log(`${results.filter((result) => result.passed).length} of ${results.length}`);
  if (options.out) {
    fs.mkdirSync(options.out, { recursive: true });
    const file = path.join(options.out, `${options.model.replace(/[^\w.-]/g, '_')}.json`);
    fs.writeFileSync(file, JSON.stringify(results, null, 2));
  }
} finally {
  fs.rmSync(directory, { recursive: true, force: true, maxRetries: 10, retryDelay: 100 });
}
