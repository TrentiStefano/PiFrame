import test from 'node:test';
import assert from 'node:assert/strict';
import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';
import { execFileSync } from 'node:child_process';
import {
  WorkspaceWatcher,
  createWorkspaceWatchDeps,
  isRelevantChange,
  type WorkspaceWatchDeps
} from '../WorkspaceWatcher.js';

// Short delays keep the tests fast; the daemon uses the module's defaults.
const TEST_SETTLE_MS = 10;
const TEST_POLL_MS = 20;
const TEST_WAIT_STEP_MS = 5;
const TEST_WAIT_LIMIT_MS = 5_000;
const TEST_QUIET_MS = 80;

const delay = (ms: number) => new Promise((resolve) => setTimeout(resolve, ms));

async function waitFor(condition: () => boolean, limitMs = TEST_WAIT_LIMIT_MS): Promise<void> {
  const deadline = Date.now() + limitMs;
  while (!condition()) {
    if (Date.now() > deadline) throw new Error('condition not met in time');
    await delay(TEST_WAIT_STEP_MS);
  }
}

/** A repository whose file events and status the test controls by hand. */
function fakeRepo(options: { watchable?: boolean } = {}) {
  const repo = {
    signature: 'clean',
    signatureReads: 0,
    openSources: 0,
    onPath: null as ((relativePath: string | null) => void) | null,
    emitted: [] as Array<{ sessionIds: string[]; rootPath: string }>
  };
  const deps: WorkspaceWatchDeps = {
    resolveRoot: async (cwd) => (cwd.startsWith('/repo') ? '/repo' : null),
    readSignature: async () => {
      repo.signatureReads++;
      return repo.signature;
    },
    watchTree: (_root, onPath) => {
      if (options.watchable === false) return null;
      repo.onPath = onPath;
      repo.openSources++;
      return {
        close: () => {
          repo.openSources--;
          repo.onPath = null;
        }
      };
    },
    emit: (sessionIds, rootPath) => repo.emitted.push({ sessionIds: [...sessionIds].sort(), rootPath }),
    settleMs: TEST_SETTLE_MS,
    pollMs: TEST_POLL_MS
  };
  return { repo, deps };
}

test('WorkspaceWatcher: a file change that changes the Git status sends workspace.changed (#161)', async () => {
  const { repo, deps } = fakeRepo();
  const watcher = new WorkspaceWatcher(deps);
  try {
    watcher.watch('conn-1', 'session-a', '/repo');
    await waitFor(() => repo.onPath !== null && repo.signatureReads === 1);

    repo.signature = 'README.md modified';
    repo.onPath!('README.md');
    await waitFor(() => repo.emitted.length === 1);
    assert.deepEqual(repo.emitted[0], { sessionIds: ['session-a'], rootPath: '/repo' });

    // A file event that leaves the status as it was (a build writing an ignored file) sends nothing.
    repo.onPath!('build/out.js');
    await waitFor(() => repo.signatureReads === 3);
    await delay(TEST_QUIET_MS);
    assert.equal(repo.emitted.length, 1);
  } finally {
    watcher.dispose();
  }
});

test('WorkspaceWatcher: a burst of file events costs one status read', async () => {
  const { repo, deps } = fakeRepo();
  const watcher = new WorkspaceWatcher(deps);
  try {
    watcher.watch('conn-1', 'session-a', '/repo');
    await waitFor(() => repo.onPath !== null && repo.signatureReads === 1);
    repo.signature = 'many files';
    for (let i = 0; i < 50; i++) repo.onPath!(`src/file${i}.ts`);
    await waitFor(() => repo.emitted.length === 1);
    await delay(TEST_QUIET_MS);
    assert.equal(repo.signatureReads, 2);
    assert.equal(repo.emitted.length, 1);
  } finally {
    watcher.dispose();
  }
});

test('WorkspaceWatcher: polls the status where the tree cannot be watched (WSL)', async () => {
  const { repo, deps } = fakeRepo({ watchable: false });
  const watcher = new WorkspaceWatcher(deps);
  try {
    watcher.watch('conn-1', 'session-a', '/repo');
    await waitFor(() => repo.signatureReads >= 2);
    assert.equal(repo.emitted.length, 0);
    repo.signature = 'changed outside';
    await waitFor(() => repo.emitted.length === 1);
  } finally {
    watcher.dispose();
  }
});

test('WorkspaceWatcher: one watch per repository, shared by its sessions, closed with the last one', async () => {
  const { repo, deps } = fakeRepo();
  const watcher = new WorkspaceWatcher(deps);
  try {
    watcher.watch('conn-1', 'session-a', '/repo');
    watcher.watch('conn-2', 'session-b', '/repo/packages/app');
    watcher.watch('conn-1', 'session-c', '/elsewhere');
    await waitFor(() => repo.onPath !== null);
    await delay(TEST_QUIET_MS);
    assert.equal(repo.openSources, 1);

    repo.signature = 'changed';
    repo.onPath!('a.txt');
    await waitFor(() => repo.emitted.length === 1);
    assert.deepEqual(repo.emitted[0]?.sessionIds, ['session-a', 'session-b']);

    watcher.unwatch('conn-1', 'session-a');
    assert.equal(repo.openSources, 1);
    watcher.dropConnection('conn-2');
    assert.equal(repo.openSources, 0);
  } finally {
    watcher.dispose();
  }
});

test('WorkspaceWatcher: a watch removed before its root resolves never opens', async () => {
  const { repo, deps } = fakeRepo();
  const watcher = new WorkspaceWatcher(deps);
  try {
    watcher.watch('conn-1', 'session-a', '/repo');
    watcher.unwatch('conn-1', 'session-a');
    await delay(TEST_QUIET_MS);
    assert.equal(repo.openSources, 0);
  } finally {
    watcher.dispose();
  }
});

test('WorkspaceWatcher: inside .git only HEAD, the index and refs matter', () => {
  assert.equal(isRelevantChange(null), true);
  assert.equal(isRelevantChange('src/main.ts'), true);
  assert.equal(isRelevantChange('src\\main.ts'), true);
  assert.equal(isRelevantChange('.git/HEAD'), true);
  assert.equal(isRelevantChange('.git\\index'), true);
  assert.equal(isRelevantChange('.git/refs/heads/main'), true);
  assert.equal(isRelevantChange('.git/packed-refs'), true);
  assert.equal(isRelevantChange('.git/objects/ab/cdef'), false);
  assert.equal(isRelevantChange('.git/index.lock'), false);
  assert.equal(isRelevantChange('.git/logs/HEAD'), false);
  assert.equal(isRelevantChange('.git'), false);
});

test('WorkspaceWatcher: notices a file edited on disk in a real repository (#161)', async () => {
  const repo = fs.mkdtempSync(path.join(os.tmpdir(), 'piframe-watch-'));
  const git = (...args: string[]) => execFileSync('git', args, { cwd: repo, stdio: 'ignore' });
  git('init', '-q');
  git('config', 'user.email', 'test@example.com');
  git('config', 'user.name', 'Test');
  fs.writeFileSync(path.join(repo, 'notes.txt'), 'one\n');
  git('add', '.');
  git('commit', '-qm', 'init');

  const emitted: string[][] = [];
  const real = createWorkspaceWatchDeps();
  let reads = 0;
  const watcher = new WorkspaceWatcher({
    ...real,
    readSignature: async (root) => {
      const signature = await real.readSignature(root);
      reads++;
      return signature;
    },
    emit: (sessionIds) => emitted.push([...sessionIds]),
    settleMs: TEST_SETTLE_MS,
    pollMs: TEST_POLL_MS
  });
  try {
    watcher.watch('conn-1', 'session-a', repo);
    // The first read is the baseline; an edit before it ends would be part of it.
    await waitFor(() => reads >= 1);
    await delay(TEST_QUIET_MS);
    assert.equal(emitted.length, 0);

    fs.writeFileSync(path.join(repo, 'notes.txt'), 'one\ntwo\n');
    await waitFor(() => emitted.length >= 1);
    const afterEdit = emitted.length;

    // The same line counts (+1) with different content must still be noticed: the diff changed.
    fs.writeFileSync(path.join(repo, 'notes.txt'), 'one\nTWO, longer\n');
    await waitFor(() => emitted.length > afterEdit);
    const afterSecondEdit = emitted.length;

    // Status reads must not feed themselves: nothing more arrives while the tree is quiet.
    await delay(TEST_QUIET_MS * 4);
    assert.equal(emitted.length, afterSecondEdit);
  } finally {
    watcher.dispose();
    fs.rmSync(repo, { recursive: true, force: true });
  }
});
