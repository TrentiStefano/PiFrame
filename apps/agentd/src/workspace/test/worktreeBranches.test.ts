import test from 'node:test';
import assert from 'node:assert/strict';
import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';
import { execFileSync } from 'node:child_process';
import { WorkspaceService } from '../WorkspaceService.js';
import { errorCode, readProperty } from '../../errors/errors.js';

// #175: a branch checked out in another worktree failed to switch with Git's raw "already checked out" error,
// and nothing said where the branch was or how to reach it.

function detailOf(err: unknown, key: string): unknown {
  return readProperty(readProperty(err, 'details'), key);
}

/** A repository in `<base>/main` with `side` checked out in the worktree `<base>/side`. */
function repoWithWorktree() {
  const base = fs.realpathSync.native(fs.mkdtempSync(path.join(os.tmpdir(), 'pi-worktree-test-')));
  const root = path.join(base, 'main');
  const side = path.join(base, 'side');
  fs.mkdirSync(root);
  const git = (args: string[], cwd = root) => execFileSync('git', args, { cwd, encoding: 'utf8' });
  git(['init', '-q', '-b', 'main']);
  git(['config', 'user.email', 'test@example.com']);
  git(['config', 'user.name', 'PiFrame Test']);
  fs.writeFileSync(path.join(root, 'file.txt'), 'initial\n');
  git(['add', 'file.txt']);
  git(['commit', '-qm', 'initial commit']);
  git(['branch', 'side']);
  git(['worktree', 'add', '-q', side, 'side']);
  return {
    root,
    side,
    git,
    /**
     * Leave the folder in place but break its link back to the repository, so Git calls the worktree prunable:
     * what Windows Git's UNC links look like to Git in WSL.
     */
    breakLinks() {
      fs.rmSync(path.join(side, '.git'));
    },
    cleanup: () => fs.rmSync(base, { recursive: true, force: true })
  };
}

function sameFolder(actual: unknown, expected: string): void {
  assert.equal(typeof actual, 'string');
  assert.equal(path.resolve(String(actual)).toLowerCase(), path.resolve(expected).toLowerCase());
}

test('listBranches names the other worktree that holds a branch', async () => {
  const repo = repoWithWorktree();
  try {
    const { branches } = await new WorkspaceService().listBranches(repo.root);
    const side = branches.find((branch) => branch.name === 'side');
    sameFolder(side?.worktree?.path, repo.side);
    assert.equal(side?.worktree?.state, 'ok');
    assert.equal(branches.find((branch) => branch.name === 'main')?.worktree ?? null, null, 'not the session folder');
  } finally {
    repo.cleanup();
  }
});

test('switching to a branch held by another worktree is a coded error with its folder', async () => {
  const repo = repoWithWorktree();
  try {
    await assert.rejects(new WorkspaceService().switchBranch(repo.root, 'side'), (err) => {
      assert.equal(errorCode(err), 'BRANCH_IN_WORKTREE');
      sameFolder(detailOf(err, 'worktreePath'), repo.side);
      assert.equal(detailOf(err, 'worktreeState'), 'ok');
      return true;
    });
    assert.equal(repo.git(['branch', '--show-current']).trim(), 'main');
  } finally {
    repo.cleanup();
  }
});

test('a worktree with broken links but an existing folder is reported and repaired, not pruned', async () => {
  const repo = repoWithWorktree();
  try {
    repo.breakLinks();
    const service = new WorkspaceService();
    const before = (await service.listBranches(repo.root)).branches.find((branch) => branch.name === 'side');
    assert.equal(before?.worktree?.state, 'brokenLinks');

    // Pruning is only for a missing folder: the work in this one must stay attached.
    await assert.rejects(service.switchBranch(repo.root, 'side', 'block', undefined, undefined, true), (err) => {
      assert.equal(errorCode(err), 'BRANCH_IN_WORKTREE');
      assert.equal(detailOf(err, 'worktreeState'), 'brokenLinks');
      return true;
    });

    const repaired = await service.repairWorktree(repo.root, before?.worktree?.path);
    assert.equal(repaired.state, 'ok');
    assert.equal(repo.git(['branch', '--show-current'], repo.side).trim(), 'side', 'the worktree works again');
  } finally {
    repo.cleanup();
  }
});

test('a worktree whose folder is gone is pruned on request, then the switch succeeds', async () => {
  const repo = repoWithWorktree();
  try {
    fs.rmSync(repo.side, { recursive: true, force: true });
    const service = new WorkspaceService();
    const listed = (await service.listBranches(repo.root)).branches.find((branch) => branch.name === 'side');
    assert.equal(listed?.worktree?.state, 'missing');

    await assert.rejects(service.switchBranch(repo.root, 'side'), (err) => {
      assert.equal(detailOf(err, 'worktreeState'), 'missing');
      return true;
    });
    const result = await service.switchBranch(repo.root, 'side', 'block', undefined, undefined, true);
    assert.equal(result.currentBranch, 'side');
  } finally {
    repo.cleanup();
  }
});

test('repairWorktree rejects a folder that is not one of the repository worktrees', async () => {
  const repo = repoWithWorktree();
  try {
    await assert.rejects(new WorkspaceService().repairWorktree(repo.root, os.tmpdir()), (err) => {
      assert.equal(errorCode(err), 'COMMAND_REJECTED');
      return true;
    });
  } finally {
    repo.cleanup();
  }
});
