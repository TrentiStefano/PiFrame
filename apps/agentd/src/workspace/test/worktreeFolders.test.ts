import test from 'node:test';
import assert from 'node:assert/strict';
import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';
import { execFileSync } from 'node:child_process';
import { WorkspaceService } from '../WorkspaceService.js';
import { errorCode } from '../../errors/errors.js';

// #178 (part of #176): the workspace commands act on another worktree of the session's repository when asked,
// so Git Changes can show the folder the agent works in.

/** A repository in `<base>/main` with `side` checked out in the worktree `<base>/side`, and an unrelated repository. */
function repoWithWorktree() {
  const base = fs.realpathSync.native(fs.mkdtempSync(path.join(os.tmpdir(), 'pi-worktree-folder-test-')));
  const root = path.join(base, 'main');
  const side = path.join(base, 'side');
  const other = path.join(base, 'other');
  const git = (args: string[], cwd: string) => execFileSync('git', args, { cwd, encoding: 'utf8' });
  for (const folder of [root, other]) {
    fs.mkdirSync(folder);
    git(['init', '-q', '-b', 'main'], folder);
    git(['config', 'user.email', 'test@example.com'], folder);
    git(['config', 'user.name', 'PiFrame Test'], folder);
    git(['config', 'core.autocrlf', 'false'], folder);
    fs.writeFileSync(path.join(folder, 'file.txt'), 'initial\n');
    git(['add', 'file.txt'], folder);
    git(['commit', '-qm', 'initial commit'], folder);
  }
  git(['branch', 'side'], root);
  git(['worktree', 'add', '-q', side, 'side'], root);
  return { root, side, other, cleanup: () => fs.rmSync(base, { recursive: true, force: true }) };
}

function same(actual: unknown, expected: string): boolean {
  return typeof actual === 'string' && path.resolve(actual).toLowerCase() === path.resolve(expected).toLowerCase();
}

test('listWorktrees lists the session folder first, then the other worktrees with their branch', async () => {
  const repo = repoWithWorktree();
  try {
    const { folders } = await new WorkspaceService().listWorktrees(repo.root);
    assert.equal(folders.length, 2);
    assert.ok(same(folders[0]?.path, repo.root));
    assert.equal(folders[0]?.isSessionFolder, true);
    assert.equal(folders[0]?.branch, 'main');
    assert.equal(folders[0]?.state, 'ok');
    assert.ok(same(folders[1]?.path, repo.side));
    assert.equal(folders[1]?.isSessionFolder, false);
    assert.equal(folders[1]?.branch, 'side');
    assert.equal(folders[1]?.state, 'ok');
  } finally {
    repo.cleanup();
  }
});

test('listWorktrees from a linked worktree marks it as the session folder', async () => {
  const repo = repoWithWorktree();
  try {
    const { folders } = await new WorkspaceService().listWorktrees(repo.side);
    assert.ok(same(folders[0]?.path, repo.side));
    assert.equal(folders[0]?.isSessionFolder, true);
    assert.ok(
      folders.some(
        (folder: { path: string; isSessionFolder: boolean }) => same(folder.path, repo.root) && !folder.isSessionFolder
      )
    );
  } finally {
    repo.cleanup();
  }
});

test('resolveFolder keeps the session folder when no folder is given', async () => {
  const repo = repoWithWorktree();
  try {
    const service = new WorkspaceService();
    assert.equal(await service.resolveFolder(repo.root, undefined), repo.root);
    assert.equal(await service.resolveFolder(repo.root, null), repo.root);
    assert.equal(await service.resolveFolder(repo.root, repo.root), repo.root);
  } finally {
    repo.cleanup();
  }
});

test('resolveFolder accepts a worktree of the session repository, and status reads that worktree', async () => {
  const repo = repoWithWorktree();
  try {
    const service = new WorkspaceService();
    fs.writeFileSync(path.join(repo.side, 'agent.txt'), 'written in the worktree\n');
    const folder = await service.resolveFolder(repo.root, repo.side);
    assert.ok(same(folder, repo.side));
    const status = await service.getStatus(folder, true);
    assert.ok(same(status.rootPath, repo.side));
    assert.ok(status.files.some((file) => file.path === 'agent.txt'));
    const rootStatus = await service.getStatus(repo.root, true);
    assert.ok(!rootStatus.files.some((file) => file.path === 'agent.txt'), 'the session folder is untouched');
  } finally {
    repo.cleanup();
  }
});

test('resolveFolder rejects a folder outside the session repository', async () => {
  const repo = repoWithWorktree();
  try {
    const service = new WorkspaceService();
    for (const folder of [repo.other, path.join(repo.side, '..'), path.join(repo.side, 'sub'), '', 42]) {
      await assert.rejects(
        service.resolveFolder(repo.root, folder),
        (err: unknown) => errorCode(err) === 'COMMAND_REJECTED',
        `rejects ${String(folder)}`
      );
    }
  } finally {
    repo.cleanup();
  }
});

test('resolveFolder rejects a worktree whose links are broken', async () => {
  const repo = repoWithWorktree();
  try {
    fs.rmSync(path.join(repo.side, '.git'));
    await assert.rejects(
      new WorkspaceService().resolveFolder(repo.root, repo.side),
      (err: unknown) => errorCode(err) === 'COMMAND_REJECTED'
    );
  } finally {
    repo.cleanup();
  }
});
