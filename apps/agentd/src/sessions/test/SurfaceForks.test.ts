import test from 'node:test';
import * as assert from 'node:assert/strict';
import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';
import { createHash } from 'node:crypto';
import { SessionIndex } from '../SessionIndex.js';
import { SessionRegistry } from '../SessionRegistry.js';
import { Session } from '../Session.js';
import { transcriptMessagePage } from '../../journal/transcriptMessagePage.js';
import { ConnectionManager } from '../../server/wsServer.js';
import type { JsonRecord } from '../../errors/errors.js';

const root = fs.mkdtempSync(path.join(os.tmpdir(), 'surface-forks-'));
const previousHome = process.env.PI_FRAME_HOME;
process.env.PI_FRAME_HOME = path.join(root, 'frame');
const sessionsDir = path.join(root, 'sessions');
fs.mkdirSync(sessionsDir);
test.after(() => {
  if (previousHome === undefined) delete process.env.PI_FRAME_HOME;
  else process.env.PI_FRAME_HOME = previousHome;
  fs.rmSync(root, { recursive: true, force: true, maxRetries: 5, retryDelay: 100 });
});

/** Pi as far as forking goes: `--fork` copies every entry under its own id, `fork` keeps the path before an entry. */
const workerFile = path.join(root, 'pi.cjs');
fs.writeFileSync(
  workerFile,
  `
const fs = require('fs');
const path = require('path');
const dir = ${JSON.stringify(sessionsDir)};
const flag = (name) => process.argv.includes(name) ? process.argv[process.argv.indexOf(name) + 1] : undefined;
const read = (file) => fs.readFileSync(file, 'utf8').split('\\n').filter(Boolean).map((line) => JSON.parse(line));
let id = flag('--session-id');
let file = flag('--session');
function write(entries, parentSession) {
  file = path.join(dir, id + '.jsonl');
  const header = { type: 'session', id, cwd: process.cwd(), parentSession };
  fs.writeFileSync(file, [header, ...entries].map((entry) => JSON.stringify(entry)).join('\\n') + '\\n');
}
if (flag('--fork')) write(read(flag('--fork')).filter((e) => e.type !== 'session'), flag('--fork'));
if (!file) write([]);
if (!id) id = read(file)[0].id;
let buffer = '';
process.stdin.setEncoding('utf8');
process.stdin.on('data', (chunk) => {
  buffer += chunk;
  while (buffer.includes('\\n')) {
    const index = buffer.indexOf('\\n');
    const request = JSON.parse(buffer.slice(0, index));
    buffer = buffer.slice(index + 1);
    const entries = read(file).filter((e) => e.type !== 'session');
    let data = {};
    if (request.type === 'get_state') data = { sessionId: id, sessionFile: file, thinkingLevel: 'low' };
    if (request.type === 'get_entries') data = { entries, leafId: entries.at(-1)?.id ?? null };
    if (request.type === 'fork') {
      const byId = new Map(entries.map((e) => [e.id, e]));
      const branch = [];
      for (let e = byId.get(byId.get(request.entryId ?? request.arguments?.entryId).parentId); e; e = byId.get(e.parentId))
        branch.unshift(e);
      const parent = file;
      id = 'forked-' + Math.random().toString(16).slice(2);
      write(branch, parent);
      data = { cancelled: false };
    }
    process.stdout.write(JSON.stringify({ type: 'response', id: request.id, command: request.type, success: true, data }) + '\\n');
  }
});
`
);

function plan(text: string) {
  return {
    schemaVersion: 1,
    title: 'Plan',
    alternative: text,
    message: {
      version: '1.0',
      createSurface: {
        surfaceId: 'plan',
        catalogId: 'piframe:1',
        components: [{ id: 'root', component: 'Text', text }]
      }
    }
  };
}

/** One answer under [parentId]: a question, a surface call and its result. */
function answer(key: string, parentId: string | null, revision: number, text: string, recorded = true): JsonRecord[] {
  const name = revision === 1 ? 'ui_render' : 'ui_update';
  const patch = { surfaceId: 'plan', baseRevision: revision - 1, data: [] };
  const definition = plan(text);
  const messages = [
    { role: 'user', content: 'Ask ' + key, timestamp: revision },
    {
      role: 'assistant',
      content: [
        { type: 'toolCall', name, id: 'call', arguments: recorded ? (revision === 1 ? definition : patch) : {} }
      ]
    },
    {
      role: 'toolResult',
      toolName: name,
      toolCallId: 'call',
      content: [{ type: 'text', text }],
      details: recorded ? { revision, definition } : undefined
    }
  ];
  return messages.map((message, index) => ({
    type: 'message',
    id: `${key}-${index}`,
    parentId: index === 0 ? parentId : `${key}-${index - 1}`,
    message
  }));
}

function writeSession(id: string, entries: JsonRecord[]) {
  const header = { type: 'session', id, cwd: process.cwd() };
  fs.writeFileSync(
    path.join(sessionsDir, id + '.jsonl'),
    [header, ...entries].map((entry) => JSON.stringify(entry)).join('\n') + '\n'
  );
}

/** A daemon over the same sessions and saved surfaces: a new one stands for a restart. */
function daemon() {
  return new SessionRegistry({
    piExecutablePath: workerFile,
    capabilities: { version: '0.99.2', supported: true, modes: ['rpc'], features: [] },
    workerIdleTimeoutMs: 0,
    connectionManager: new ConnectionManager(),
    checkTerminalOwner: async () => false,
    sessionIndex: new SessionIndex({ sessionsDir, cachePath: path.join(root, 'index.json') })
  });
}

/** Each surface call of a restored transcript, as "revision text". */
function revisions(session: Session) {
  return session.entries.flatMap((entry) => {
    const block = Array.isArray(entry.content) ? entry.content[0] : undefined;
    return entry.role === 'assistant' && block ? [`${block.surfaceRevision} ${block.arguments?.alternative}`] : [];
  });
}

const saved = () => fs.readdirSync(path.join(root, 'frame', 'surfaces')).length;
const savedDirectory = (id: string) =>
  path.join(
    root,
    'frame',
    'surfaces',
    createHash('sha256')
      .update(JSON.stringify([id]))
      .digest('hex')
  );

async function withDaemon(run: (registry: SessionRegistry) => Promise<void>) {
  const registry = daemon();
  try {
    await run(registry);
  } finally {
    await registry.closeAll();
  }
}

/** first -> second on the active branch, with an abandoned sibling of second. */
function shared(recorded = true) {
  const first = answer('first', null, 1, 'Shared', recorded);
  const sibling = answer('sibling', 'first-2', 2, 'Sibling branch', recorded);
  return [...first, ...sibling, ...answer('second', 'first-2', 2, 'Later in the parent', recorded)];
}

test('a fork holds only the revisions before its branch point, whatever the parent does next', async () => {
  writeSession('parent-a', shared());
  let forkId = '';
  await withDaemon(async (registry) => {
    const parent = await registry.openSession('parent-a');
    assert.deepEqual(revisions(parent), ['1 Shared', '2 Later in the parent']);
    const fork = await registry.cloneSession('parent-a', 'second-0');
    forkId = fork.id;
    assert.deepEqual(revisions(fork), ['1 Shared']);
    await registry.closeWorker('parent-a');
    writeSession('parent-a', [...shared(), ...answer('third', 'second-2', 3, 'After the fork')]);
  });
  await withDaemon(async (registry) => {
    assert.deepEqual(revisions(await registry.openSession(forkId)), ['1 Shared']);
    await registry.deleteSession('parent-a');
  });
  await withDaemon(async (registry) => {
    const fork = await registry.openSession(forkId);
    assert.deepEqual(revisions(fork), ['1 Shared']);
    assert.doesNotMatch(JSON.stringify(fork.entries), /Sibling|parent/);
  });
});

test('a fork keeps a revision that only the daemon still holds, after its parent is deleted', async () => {
  writeSession('parent-b', shared());
  let forkId = '';
  let nestedId = '';
  await withDaemon(async (registry) => {
    await registry.openSession('parent-b');
  });
  writeSession('parent-b', shared(false));
  await withDaemon(async (registry) => {
    const fork = await registry.cloneSession('parent-b', 'second-0');
    forkId = fork.id;
    assert.deepEqual(revisions(fork), ['1 Shared']);
    nestedId = (await registry.cloneSession(forkId)).id;
    await registry.deleteSession('parent-b');
    await registry.deleteSession(forkId);
  });
  await withDaemon(async (registry) => {
    assert.deepEqual(revisions(await registry.openSession(nestedId)), ['1 Shared']);
  });
  assert.ok(!fs.existsSync(savedDirectory('parent-b')) && !fs.existsSync(savedDirectory(forkId)));
});

test('forking leaves no saved surfaces behind under a name no session has', async () => {
  writeSession('parent-c', shared());
  await withDaemon(async (registry) => {
    await registry.openSession('parent-c');
    const before = saved();
    const fork = await registry.cloneSession('parent-c', 'second-0');
    assert.ok(fs.existsSync(savedDirectory(fork.id)));
    assert.equal(saved(), before + 1);
  });
});

test('two forks publish the same revision number without mixing, and deleting one leaves the others', async () => {
  writeSession('parent-d', answer('first', null, 1, 'Shared'));
  await withDaemon(async (registry) => {
    const parent = await registry.openSession('parent-d');
    const left = await registry.cloneSession('parent-d');
    const right = await registry.cloneSession('parent-d');
    left.reconcileEntries(flat(answer('left', 'first-2', 2, 'Left fork')));
    right.reconcileEntries(flat(answer('right', 'first-2', 2, 'Right fork')));
    assert.deepEqual(revisions(left), ['1 Shared', '2 Left fork']);
    assert.deepEqual(revisions(right), ['1 Shared', '2 Right fork']);
    assert.deepEqual(revisions(parent), ['1 Shared']);
    await registry.deleteSession(left.id);
    assert.deepEqual(revisions(await registry.openSession('parent-d')), ['1 Shared']);
    assert.ok(fs.existsSync(savedDirectory(right.id)) && fs.existsSync(savedDirectory('parent-d')));
  });
});

const flat = (entries: JsonRecord[]) => entries.map((entry) => ({ ...(entry.message as JsonRecord), id: entry.id }));

test('older pages of a fork carry their revisions, and a damaged or missing saved copy is rebuilt', async () => {
  const long = [...answer('first', null, 1, 'Shared')];
  for (let i = 0; i < 40; i++)
    long.push(
      ...[
        { type: 'message', id: `q${i}`, parentId: long.at(-1)!.id, message: { role: 'user', content: 'More' } },
        { type: 'message', id: `a${i}`, parentId: `q${i}`, message: { role: 'assistant', content: 'Done' } }
      ]
    );
  writeSession('parent-e', long);
  let forkId = '';
  await withDaemon(async (registry) => {
    const fork = await registry.cloneSession('parent-e', 'q39');
    forkId = fork.id;
    const newest = transcriptMessagePage(fork.entries, 10);
    assert.doesNotMatch(JSON.stringify(newest.entries), /Shared/);
    const older = transcriptMessagePage(fork.entries, 100, newest.beforeId);
    assert.match(JSON.stringify(older.entries), /"surfaceRevision":1/);
  });
  const directory = savedDirectory(forkId);
  const [file] = fs.readdirSync(directory);
  for (const damage of [
    () => fs.writeFileSync(path.join(directory, file!), '{"revision":'),
    () => fs.rmSync(directory, { recursive: true })
  ]) {
    damage();
    await withDaemon(async (registry) => {
      assert.deepEqual(revisions(await registry.openSession(forkId)), ['1 Shared']);
    });
    assert.match(fs.readFileSync(path.join(directory, file!), 'utf8'), /Shared/);
  }
});
