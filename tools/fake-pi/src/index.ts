#!/usr/bin/env node
import * as fs from 'node:fs';
import { randomBytes } from 'node:crypto';
import * as path from 'node:path';
import { fileURLToPath } from 'node:url';
import { StringDecoder } from 'node:string_decoder';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);

/** A command line from the client: a JSON object whose fields are read defensively. */
interface Command {
  id?: unknown;
  type?: unknown;
  message?: unknown;
  command?: unknown;
  streamingBehavior?: unknown;
  [key: string]: unknown;
}

/** The file a scenario step asks fake-pi to write or append (relative to the session cwd). */
interface FileSpec {
  path?: unknown;
  content?: unknown;
}

/** One scripted step of a scenario; every field is optional. */
interface ScenarioStep {
  delayMs?: number;
  crash?: boolean;
  exitCode?: number;
  malformed?: boolean;
  writeFile?: FileSpec;
  appendFile?: FileSpec;
  event?: unknown;
  /** Waits for PiFrame's report of a failed custom visual, as a run that goes on to repair it would. */
  awaitRepair?: boolean;
}

/** How long a scenario waits for that report before it goes on without it. */
const REPAIR_WAIT_MS = 120_000;

/** A scenario file (scenarios/*.json). Each section is optional and falls back to a built-in default. */
interface Scenario {
  events?: ScenarioStep[];
  /** One event list per prompt, in order; the last one repeats. Takes precedence over `events`. */
  turns?: ScenarioStep[][];
  messages?: unknown;
  models?: unknown;
  commands?: unknown;
  entries?: unknown;
  leafId?: unknown;
  tree?: unknown;
  stats?: unknown;
}

/** An installed package entry in fake-packages.json. */
interface PackageEntry {
  source: string;
  version: string | null;
  latest: string | null;
}

// Framing: LF-only strict JSONL
function send(obj: unknown): void {
  process.stdout.write(JSON.stringify(obj) + '\n');
}

function sendRaw(str: string): void {
  process.stdout.write(str + '\n');
}

/** The `code` of a Node system error (for example 'ENOENT'), or undefined for anything else. */
function errorCode(error: unknown): unknown {
  return typeof error === 'object' && error !== null && 'code' in error ? error.code : undefined;
}

/** A text field of a command: the string value, or '' when it is absent or not a string. */
function textOf(value: unknown): string {
  return typeof value === 'string' ? value : '';
}

/** The value after `flag` in argv, or undefined when the flag is absent or has no (non-empty) value. */
function flagValue(args: string[], flag: string): string | undefined {
  const idx = args.indexOf(flag);
  if (idx === -1) return undefined;
  return args[idx + 1] || undefined;
}

/** A property of a JSON value, or undefined when the value is not an object. */
function readProperty(value: unknown, key: string): unknown {
  return typeof value === 'object' && value !== null ? Reflect.get(value, key) : undefined;
}

/** The `id` of a session entry, or undefined when it has none. */
function readId(entry: unknown): unknown {
  return readProperty(entry, 'id');
}

/** The `type` of an RPC event. */
function readType(event: unknown): unknown {
  return readProperty(event, 'type');
}

/** The `message` of an RPC event. */
function readMessage(event: unknown): unknown {
  return readProperty(event, 'message');
}

function readSessionEntries(file: string | undefined): Array<{ id: string }> {
  if (!file) return [];
  try {
    return fs
      .readFileSync(file, 'utf8')
      .split('\n')
      .filter((line) => line.trim().length > 0)
      .map((line): unknown => JSON.parse(line))
      .filter(
        (entry): entry is { id: string } =>
          typeof entry === 'object' &&
          entry !== null &&
          'type' in entry &&
          entry.type !== 'session' &&
          'id' in entry &&
          typeof entry.id === 'string'
      );
  } catch {
    return [];
  }
}

/** A session file of [entries] beside [parent], as Pi writes one when it forks. */
function writeFork(parent: string, id: string, entries: unknown[]): string {
  const file = path.join(path.dirname(parent), `${id}.jsonl`);
  const header = { type: 'session', version: 3, id, cwd: process.cwd(), parentSession: parent };
  fs.writeFileSync(file, [header, ...entries].map((entry) => JSON.stringify(entry)).join('\n') + '\n');
  return file;
}

async function main() {
  const args = process.argv.slice(2);
  let resumedSession = flagValue(args, '--session');
  // `--fork` copies every entry, under its own id, into a session with the given id.
  let forkedId: string | undefined;
  const forkSource = flagValue(args, '--fork');
  if (forkSource && fs.existsSync(forkSource)) {
    forkedId = flagValue(args, '--session-id') ?? randomBytes(8).toString('hex');
    resumedSession = writeFork(forkSource, forkedId, readSessionEntries(forkSource));
  }

  // If env configured log file, record argv
  if (process.env.FAKE_PI_LOG_FILE) {
    try {
      fs.appendFileSync(
        process.env.FAKE_PI_LOG_FILE,
        JSON.stringify({ argv: args, pid: process.pid, ts: Date.now() }) + '\n'
      );
    } catch {}
  }

  // Parse key flags for RPC reflection
  const toolArg = flagValue(args, '--tools');
  const toolList = toolArg
    ? toolArg
        .split(',')
        .map((s) => s.trim())
        .filter(Boolean)
    : undefined;
  const passedModelPattern = flagValue(args, '--model');
  const passedThinking = flagValue(args, '--thinking');

  if (args.includes('--version') || args.includes('-v')) {
    console.log('0.85.1');
    process.exit(0);
  }

  // PiFrame's side extension reports the registered tools at session start, and the daemon refuses a worker without it.
  if (flagValue(args, '--extension')?.endsWith('side-surfaces.mjs'))
    send({
      type: 'extension_ui_request',
      id: 'side-tools',
      method: 'setStatus',
      statusKey: 'piframe-side-tools',
      statusText: JSON.stringify(toolList ?? [])
    });

  // Check for replay mode
  const replayArg = flagValue(args, '--replay');
  if (replayArg) {
    const replayPath = path.resolve(process.cwd(), replayArg);
    if (!fs.existsSync(replayPath)) {
      console.error(`Replay file not found: ${replayPath}`);
      process.exit(1);
    }
    const lines = fs
      .readFileSync(replayPath, 'utf8')
      .split('\n')
      .filter((l) => l.trim().length > 0);
    for (const line of lines) {
      sendRaw(line);
    }
    process.exit(0);
  }

  const scenarioIdx = args.indexOf('--scenario');
  const cliScenario = scenarioIdx !== -1 && args[scenarioIdx + 1] ? args[scenarioIdx + 1] : undefined;
  const selectedScenarioName = (): string => {
    const controlFile = process.env.FAKE_PI_CONTROL_FILE;
    if (controlFile && fs.existsSync(controlFile)) {
      try {
        return fs.readFileSync(controlFile, 'utf8').trim();
      } catch (error) {
        console.error(`Unable to read FAKE_PI_CONTROL_FILE: ${String(error)}`);
      }
    }
    return process.env.FAKE_PI_SCENARIO || cliScenario || 'hello-world';
  };
  const readScenario = (): Scenario => {
    let name = selectedScenarioName();
    const scenariosDir = path.resolve(__dirname, '../scenarios');
    let scenarioPath = path.resolve(scenariosDir, `${name}.json`);
    const scenarioRelative = path.relative(scenariosDir, scenarioPath);
    if (
      !name ||
      name.includes('/') ||
      name.includes('\\') ||
      scenarioRelative.startsWith('..') ||
      path.isAbsolute(scenarioRelative) ||
      !fs.existsSync(scenarioPath)
    ) {
      console.error(`Unknown fake-pi scenario '${name}', falling back to hello-world.`);
      name = 'hello-world';
      scenarioPath = path.resolve(__dirname, '../scenarios/hello-world.json');
    }
    try {
      return JSON.parse(fs.readFileSync(scenarioPath, 'utf8'));
    } catch (error) {
      console.error(`Failed to parse scenario: ${scenarioPath}: ${String(error)}`);
      return {};
    }
  };

  const writeScenarioFile = (operation: 'writeFile' | 'appendFile', spec: FileSpec | undefined): void => {
    try {
      const cwd = path.resolve(process.cwd());
      if (!fs.existsSync(path.join(cwd, '.fake-pi-writable'))) {
        console.error(`fake-pi refused ${operation}: .fake-pi-writable marker is missing in ${cwd}`);
        return;
      }
      if (!spec || typeof spec.path !== 'string' || path.isAbsolute(spec.path)) {
        console.error(`fake-pi refused ${operation}: path must be relative`);
        return;
      }
      const target = path.resolve(cwd, spec.path);
      const relative = path.relative(cwd, target);
      if (!relative || relative === '..' || relative.startsWith(`..${path.sep}`) || path.isAbsolute(relative)) {
        console.error(`fake-pi refused ${operation}: path escapes session cwd`);
        return;
      }
      const segments = relative.split(path.sep);
      let parent = cwd;
      for (const segment of segments.slice(0, -1)) {
        parent = path.join(parent, segment);
        try {
          const parentStat = fs.lstatSync(parent);
          if (parentStat.isSymbolicLink() || !parentStat.isDirectory()) {
            console.error(`fake-pi refused ${operation}: parent path is not a real directory`);
            return;
          }
        } catch (error: unknown) {
          if (errorCode(error) !== 'ENOENT') throw error;
          fs.mkdirSync(parent);
        }
      }
      const realCwd = fs.realpathSync(cwd);
      const realParent = fs.realpathSync(parent);
      const realRelative = path.relative(realCwd, realParent);
      if (realRelative === '..' || realRelative.startsWith(`..${path.sep}`) || path.isAbsolute(realRelative)) {
        console.error(`fake-pi refused ${operation}: resolved path escapes session cwd`);
        return;
      }
      try {
        const targetStat = fs.lstatSync(target);
        if (targetStat.isSymbolicLink() || (targetStat.isFile() && targetStat.nlink > 1)) {
          console.error(`fake-pi refused ${operation}: refusing symbolic links and hard-linked files`);
          return;
        }
        const realTarget = fs.realpathSync(target);
        const targetRelative = path.relative(realCwd, realTarget);
        if (targetRelative === '..' || targetRelative.startsWith(`..${path.sep}`) || path.isAbsolute(targetRelative)) {
          console.error(`fake-pi refused ${operation}: resolved path escapes session cwd`);
          return;
        }
      } catch (error: unknown) {
        if (errorCode(error) !== 'ENOENT') throw error;
      }
      const content = typeof spec.content === 'string' ? spec.content : '';
      if (operation === 'writeFile') fs.writeFileSync(target, content, 'utf8');
      else fs.appendFileSync(target, content, 'utf8');
    } catch (error) {
      console.error(`fake-pi refused ${operation}: ${String(error)}`);
    }
  };

  const agentDir = path.resolve(
    process.env.PI_CODING_AGENT_DIR ||
      path.join(process.env.HOME || process.env.USERPROFILE || process.cwd(), '.pi', 'agent')
  );
  const packagesFile = path.join(agentDir, 'fake-packages.json');
  const defaultPackages = [
    { source: 'npm:pi-subagents', version: '0.9.0', latest: '0.10.0' },
    { source: 'npm:@juicesharp/rpiv-ask-user-question', version: '1.2.0', latest: '1.2.0' },
    { source: 'npm:pi-caveman@1.0.0', version: '1.0.0', latest: '1.0.0' },
    { source: 'git:github.com/example/pi-theme-pack', version: null, latest: null }
  ];
  const packageName = (source: string): string => {
    if (!source.startsWith('npm:')) return source;
    const spec = source.slice(4);
    const slash = spec.lastIndexOf('/');
    const at = spec.lastIndexOf('@');
    return at > slash ? spec.slice(0, at) : spec;
  };
  const packageVersion = (source: string, fallback = '1.0.0'): string => {
    const spec = source.slice(4);
    const slash = spec.lastIndexOf('/');
    const at = spec.lastIndexOf('@');
    return at > slash ? spec.slice(at + 1) : fallback;
  };
  const loadPackages = (): PackageEntry[] => {
    fs.mkdirSync(agentDir, { recursive: true });
    if (!fs.existsSync(packagesFile)) fs.writeFileSync(packagesFile, JSON.stringify(defaultPackages, null, 2));
    try {
      const loaded = JSON.parse(fs.readFileSync(packagesFile, 'utf8'));
      return Array.isArray(loaded) ? loaded : [...defaultPackages];
    } catch {
      return [...defaultPackages];
    }
  };
  const savePackages = (packages: PackageEntry[]): void => {
    fs.mkdirSync(agentDir, { recursive: true });
    fs.writeFileSync(packagesFile, JSON.stringify(packages, null, 2));
    for (const item of packages) {
      if (!String(item.source).startsWith('npm:')) continue;
      const name = packageName(item.source);
      const installDir = path.join(agentDir, 'npm', 'node_modules', name);
      fs.mkdirSync(installDir, { recursive: true });
      fs.writeFileSync(
        path.join(installDir, 'package.json'),
        JSON.stringify({ name, version: item.version || packageVersion(item.source) }, null, 2)
      );
      if (name === 'pi-subagents') {
        const agentsDir = path.join(installDir, 'agents');
        fs.mkdirSync(agentsDir, { recursive: true });
        fs.writeFileSync(
          path.join(agentsDir, 'reviewer.md'),
          '---\nname: reviewer\ndescription: Review changes offline\n---\nReview the requested changes carefully.\n'
        );
      }
    }
  };
  const runCli = (): boolean => {
    const command = args[0];
    if (args.includes('--list-models')) {
      console.log('Provider  Model          Context  Reasoning');
      console.log('fake      fake-model     128000   yes');
      console.log('fake      fake-fast      64000    no');
      console.log('openai    gpt-4o-mini    128000   yes');
      return true;
    }
    if (command === 'list') {
      const packages = loadPackages();
      savePackages(packages);
      console.log('User packages:');
      for (const item of packages) {
        console.log(`  ${item.source}`);
        if (String(item.source).startsWith('npm:'))
          console.log(`    ${path.join(agentDir, 'npm', 'node_modules', packageName(item.source))}`);
      }
      console.log('Project packages:');
      return true;
    }
    if (command === 'install' && args[1]) {
      const source = args[1];
      const packages = loadPackages().filter(
        (item) => item.source !== source && item.source !== `npm:${packageName(source)}`
      );
      const version = source.startsWith('npm:') ? packageVersion(source, '1.0.0') : '1.0.0';
      packages.push({ source, version, latest: version });
      savePackages(packages);
      console.log(`Installing ${source}...`);
      console.log(`Installed ${source} (${version}).`);
      return true;
    }
    if (command === 'remove' && args[1]) {
      const source = args[1];
      const packages = loadPackages().filter((item) => item.source !== source);
      savePackages(packages);
      if (source.startsWith('npm:')) {
        const installDir = path.join(agentDir, 'npm', 'node_modules', packageName(source));
        fs.rmSync(installDir, { recursive: true, force: true });
      }
      console.log(`Removed ${source}.`);
      return true;
    }
    if (command === 'update') {
      const packages = loadPackages();
      const target = args[1];
      for (const item of packages) {
        if (
          !target ||
          target === '--all' ||
          target === '--extensions' ||
          target === '--models' ||
          item.source === target
        ) {
          const pinned = item.source.startsWith('npm:') && item.source !== `npm:${packageName(item.source)}`;
          if (item.latest && !pinned) item.version = item.latest;
          console.log(`Updated ${item.source} to ${item.version || 'latest'}.`);
        }
      }
      savePackages(packages);
      return true;
    }
    if (command === 'mcp' && args[1] === 'list') {
      const servers = [
        {
          name: 'local-files',
          enabled: true,
          state: 'connected',
          transport: 'stdio node local-files.js',
          source: path.join(agentDir, 'mcp.json'),
          scope: 'global',
          tools: ['read_file', 'list_directory']
        },
        {
          name: 'offline-search',
          enabled: true,
          state: 'failed',
          transport: 'stdio node offline-search.js',
          source: path.join(agentDir, 'mcp.json'),
          scope: 'global',
          tools: [],
          error: 'Offline simulator: server unavailable'
        }
      ];
      if (args.includes('--json')) console.log(JSON.stringify({ servers }));
      else {
        console.log('MCP servers:');
        for (const server of servers) console.log(`${server.name}  ${server.state}  ${server.tools.length} tools`);
      }
      return true;
    }
    return false;
  };
  if (runCli()) return;

  let isStreaming = false;
  let promptCount = 0;
  let abortRequested = false;
  /** Ends the wait of an `awaitRepair` step. */
  let repairReported = () => {};
  // Like Pi, every message of a prompt is written as a session entry with its own id; get_entries reads them back.
  const liveEntries: Array<Record<string, unknown>> = [];
  const recordMessage = (message: unknown, parentId: unknown): void => {
    liveEntries.push({
      type: 'message',
      id: randomBytes(4).toString('hex'),
      parentId: liveEntries.at(-1)?.id ?? parentId ?? null,
      timestamp: new Date().toISOString(),
      message
    });
  };
  const queue = { steering: [] as string[], followUp: [] as string[] };

  // LF-only line reader (no readline)
  const decoder = new StringDecoder('utf8');
  let inputBuffer = '';

  const processLine = async (line: string) => {
    if (!line.trim()) return;
    let cmd: Command;
    try {
      cmd = JSON.parse(line.trim());
    } catch {
      send({ id: undefined, type: 'response', command: 'parse', success: false, error: 'Failed to parse JSON' });
      return;
    }

    const id = cmd.id;
    const type = cmd.type;
    if (typeof type !== 'string' || 'arguments' in cmd) {
      send({
        id,
        type: 'response',
        command: 'parse',
        success: false,
        error: 'Expected canonical flat RPC command with type and top-level arguments'
      });
      return;
    }

    if (type === 'extension_ui_response') {
      return;
    }

    if (type === 'get_state') {
      const modelObj = passedModelPattern
        ? {
            id: passedModelPattern.includes('/') ? passedModelPattern.split('/')[1] : passedModelPattern,
            provider: passedModelPattern.includes('/') ? passedModelPattern.split('/')[0] : 'fake',
            name: passedModelPattern,
            reasoning: true,
            contextWindow: 128000
          }
        : { id: 'fake-model', name: 'Fake Pi Model', provider: 'fake', reasoning: true, contextWindow: 128000 };

      send({
        id,
        type: 'response',
        command: 'get_state',
        success: true,
        data: {
          model: modelObj,
          thinkingLevel: passedThinking || 'low',
          isStreaming,
          isCompacting: false,
          steeringMode: 'one-at-a-time',
          followUpMode: 'one-at-a-time',
          sessionId: forkedId ?? 'fake-session-001',
          ...(forkedId ? { sessionFile: resumedSession } : {}),
          autoCompactionEnabled: true,
          messageCount: 0,
          pendingMessageCount: 0,
          argv: args,
          tools: toolList || ['read', 'bash', 'edit', 'write']
        }
      });
      return;
    }

    if (type === 'get_messages') {
      send({
        id,
        type: 'response',
        command: 'get_messages',
        success: true,
        data: {
          messages: readScenario().messages || [
            {
              role: 'user',
              content: [{ type: 'text', text: 'Hello, what is this project?' }],
              timestamp: Date.now() - 60000
            },
            {
              role: 'assistant',
              content: [
                { type: 'text', text: 'This is PiFrame, a local GUI for Pi.' },
                {
                  type: 'toolCall',
                  id: 'tc_001',
                  name: 'read',
                  arguments: { path: 'README.md' }
                }
              ],
              timestamp: Date.now() - 30000
            },
            {
              role: 'toolResult',
              toolCallId: 'tc_001',
              toolName: 'read',
              content: [{ type: 'text', text: '# PiFrame\nWorkspace and session manager.' }],
              isError: false,
              timestamp: Date.now() - 25000
            }
          ]
        }
      });
      return;
    }

    if (type === 'get_available_thinking_levels') {
      send({
        id,
        type: 'response',
        command: 'get_available_thinking_levels',
        success: true,
        data: { levels: ['off', 'low', 'medium', 'high'] }
      });
      return;
    }

    if (type === 'get_available_models') {
      send({
        id,
        type: 'response',
        command: 'get_available_models',
        success: true,
        data: {
          models: readScenario().models || [
            {
              id: 'fake-model',
              name: 'Fake Pi Model',
              provider: 'fake',
              reasoning: true,
              contextWindow: 128000,
              cost: {
                tiers: [{ inputTokensAbove: 64000 }]
              }
            },
            {
              id: 'fake-fast',
              name: 'Fake Fast Model',
              provider: 'fake',
              reasoning: false,
              contextWindow: 64000
            },
            {
              id: 'gpt-4o-mini',
              name: 'GPT-4o mini',
              provider: 'openai',
              reasoning: true,
              contextWindow: 128000
            }
          ]
        }
      });
      return;
    }

    if (type === 'get_commands') {
      send({
        id,
        type: 'response',
        command: 'get_commands',
        success: true,
        data: {
          commands: readScenario().commands || [
            {
              name: 'help',
              description: 'Show help',
              source: 'prompt',
              sourceInfo: { name: 'help' },
              argumentHint: '[topic]'
            },
            {
              name: 'review',
              description: 'Review changes',
              source: 'skill',
              sourceInfo: { name: 'review' },
              argumentHint: '[files]'
            },
            {
              name: 'status',
              description: 'Show detailed extension status',
              source: 'extension',
              sourceInfo: { name: 'fake-pi' },
              argumentHint: '<verbose|short>'
            }
          ]
        }
      });
      return;
    }

    if (type === 'get_entries') {
      const scenario = readScenario();
      const savedEntries = scenario.entries == null ? readSessionEntries(resumedSession) : [];
      const base: unknown[] = Array.isArray(scenario.entries) ? scenario.entries : savedEntries;
      const entries = [...base, ...liveEntries];
      // Like Pi: `since` returns the entries after a known id, and an unknown id is an error.
      const since = cmd.since;
      const at = since === undefined ? -1 : entries.findIndex((entry) => readId(entry) === since);
      if (since !== undefined && at === -1) {
        send({ id, type: 'response', command: 'get_entries', success: false, error: `Entry not found: ${since}` });
        return;
      }
      send({
        id,
        type: 'response',
        command: 'get_entries',
        success: true,
        data: {
          entries: entries.slice(at + 1),
          leafId: liveEntries.at(-1)?.id ?? scenario.leafId ?? savedEntries.at(-1)?.id ?? null
        }
      });
      return;
    }

    if (type === 'get_tree') {
      send({
        id,
        type: 'response',
        command: 'get_tree',
        success: true,
        data: (() => {
          const scenario = readScenario();
          return { tree: scenario.tree || [], leafId: scenario.leafId ?? null };
        })()
      });
      return;
    }

    if (type === 'get_session_stats') {
      send({
        id,
        type: 'response',
        command: 'get_session_stats',
        success: true,
        data: readScenario().stats || {
          tokens: { input: 100, output: 50, total: 150 },
          cost: 0.001,
          contextUsage: { tokens: 150, contextWindow: 128000, percent: 0.12 }
        }
      });
      return;
    }

    if (type === 'fork' && forkedId && resumedSession) {
      // Pi keeps the path before the chosen message.
      const byId = new Map<unknown, unknown>(readSessionEntries(resumedSession).map((entry) => [entry.id, entry]));
      const branch: unknown[] = [];
      let entry = byId.get(readProperty(byId.get(cmd.entryId), 'parentId'));
      while (entry) {
        branch.unshift(entry);
        entry = byId.get(readProperty(entry, 'parentId'));
      }
      forkedId = randomBytes(8).toString('hex');
      resumedSession = writeFork(resumedSession, forkedId, branch);
      send({ id, type: 'response', command: type, success: true, data: { cancelled: false } });
      return;
    }

    if (type === 'fork' || type === 'clone') {
      send({ id, type: 'response', command: type, success: true, data: { cancelled: false } });
      return;
    }

    if (type === 'clear_queue') {
      const removed = { steering: [...queue.steering], followUp: [...queue.followUp] };
      queue.steering = [];
      queue.followUp = [];
      send({
        id,
        type: 'response',
        command: 'clear_queue',
        success: true,
        data: removed
      });
      send({ type: 'queue_update', steering: [], followUp: [] });
      return;
    }

    if (type === 'steer') {
      queue.steering.push(textOf(cmd.message));
      send({ id, type: 'response', command: 'steer', success: true });
      send({ type: 'queue_update', steering: queue.steering, followUp: queue.followUp });
      return;
    }

    if (type === 'follow_up') {
      queue.followUp.push(textOf(cmd.message));
      send({ id, type: 'response', command: 'follow_up', success: true });
      send({ type: 'queue_update', steering: queue.steering, followUp: queue.followUp });
      return;
    }

    if (type === 'abort') {
      repairReported();
      abortRequested = true;
      isStreaming = false;
      send({ id, type: 'response', command: 'abort', success: true });
      send({ type: 'agent_end', messages: [], willRetry: false });
      send({ type: 'agent_settled' });
      return;
    }

    if (type === 'compact') {
      send({
        id,
        type: 'response',
        command: 'compact',
        success: true,
        data: { tokensBefore: 10000, tokensAfter: 2000, estimatedTokensAfter: 2000, cost: 0.02 }
      });
      send({ type: 'compaction_start', reason: 'manual' });
      send({
        type: 'compaction_end',
        result: { tokensBefore: 10000, tokensAfter: 2000, estimatedTokensAfter: 2000, cost: 0.02 },
        aborted: false,
        willRetry: false
      });
      return;
    }

    if (type === 'prompt') {
      // Like Pi, a prompt needs its text: accepting an empty one hid a daemon that sent none (#106, #113).
      if (typeof cmd.message !== 'string') {
        send({ id, type: 'response', command: 'prompt', success: false, error: 'prompt requires a text message' });
        return;
      }
      // Like Pi, an extension command runs at once, also during a run, and records no message.
      if (cmd.message.startsWith('/piframe-surface-repair ')) {
        send({ id, type: 'response', command: 'prompt', success: true, data: { disposition: 'handled' } });
        repairReported();
        return;
      }
      if (isStreaming && !cmd.streamingBehavior) {
        send({
          id,
          type: 'response',
          command: 'prompt',
          success: false,
          error: 'Streaming active. Use streamingBehavior: steer or followUp.'
        });
        return;
      }

      send({ id, type: 'response', command: 'prompt', success: true });
      isStreaming = true;
      abortRequested = false;

      const scenarioConfig = readScenario();
      const turn = scenarioConfig.turns?.[Math.min(promptCount++, scenarioConfig.turns.length - 1)];
      const events: ScenarioStep[] = turn ??
        scenarioConfig.events ?? [
          { delayMs: 10, event: { type: 'agent_start' } },
          { delayMs: 10, event: { type: 'turn_start' } },
          { event: { type: 'message_start', message: { role: 'user', content: cmd.message, timestamp: Date.now() } } },
          { event: { type: 'message_end', message: { role: 'user', content: cmd.message, timestamp: Date.now() } } },
          { delayMs: 10, event: { type: 'message_start', message: { role: 'assistant', content: [] } } },
          {
            delayMs: 10,
            event: {
              type: 'message_update',
              usage: { input: 100, output: 5, total: 105 },
              assistantMessageEvent: { type: 'text_start', contentIndex: 0 }
            }
          },
          {
            delayMs: 10,
            event: {
              type: 'message_update',
              usage: { input: 100, output: 15, total: 115 },
              assistantMessageEvent: { type: 'text_delta', contentIndex: 0, delta: 'Hello from fake-pi!' }
            }
          },
          {
            delayMs: 10,
            event: {
              type: 'message_update',
              usage: { input: 100, output: 20, total: 120 },
              assistantMessageEvent: { type: 'text_end', contentIndex: 0, content: 'Hello from fake-pi!' }
            }
          },
          {
            delayMs: 10,
            event: {
              type: 'message_end',
              message: { role: 'assistant', content: [{ type: 'text', text: 'Hello from fake-pi!' }] }
            }
          },
          {
            delayMs: 10,
            event: {
              type: 'turn_end',
              message: { role: 'assistant', content: [{ type: 'text', text: 'Hello from fake-pi!' }] },
              toolResults: []
            }
          },
          {
            delayMs: 10,
            event: {
              type: 'agent_end',
              messages: [{ role: 'assistant', content: [{ type: 'text', text: 'Hello from fake-pi!' }] }],
              willRetry: false
            }
          },
          { delayMs: 10, event: { type: 'agent_settled' } }
        ];

      // Pi writes the user's prompt even when a scenario does not echo it; an echoed prompt is recorded when sent.
      const baseLeaf = readId(
        (Array.isArray(scenarioConfig.entries) ? scenarioConfig.entries : readSessionEntries(resumedSession)).at(-1)
      );
      const echoesPrompt = events.some(
        (step) => readType(step.event) === 'message_end' && readProperty(readMessage(step.event), 'role') === 'user'
      );
      if (!echoesPrompt) recordMessage({ role: 'user', content: cmd.message, timestamp: Date.now() }, baseLeaf);

      for (const step of events) {
        if (abortRequested) break;
        if (step.delayMs) {
          await new Promise((r) => setTimeout(r, step.delayMs));
        }
        if (abortRequested) break;

        if (step.crash) {
          process.exit(step.exitCode || 1);
        }
        if (step.malformed) {
          sendRaw('{ malformed json line ...');
          continue;
        }
        if (step.awaitRepair) {
          await new Promise<void>((resolve) => {
            const timer = setTimeout(resolve, REPAIR_WAIT_MS);
            repairReported = () => {
              clearTimeout(timer);
              resolve();
            };
          });
          if (abortRequested) break;
        }
        if (step.writeFile) writeScenarioFile('writeFile', step.writeFile);
        if (step.appendFile) writeScenarioFile('appendFile', step.appendFile);
        if (step.event) {
          // Real Pi echoes the user's own prompt and stamps it with the send time; scenarios mark
          // those slots with {{prompt}} and "{{now}}".
          const prompt = typeof cmd.message === 'string' ? cmd.message : '';
          const raw = JSON.stringify(step.event);
          const event: unknown = raw.includes('{{')
            ? JSON.parse(
                raw
                  .split('{{prompt}}')
                  .join(JSON.stringify(prompt).slice(1, -1))
                  .split('"{{now}}"')
                  .join(String(Date.now()))
              )
            : step.event;
          if (readType(event) === 'message_end') recordMessage(readMessage(event), baseLeaf);
          send(event);
        }
      }

      isStreaming = false;
      return;
    }

    if (type === 'bash') {
      send({
        id,
        type: 'response',
        command: type,
        success: true,
        data: { output: `Fake command: ${cmd.command}`, exitCode: 0, cancelled: false, truncated: false }
      });
      return;
    }
    const supportedSetters = [
      'set_model',
      'set_thinking_level',
      'set_session_name',
      'set_auto_compaction',
      'set_auto_retry',
      'set_steering_mode',
      'set_follow_up_mode'
    ];
    send({
      id,
      type: 'response',
      command: type,
      success: supportedSetters.includes(type),
      data: {},
      error: supportedSetters.includes(type) ? undefined : `Unknown command type: ${type}`
    });
  };

  process.stdin.on('data', (chunk) => {
    inputBuffer += typeof chunk === 'string' ? chunk : decoder.write(chunk);
    while (true) {
      const idx = inputBuffer.indexOf('\n');
      if (idx === -1) break;
      const line = inputBuffer.slice(0, idx).replace(/\r$/, '');
      inputBuffer = inputBuffer.slice(idx + 1);
      void processLine(line);
    }
  });

  process.stdin.on('end', () => {
    process.exit(0);
  });
}

main().catch((err) => {
  console.error('fake-pi error:', err);
  process.exit(1);
});
