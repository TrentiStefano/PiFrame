import test from 'node:test';
import assert from 'node:assert/strict';
import { getGitStatus, getGitDiff, checkIsGitRepo, parseBranchHeader, readWorkspaceGit } from '../gitClient.js';
import * as path from 'path';
import * as fs from 'node:fs';
import * as os from 'node:os';
import { execFileSync } from 'node:child_process';

test('repository discovery retries a successful but empty rev-parse after an event loop stall', async () => {
  let calls = 0;
  const repo = await checkIsGitRepo(process.cwd(), async () => {
    calls++;
    return calls === 1 ? '' : process.cwd() + '\n';
  });
  assert.equal(repo.rootPath, process.cwd());
  assert.equal(calls, 2);
});

test('a genuinely empty file list is valid without a second Git process', async () => {
  let calls = 0;
  const output = await readWorkspaceGit('files', process.cwd(), async () => {
    calls++;
    return '';
  });
  assert.equal(output, '');
  assert.equal(calls, 1);
});

test('repository discovery retries a timed out probe once with a larger budget', async () => {
  const budgets: number[] = [];
  const repo = await checkIsGitRepo(process.cwd(), async (_args, _cwd, _accepted, timeout) => {
    budgets.push(timeout ?? 0);
    if (budgets.length === 1) throw Object.assign(new Error('timeout'), { killed: true });
    return process.cwd() + '\n';
  });
  assert.equal(repo.rootPath, process.cwd());
  assert.equal(budgets.length, 2);
  const [first, retry] = budgets;
  assert.ok(first && retry && retry > first);
});

test('repository discovery reports persistent timeouts instead of claiming the folder is not a repository', async () => {
  let calls = 0;
  await assert.rejects(
    checkIsGitRepo(process.cwd(), async () => {
      calls++;
      throw Object.assign(new Error('timeout'), { code: 'ETIMEDOUT' });
    }),
    { code: 'GIT_FAILED', message: /timed out/ }
  );
  assert.equal(calls, 2);
});

test('gitClient: detects current repository status', async () => {
  const currentCwd = process.cwd();
  const repoCheck = await checkIsGitRepo(currentCwd);
  assert.equal(repoCheck.isRepo, true, 'Current workspace must be recognized as a Git repo');
  assert.ok(repoCheck.rootPath, 'Root path must be non-empty');

  const status = await getGitStatus(currentCwd);
  assert.equal(status.isRepository, true);
  assert.ok(status.branch, 'Branch name must be present');
  assert.ok(Array.isArray(status.files));
});

test('gitClient: handles non-git directory gracefully without throwing', async () => {
  const root = path.parse(process.cwd()).root;
  const status = await getGitStatus(root);
  assert.equal(status.isRepository, false);
  assert.equal(status.files.length, 0);
  assert.equal(status.totalAdditions, 0);
});

test('gitClient: getGitDiff returns a string', async () => {
  const diff = await getGitDiff(process.cwd());
  assert.equal(typeof diff, 'string');
});

test('gitClient: parseWslPath and toWslUncPath helper functions', async () => {
  const { parseWslPath, toWslUncPath } = await import('../gitClient.js');
  if (process.platform === 'win32') {
    const wsl = parseWslPath('\\\\wsl.localhost\\Ubuntu\\home\\user\\repo');
    assert.ok(wsl);
    assert.equal(wsl.distro, 'Ubuntu');
    assert.equal(wsl.linuxPath, '/home/user/repo');
    assert.equal(wsl.uncPrefix, '\\\\wsl.localhost\\Ubuntu');

    const unc = toWslUncPath('/home/user/repo', wsl.uncPrefix);
    assert.equal(unc, '\\\\wsl.localhost\\Ubuntu\\home\\user\\repo');

    const wslDollar = parseWslPath('//wsl$/Debian/var/www/');
    assert.ok(wslDollar);
    assert.equal(wslDollar.distro, 'Debian');
    assert.equal(wslDollar.linuxPath, '/var/www');

    const nonWsl = parseWslPath('C:\\Users\\test');
    assert.equal(nonWsl, null);
  } else {
    const nonWin = parseWslPath('/home/user/repo');
    assert.equal(nonWin, null);
  }
});

function createTempRepo(t: test.TestContext): string {
  const repo = fs.mkdtempSync(path.join(os.tmpdir(), 'piframe-review-'));
  t.after(() => fs.rmSync(repo, { recursive: true, force: true }));
  execFileSync('git', ['init', '-q'], { cwd: repo });
  execFileSync('git', ['config', 'user.email', 'test@example.com'], { cwd: repo });
  execFileSync('git', ['config', 'user.name', 'PiFrame Test'], { cwd: repo });
  return repo;
}

function git(repo: string, ...args: string[]): void {
  execFileSync('git', args, { cwd: repo, stdio: 'ignore' });
}

test('gitClient: branch header gives branch, unborn and detached states', () => {
  const check = (output: string, branch: string | null, unborn: boolean) => {
    const header = parseBranchHeader(output);
    assert.deepEqual(header && { length: header.length, branch: header.branch, unborn: header.unborn }, {
      length: output.indexOf('\0') + 1,
      branch,
      unborn
    });
  };
  check('## main...origin/main [ahead 1]\0 M a.txt\0', 'main', false);
  check('## feature/x\0', 'feature/x', false);
  check('## No commits yet on main\0', 'main', true);
  check('## Initial commit on master\0', 'master', true);
  check('## HEAD (no branch)\0', null, false);
  assert.equal(parseBranchHeader(' M a.txt\0'), null);
});

test('gitClient: branch header gives the commits ahead of and behind a live upstream', () => {
  const counts = (output: string) => {
    const header = parseBranchHeader(output);
    return header && { ahead: header.ahead, behind: header.behind };
  };
  assert.deepEqual(counts('## main...origin/main [ahead 1]\0'), { ahead: 1, behind: 0 });
  assert.deepEqual(counts('## main...origin/main [behind 3]\0'), { ahead: 0, behind: 3 });
  assert.deepEqual(counts('## main...origin/main [ahead 2, behind 5]\0 M a.txt\0'), { ahead: 2, behind: 5 });
  assert.deepEqual(counts('## main...origin/main\0'), { ahead: 0, behind: 0 });
  // No upstream, a deleted upstream, an unborn branch and a detached HEAD have nothing to compare.
  assert.deepEqual(counts('## main...origin/main [gone]\0'), { ahead: null, behind: null });
  assert.deepEqual(counts('## feature/x\0'), { ahead: null, behind: null });
  assert.deepEqual(counts('## No commits yet on main\0'), { ahead: null, behind: null });
  assert.deepEqual(counts('## HEAD (no branch)\0'), { ahead: null, behind: null });
});

test('gitClient: status counts commits to push and to pull against the upstream', async (t) => {
  const remote = fs.mkdtempSync(path.join(os.tmpdir(), 'piframe-remote-'));
  t.after(() => fs.rmSync(remote, { recursive: true, force: true }));
  execFileSync('git', ['init', '-q', '--bare'], { cwd: remote });
  const repo = createTempRepo(t);
  fs.writeFileSync(path.join(repo, 'a.txt'), 'one\n');
  git(repo, 'add', 'a.txt');
  git(repo, 'commit', '-q', '-m', 'first');
  git(repo, 'remote', 'add', 'origin', remote);
  git(repo, 'push', '-q', '-u', 'origin', 'HEAD');

  assert.deepEqual(pick(await getGitStatus(repo)), { ahead: 0, behind: 0 });

  git(repo, 'commit', '-q', '--allow-empty', '-m', 'local');
  assert.deepEqual(pick(await getGitStatus(repo)), { ahead: 1, behind: 0 });

  git(repo, 'push', '-q');
  git(repo, 'reset', '-q', '--hard', 'HEAD~1');
  assert.deepEqual(pick(await getGitStatus(repo)), { ahead: 0, behind: 1 });

  git(repo, 'branch', '-q', '--unset-upstream');
  assert.deepEqual(pick(await getGitStatus(repo)), { ahead: undefined, behind: undefined });
});

function pick(status: { ahead?: number; behind?: number }): { ahead?: number; behind?: number } {
  return { ahead: status.ahead, behind: status.behind };
}

test('gitClient: status reports branch on a branch and the short commit when detached', async (t) => {
  const repo = createTempRepo(t);
  fs.writeFileSync(path.join(repo, 'a.txt'), 'one\n');
  git(repo, 'add', 'a.txt');
  git(repo, 'commit', '-q', '-m', 'first');
  git(repo, 'switch', '-q', '-c', 'topic');
  fs.writeFileSync(path.join(repo, 'a.txt'), 'two\n');

  const onBranch = await getGitStatus(repo);
  assert.equal(onBranch.branch, 'topic');
  assert.deepEqual(
    onBranch.files.map((file) => [file.path, file.status]),
    [['a.txt', 'modified']]
  );

  git(repo, 'checkout', '-q', '--detach');
  const detached = await getGitStatus(repo);
  assert.match(detached.branch ?? '', /^HEAD \([0-9a-f]+\)$/);
  assert.equal(detached.files.length, 1);
});

test('gitClient: reports net HEAD-to-working-tree counts including staged and unstaged edits', async (t) => {
  const repo = createTempRepo(t);
  fs.writeFileSync(path.join(repo, 'tracked.txt'), 'before\nstays\n');
  git(repo, 'add', 'tracked.txt');
  git(repo, 'commit', '-qm', 'base');

  fs.writeFileSync(path.join(repo, 'tracked.txt'), 'staged\nstays\n');
  git(repo, 'add', 'tracked.txt');
  fs.writeFileSync(path.join(repo, 'tracked.txt'), 'staged\nworking\n');

  const status = await getGitStatus(repo);
  assert.deepEqual(
    status.files.map(({ path: file, additions, deletions }) => ({ file, additions, deletions })),
    [{ file: 'tracked.txt', additions: 2, deletions: 2 }]
  );
  assert.equal(status.totalAdditions, 2);
  assert.equal(status.totalDeletions, 2);
  const diff = await getGitDiff(repo, 'tracked.txt');
  assert.match(diff, /-before/);
  assert.match(diff, /\+staged/);
  assert.match(diff, /-stays/);
  assert.match(diff, /\+working/);
});

test('gitClient: clean tracked files have no review diff or fabricated additions', async (t) => {
  const repo = createTempRepo(t);
  fs.writeFileSync(path.join(repo, 'clean.txt'), 'unchanged\n');
  git(repo, 'add', 'clean.txt');
  git(repo, 'commit', '-qm', 'base');

  const status = await getGitStatus(repo);
  assert.equal(status.files.length, 0);
  assert.equal(status.totalAdditions, 0);
  assert.equal(status.totalDeletions, 0);
  assert.equal(await getGitDiff(repo, 'clean.txt'), '');
});

test('gitClient: counts untracked multiline files without a final newline', async (t) => {
  const repo = createTempRepo(t);
  fs.writeFileSync(path.join(repo, 'new file.txt'), 'first\nsecond');

  const status = await getGitStatus(repo);
  assert.equal(status.files[0]?.path, 'new file.txt');
  assert.equal(status.files[0]?.additions, 2);
  assert.equal(status.files[0]?.deletions, 0);
  assert.equal(status.totalAdditions, 2);
  assert.equal(status.totalDeletions, 0);
  const diff = await getGitDiff(repo, 'new file.txt');
  assert.match(diff, /\+first/);
  assert.match(diff, /\+second/);
  assert.match(diff, /No newline at end of file/);
});

test('gitClient: counts multiple untracked files across bounded numstat batches', async (t) => {
  const repo = createTempRepo(t);
  for (let i = 0; i < 17; i++) {
    fs.writeFileSync(path.join(repo, `file-${i}.txt`), `line ${i}\n`);
  }

  const status = await getGitStatus(repo);
  assert.equal(status.files.length, 17);
  assert.equal(status.totalAdditions, 17);
  assert.equal(status.totalDeletions, 0);
});

test('gitClient: supports an unborn repository with staged files', async (t) => {
  const repo = createTempRepo(t);
  fs.writeFileSync(path.join(repo, 'first commit.txt'), 'one\ntwo\n');
  git(repo, 'add', 'first commit.txt');

  const status = await getGitStatus(repo);
  assert.equal(status.files[0]?.path, 'first commit.txt');
  assert.equal(status.files[0]?.additions, 2);
  assert.equal(status.totalAdditions, 2);
  const diff = await getGitDiff(repo, 'first commit.txt');
  assert.match(diff, /\+one/);
  assert.match(diff, /\+two/);
});

test('gitClient: parses NUL numstat paths and rename paths containing spaces', async (t) => {
  const repo = createTempRepo(t);
  fs.writeFileSync(path.join(repo, 'old name.txt'), 'one\ntwo\nthree\nfour\n');
  git(repo, 'add', 'old name.txt');
  git(repo, 'commit', '-qm', 'base');
  git(repo, 'mv', 'old name.txt', 'new name.txt');
  const renamed = await getGitStatus(repo);
  assert.equal(renamed.files[0]?.path, 'new name.txt');
  assert.equal(renamed.files[0]?.status, 'renamed');
  assert.match(await getGitDiff(repo, 'new name.txt'), /rename from old name.txt/);

  const specialPath = 'special #1 café name.txt';
  fs.writeFileSync(path.join(repo, specialPath), 'a\nb');
  const status = await getGitStatus(repo);
  const special = status.files.find((file) => file.path === specialPath);
  assert.ok(special);
  assert.equal(special.additions, 2);
  assert.equal(special.deletions, 0);

  fs.writeFileSync(path.join(repo, 'literal [a].txt'), 'literal\n');
  fs.writeFileSync(path.join(repo, 'literal a.txt'), 'glob match\n');
  assert.match(await getGitDiff(repo, 'literal [a].txt'), /\+literal/);
});

test('gitClient: binary files report zero line counts and retain binary diff output', async (t) => {
  const repo = createTempRepo(t);
  const bytes = Buffer.from([0, 1, 2, 255, 0]);
  fs.writeFileSync(path.join(repo, 'binary.bin'), bytes);

  const status = await getGitStatus(repo);
  assert.equal(status.files[0]?.additions, 0);
  assert.equal(status.files[0]?.deletions, 0);
  assert.equal(status.totalAdditions, 0);
  assert.equal(status.totalDeletions, 0);
  assert.match(await getGitDiff(repo, 'binary.bin'), /Binary files .* differ/);
});

// Without --exec, wsl.exe joins the command into one line for the distro's shell, and bash
// rejects the `(` of a `:(literal)` pathspec (issue #159). With --exec, Git gets each argument as is.
test('gitClient: runs Git in WSL without a shell, so pathspecs reach Git unchanged', async () => {
  const { wslGitArguments } = await import('../gitClient.js');
  const gitArgs = ['-c', 'safe.directory=*', 'diff', 'HEAD', '--', ':(literal)packages/a b/c.dart'];
  const args = wslGitArguments({ distro: 'Ubuntu', linuxPath: '/home/user/repo', uncPrefix: '' }, gitArgs);
  const exec = args.indexOf('--exec');
  assert.ok(exec >= 0, `wsl.exe must run Git with --exec, got: ${args.join(' ')}`);
  assert.deepEqual(args.slice(exec + 1), ['git', ...gitArgs]);
  assert.deepEqual(args.slice(0, exec), ['-d', 'Ubuntu', '--cd', '/home/user/repo']);
});

// Opt-in: set PIFRAME_TEST_WSL_REPO to the WSL UNC path of a Git repository
// (for example \\wsl.localhost\Ubuntu\home\user\repo) to run this check.
test('gitClient: detects WSL repository if WSL path exists', async () => {
  const testWslPath = process.env.PIFRAME_TEST_WSL_REPO;
  const fs = await import('fs');
  if (testWslPath && fs.existsSync(testWslPath)) {
    const res = await checkIsGitRepo(testWslPath);
    assert.equal(res.isRepo, true);
    assert.ok(res.rootPath);

    const status = await getGitStatus(testWslPath);
    assert.equal(status.isRepository, true);
    assert.ok(status.branch);
    // A per-file diff passes a `:(literal)` pathspec, which a shell would reject (issue #159).
    assert.equal(typeof (await getGitDiff(testWslPath, 'README.md')), 'string');
  }
});
