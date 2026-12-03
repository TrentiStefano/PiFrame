import test from 'node:test';
import assert from 'node:assert/strict';
import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';
import { execFileSync } from 'node:child_process';
import { at, MockWebSocket, parseSent } from './fakes.js';
import { Dispatcher } from '../Dispatcher.js';
import { SessionRegistry } from '../../sessions/SessionRegistry.js';
import { ConnectionManager } from '../../server/wsServer.js';
import { Connection } from '../../server/connection.js';
import type { PcpCommandType } from '@piframe/pcp-ts';

// #178 (part of #176): the workspace commands take an optional `folder`, another worktree of the session's
// repository, and `workspace.listWorktrees` names those folders.

function repoWithWorktree() {
  const base = fs.realpathSync.native(fs.mkdtempSync(path.join(os.tmpdir(), 'pi-dispatcher-worktree-')));
  const root = path.join(base, 'main');
  const side = path.join(base, 'side');
  fs.mkdirSync(root);
  const git = (args: string[]) => execFileSync('git', args, { cwd: root, encoding: 'utf8' });
  git(['init', '-q', '-b', 'main']);
  git(['config', 'user.email', 'test@example.com']);
  git(['config', 'user.name', 'PiFrame Test']);
  git(['config', 'core.autocrlf', 'false']);
  fs.writeFileSync(path.join(root, 'file.txt'), 'initial\n');
  git(['add', 'file.txt']);
  git(['commit', '-qm', 'initial']);
  git(['worktree', 'add', '-q', '-b', 'side', side]);
  return { base, root, side, cleanup: () => fs.rmSync(base, { recursive: true, force: true }) };
}

async function setup(cwd: string) {
  const manager = new ConnectionManager();
  const registry = new SessionRegistry({
    piExecutablePath: 'node',
    capabilities: { version: '0.85.1', supported: true, modes: ['rpc'], features: [] },
    workerIdleTimeoutMs: 60000,
    connectionManager: manager
  });
  const session = await registry.createSession({ cwd });
  const dispatcher = new Dispatcher(registry, manager);
  const ws = new MockWebSocket();
  const conn = new Connection({
    ws,
    expectedToken: 'tok',
    daemonVersion: '0.1.0',
    startedAt: Date.now(),
    piInfo: { path: 'node', version: '0.85.1', supported: true },
    onCommand: async () => {},
    onClose: () => {}
  });
  conn.state = 'ready';
  let n = 0;
  const send = async (type: PcpCommandType, payload: Record<string, unknown>) => {
    const commandId = `c_${++n}`;
    await dispatcher.handle(conn, {
      protocol: 1,
      kind: 'command',
      id: `cmd_${n}`,
      ts: Date.now(),
      commandId,
      type,
      sessionId: session.id,
      payload
    });
    const reply = ws.sentMessages.map((m) => parseSent(m)).find((m) => m.commandId === commandId && m.kind !== 'ack');
    assert.ok(reply, `a reply to ${type}`);
    return reply;
  };
  return { send };
}

function same(actual: unknown, expected: string): boolean {
  return typeof actual === 'string' && path.resolve(actual).toLowerCase() === path.resolve(expected).toLowerCase();
}

test('workspace.listWorktrees and a folder on workspace.refresh show the other worktree', async () => {
  const repo = repoWithWorktree();
  try {
    const { send } = await setup(repo.root);
    fs.writeFileSync(path.join(repo.side, 'agent.txt'), 'agent work\n');

    const listed = await send('workspace.listWorktrees', {});
    assert.equal(at(listed, 'payload', 'state'), 'completed');
    assert.ok(same(at(listed, 'payload', 'data', 'folders', '1', 'path'), repo.side));

    const refreshed = await send('workspace.refresh', { folder: repo.side });
    assert.equal(at(refreshed, 'payload', 'state'), 'completed');
    assert.ok(same(at(refreshed, 'payload', 'data', 'rootPath'), repo.side));
    assert.equal(at(refreshed, 'payload', 'data', 'branch'), 'side');

    const files = await send('workspace.listFiles', { folder: repo.side });
    assert.ok(same(at(files, 'payload', 'data', 'rootPath'), repo.side));

    const branches = await send('workspace.listBranches', { folder: repo.side });
    assert.equal(at(branches, 'payload', 'data', 'currentBranch'), 'side');
  } finally {
    repo.cleanup();
  }
});

test('a folder outside the session repository is rejected', async () => {
  const repo = repoWithWorktree();
  try {
    const { send } = await setup(repo.root);
    const reply = await send('workspace.refresh', { folder: repo.base });
    assert.equal(reply.kind, 'error');
    assert.equal(at(reply, 'payload', 'code'), 'COMMAND_REJECTED');
  } finally {
    repo.cleanup();
  }
});
