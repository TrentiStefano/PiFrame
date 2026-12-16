import { execFile, type ExecFileOptionsWithStringEncoding } from 'node:child_process';
import { promisify } from 'node:util';
import * as fs from 'node:fs';
import * as path from 'node:path';
import type {
  WorkspaceBranchInfo,
  WorkspaceListBranchesResult,
  WorkspaceSwitchBranchResult,
  WorkspaceWorktreeInfo
} from '@piframe/pcp-ts';
import { createCodedError, errorCode, errorMessage, readProperty, type CodedError } from '../errors/errors.js';

const execFileAsync = promisify(execFile);

export type GitFileStatusCode = 'modified' | 'added' | 'deleted' | 'renamed' | 'untracked';

export interface GitFileChange {
  path: string;
  status: GitFileStatusCode;
  staged: boolean;
  unstaged: boolean;
  stagedStatus: string | null;
  unstagedStatus: string | null;
  additions: number;
  deletions: number;
}

export interface GitStatusResult {
  isRepository: boolean;
  rootPath?: string;
  branch?: string;
  files: GitFileChange[];
  totalAdditions: number;
  totalDeletions: number;
  /** Commits on the branch not yet on its upstream (to push). Absent without a live upstream. */
  ahead?: number;
  /** Commits on the upstream not yet on the branch (to pull). Absent without a live upstream. */
  behind?: number;
}

const EXEC_TIMEOUT_MS = 5000;

export interface WslPathInfo {
  distro: string;
  linuxPath: string;
  uncPrefix: string;
}

export function parseWslPath(cwd: string): WslPathInfo | null {
  if (process.platform !== 'win32') return null;
  const normalized = cwd
    .trim()
    .replace(/^[\\/]+/, '//')
    .replace(/\\/g, '/')
    .replace(/\/+$/, '');
  const match = normalized.match(/^\/\/(wsl(?:\.localhost|\$))\/([^\/]+)(?:\/(.*))?$/i);
  if (!match) return null;
  const host = match[1] ?? '';
  const distro = match[2] ?? '';
  const rest = match[3] || '';
  const linuxPath = ('/' + rest).replace(/\/+/g, '/').replace(/(.)\/$/, '$1');
  const uncPrefix = `\\\\${host}\\${distro}`;
  return { distro, linuxPath, uncPrefix };
}

export function toWslUncPath(linuxPath: string, uncPrefix: string): string {
  const rel = linuxPath.replace(/^\//, '').replace(/\//g, '\\');
  return path.normalize(rel ? `${uncPrefix}\\${rel}` : uncPrefix);
}

/**
 * The `wsl.exe` arguments that run Git with `gitArgs` in the distro's `linuxPath`. `--exec` starts Git
 * without the distro's shell, which would otherwise re-parse `(`, `*` and spaces in the arguments.
 */
export function wslGitArguments(wslInfo: WslPathInfo, gitArgs: string[]): string[] {
  return ['-d', wslInfo.distro, '--cd', wslInfo.linuxPath, '--exec', 'git', ...gitArgs];
}

async function executeGit(
  args: string[],
  cwd: string,
  acceptedExitCodes: number[] = [],
  timeoutMs: number = EXEC_TIMEOUT_MS
): Promise<string> {
  const wslInfo = parseWslPath(cwd);
  const gitArgs = ['-c', 'safe.directory=*', ...args];
  const run = async (
    command: string,
    commandArgs: string[],
    options: ExecFileOptionsWithStringEncoding
  ): Promise<string> => {
    try {
      return (await execFileAsync(command, commandArgs, options)).stdout;
    } catch (error: unknown) {
      const code = errorCode(error);
      if (typeof code === 'number' && acceptedExitCodes.includes(code)) {
        const stdout = readProperty(error, 'stdout');
        return typeof stdout === 'string' ? stdout : '';
      }
      throw error;
    }
  };

  if (wslInfo) {
    try {
      return await run('wsl.exe', wslGitArguments(wslInfo, gitArgs), {
        timeout: timeoutMs,
        windowsHide: true,
        maxBuffer: 10 * 1024 * 1024,
        encoding: 'utf8'
      });
    } catch (wslError: unknown) {
      if (errorCode(wslError) === 'ENOENT') {
        return await run('git', gitArgs, {
          cwd,
          timeout: timeoutMs,
          windowsHide: true,
          maxBuffer: 10 * 1024 * 1024,
          encoding: 'utf8'
        });
      }
      throw wslError;
    }
  }

  return await run('git', gitArgs, {
    cwd,
    timeout: timeoutMs,
    windowsHide: true,
    maxBuffer: 10 * 1024 * 1024,
    encoding: 'utf8',
    // Never block the daemon on a terminal credential prompt. No optional locks: `git status` must not rewrite
    // the index, which would wake the workspace watcher for nothing and race the user's own Git commands.
    env: { ...process.env, GIT_TERMINAL_PROMPT: '0', GIT_OPTIONAL_LOCKS: '0' }
  });
}

async function runGit(args: string[], cwd: string, trim = true, timeoutMs = EXEC_TIMEOUT_MS): Promise<string | null> {
  try {
    const stdout = await executeGit(args, cwd, [], timeoutMs);
    return trim ? stdout.trim() : stdout;
  } catch {
    return null;
  }
}

export async function runGitStrict(args: string[], cwd: string, timeoutMs = EXEC_TIMEOUT_MS): Promise<string> {
  try {
    return await executeGit(args, cwd, [], timeoutMs);
  } catch (cause: unknown) {
    const rawStderr = String(readProperty(cause, 'stderr') || errorMessage(cause) || 'Git command failed').trim();
    const error = Object.assign(createCodedError(rawStderr, 'GIT_FAILED'), {
      stderr: rawStderr,
      details: { args, exitCode: errorCode(cause), signal: readProperty(cause, 'signal') }
    });
    throw error;
  }
}

export const REMOTE_ACTIONS = ['fetch', 'pull', 'push', 'sync'];
const REMOTE_TIMEOUT_MS = 120_000;

/** fetch / pull (fast-forward only) / push (publishes a branch without upstream) / sync = pull then push. */
export async function runRemoteGitAction(cwd: string, action: string): Promise<void> {
  const git = (args: string[]) => runGitStrict(args, cwd, REMOTE_TIMEOUT_MS);
  const hasUpstream = await runGit(['rev-parse', '--abbrev-ref', '--symbolic-full-name', '@{u}'], cwd);
  const pull = () => git(['pull', '--ff-only', '--no-edit']);
  const push = () => git(hasUpstream ? ['push'] : ['push', '--set-upstream', 'origin', 'HEAD']);
  if (action === 'fetch') await git(['fetch', '--all', '--prune']);
  else if (action === 'pull') await pull();
  else if (action === 'push') await push();
  else {
    if (hasUpstream) await pull();
    await push();
  }
}

// A cold WSL launch can exhaust the normal Git budget before the distro is ready.
// Only retry these idempotent reads. Never replay a mutation on timeout.
const COLD_READ_TIMEOUT_MS = 20_000;

export async function readWorkspaceGit(read: 'root' | 'files', cwd: string, run = executeGit): Promise<string> {
  const args =
    read === 'root'
      ? ['rev-parse', '--show-toplevel']
      : ['ls-files', '--cached', '--others', '--exclude-standard', '-z'];
  for (const timeout of [EXEC_TIMEOUT_MS, COLD_READ_TIMEOUT_MS]) {
    const started = performance.now();
    try {
      const output = await run(args, cwd, [], timeout);
      // When the event loop stalls past execFile's deadline, Windows can
      // report exit 0 with no output. A root must be nonempty. An empty
      // listing is valid unless the deadline could have cut off stdout.
      if (read === 'root' ? !output.trim() : !output && performance.now() - started >= timeout) continue;
      return output;
    } catch (error) {
      if (readProperty(error, 'killed') === true || errorCode(error) === 'ETIMEDOUT') continue;
      const message = String(readProperty(error, 'stderr') || errorMessage(error) || 'Git command failed').trim();
      throw createCodedError(message, 'GIT_FAILED');
    }
  }
  throw createCodedError('Git repository read timed out.', 'GIT_FAILED');
}

export async function checkIsGitRepo(cwd: string, run = executeGit): Promise<{ isRepo: boolean; rootPath?: string }> {
  const wslInfo = parseWslPath(cwd);
  let root: string;
  try {
    root = (await readWorkspaceGit('root', cwd, run)).trim();
  } catch (error) {
    if (/not a git repository|must be run in a work tree/i.test(errorMessage(error) ?? '')) return { isRepo: false };
    throw error;
  }
  if (wslInfo && root.startsWith('/')) {
    return { isRepo: true, rootPath: toWslUncPath(root, wslInfo.uncPrefix) };
  }
  return { isRepo: true, rootPath: path.normalize(root) };
}

export async function getCurrentBranch(cwd: string): Promise<string | null> {
  const branch = await runGit(['branch', '--show-current'], cwd);
  if (branch && branch.length > 0) return branch;
  const rev = await runGit(['rev-parse', '--short', 'HEAD'], cwd);
  return rev ? `HEAD (${rev})` : null;
}

function statusCode(code: string): GitFileStatusCode {
  if (code === 'A' || code === '?') return code === '?' ? 'untracked' : 'added';
  if (code === 'D') return 'deleted';
  if (code === 'R' || code === 'C') return 'renamed';
  return 'modified';
}

interface Numstat {
  path: string;
  additions: number;
  deletions: number;
}

function parseNumstatCount(value: string): number {
  return value === '-' ? 0 : Number.parseInt(value, 10) || 0;
}

function parseNumstatZ(output: string): Numstat[] {
  const entries = output.split('\0');
  const result: Numstat[] = [];
  for (let index = 0; index < entries.length; index++) {
    const entry = entries[index];
    if (!entry) continue;
    const firstTab = entry.indexOf('\t');
    const secondTab = entry.indexOf('\t', firstTab + 1);
    if (firstTab < 0 || secondTab < 0) continue;
    const additions = parseNumstatCount(entry.slice(0, firstTab));
    const deletions = parseNumstatCount(entry.slice(firstTab + 1, secondTab));
    let filePath = entry.slice(secondTab + 1);
    if (!filePath) {
      const oldPath = entries[++index];
      const newPath = entries[++index];
      filePath = newPath || oldPath || '';
    }
    if (filePath) result.push({ path: filePath, additions, deletions });
  }
  return result;
}

async function hasHead(cwd: string): Promise<boolean> {
  return (await runGit(['rev-parse', '--verify', 'HEAD'], cwd)) !== null;
}

/**
 * Counts the lines of an untracked file the way `git diff --no-index --numstat /dev/null <file>` does, in-process.
 * Spawning git per file blocks the daemon's event loop on Windows, which stalls every other request.
 */
async function countUntrackedLines(cwd: string, filePath: string): Promise<Numstat> {
  // Unreadable entries (e.g. a directory or a file removed mid-scan) must not fail the whole status.
  try {
    const content = await fs.promises.readFile(path.resolve(cwd, ...filePath.split('/')));
    // git treats a NUL in the first 8000 bytes as binary and reports no line counts.
    if (content.subarray(0, 8000).includes(0)) return { path: filePath, additions: 0, deletions: 0 };
    let lines = 0;
    for (const byte of content) {
      if (byte === 0x0a) lines++;
    }
    if (content.length > 0 && content[content.length - 1] !== 0x0a) lines++;
    return { path: filePath, additions: lines, deletions: 0 };
  } catch {
    return { path: filePath, additions: 0, deletions: 0 };
  }
}

async function getNoIndexNumstats(cwd: string, filePaths: string[]): Promise<Numstat[]> {
  const numstats: Numstat[] = [];
  const batchSize = 16;
  for (let i = 0; i < filePaths.length; i += batchSize) {
    numstats.push(
      ...(await Promise.all(filePaths.slice(i, i + batchSize).map((filePath) => countUntrackedLines(cwd, filePath))))
    );
  }
  return numstats;
}

function parseStatus(statusOutput: string): {
  changes: Map<string, GitFileChange>;
  renameSources: Map<string, string>;
} {
  const changes = new Map<string, GitFileChange>();
  const renameSources = new Map<string, string>();
  const entries = statusOutput.split('\0');
  for (let index = 0; index < entries.length; index++) {
    const entry = entries[index];
    if (!entry || entry.length < 4) continue;
    const indexCode = entry.charAt(0);
    const worktreeCode = entry.charAt(1);
    const filePath = entry.slice(3);
    const staged = indexCode !== ' ' && indexCode !== '?';
    const unstaged = worktreeCode !== ' ' || indexCode === '?';
    const code = worktreeCode !== ' ' && worktreeCode !== '?' ? worktreeCode : indexCode;
    changes.set(filePath, {
      path: filePath,
      status: statusCode(code),
      staged,
      unstaged,
      stagedStatus: staged ? indexCode : null,
      unstagedStatus: unstaged ? worktreeCode : null,
      additions: 0,
      deletions: 0
    });
    if (indexCode === 'R' || indexCode === 'C' || worktreeCode === 'R' || worktreeCode === 'C') {
      const sourcePath = entries[++index];
      if (sourcePath) renameSources.set(filePath, sourcePath);
    }
  }
  return { changes, renameSources };
}

/**
 * Reads the "## ..." header of `git status --porcelain -b -z`. Porcelain labels are not translated.
 * `branch` is null when HEAD is detached; the caller then asks git for the short commit id.
 * `ahead` and `behind` count commits against the upstream ("main...origin/main [ahead 1, behind 2]");
 * both are null without an upstream or when it is gone.
 */
export function parseBranchHeader(output: string): {
  length: number;
  branch: string | null;
  unborn: boolean;
  ahead: number | null;
  behind: number | null;
} | null {
  if (!output.startsWith('## ')) return null;
  const end = output.indexOf('\0');
  const text = output.slice(3, end < 0 ? undefined : end);
  const length = end < 0 ? output.length : end + 1;
  const unbornMatch = text.match(/^(?:No commits yet on|Initial commit on) (.+)$/);
  if (unbornMatch) return { length, branch: unbornMatch[1] ?? '', unborn: true, ahead: null, behind: null };
  if (text.startsWith('HEAD (no branch)')) return { length, branch: null, unborn: false, ahead: null, behind: null };
  const [local = '', tracking] = text.split('...');
  const branch = local.split(' [')[0] ?? '';
  const track = tracking?.match(/\[(.+)\]$/)?.[1] ?? '';
  if (tracking === undefined || track === 'gone') return { length, branch, unborn: false, ahead: null, behind: null };
  const count = (label: string) => Number(track.match(new RegExp(`${label} (\\d+)`))?.[1] ?? 0);
  return { length, branch, unborn: false, ahead: count('ahead'), behind: count('behind') };
}

export async function getGitStatus(cwd: string): Promise<GitStatusResult> {
  const { isRepo, rootPath } = await checkIsGitRepo(cwd);
  if (!isRepo || !rootPath) {
    return { isRepository: false, files: [], totalAdditions: 0, totalDeletions: 0 };
  }

  // `-b` adds a "## <branch>" header, which replaces two extra git processes (branch and HEAD lookups).
  // Each git process is slow on Windows and WSL, and the status is refreshed often.
  const statusOutput =
    (await runGit(['status', '--porcelain=v1', '-z', '-b', '--untracked-files=all'], cwd, false)) ?? '';
  const header = parseBranchHeader(statusOutput);
  const { changes } = parseStatus(header ? statusOutput.slice(header.length) : statusOutput);
  const branch = header?.branch ?? (await getCurrentBranch(cwd));
  const headExists = header ? !header.unborn : await hasHead(cwd);
  let numstats: Numstat[] = [];
  if (headExists) {
    const output = await runGitStrict(['diff', '--numstat', '-z', 'HEAD'], cwd);
    numstats = parseNumstatZ(output);
    const untrackedPaths = Array.from(changes.values())
      .filter((change) => change.status === 'untracked')
      .map((change) => change.path);
    numstats.push(...(await getNoIndexNumstats(cwd, untrackedPaths)));
  } else {
    numstats = await getNoIndexNumstats(cwd, Array.from(changes.keys()));
  }

  let totalAdditions = 0;
  let totalDeletions = 0;
  for (const stat of numstats) {
    totalAdditions += stat.additions;
    totalDeletions += stat.deletions;
    const existing = changes.get(stat.path);
    if (existing) {
      existing.additions += stat.additions;
      existing.deletions += stat.deletions;
    }
  }

  return {
    isRepository: true,
    rootPath,
    branch: branch ?? undefined,
    files: Array.from(changes.values()),
    totalAdditions,
    totalDeletions,
    ...(header?.ahead != null && header.behind != null ? { ahead: header.ahead, behind: header.behind } : {})
  };
}

export async function getStagedPaths(cwd: string): Promise<string[]> {
  const output = await runGitStrict(['diff', '--cached', '--name-only', '-z'], cwd);
  return output.split('\0').filter(Boolean).sort();
}

export async function getGitDiff(cwd: string, filePath?: string): Promise<string> {
  if (!filePath) {
    if (!(await hasHead(cwd))) return '';
    return (await runGitStrict(['diff', 'HEAD'], cwd)).trim();
  }

  const normalizedPath = filePath.replace(/\\/g, '/');
  const statusOutput =
    (await runGit(
      ['status', '--porcelain=v1', '-z', '--untracked-files=all', '--', `:(literal)${normalizedPath}`],
      cwd,
      false
    )) ?? '';
  let { changes, renameSources } = parseStatus(statusOutput);
  let change = changes.get(normalizedPath);
  const headExists = await hasHead(cwd);
  if (headExists && change?.stagedStatus === 'A') {
    const fullStatusOutput =
      (await runGit(['status', '--porcelain=v1', '-z', '--untracked-files=all'], cwd, false)) ?? '';
    ({ changes, renameSources } = parseStatus(fullStatusOutput));
    change = changes.get(normalizedPath) ?? change;
  }
  const args = ['diff', ...(headExists ? ['HEAD'] : [])];
  if (headExists) {
    const paths = [normalizedPath];
    if (change?.status === 'renamed') {
      const source = renameSources.get(normalizedPath);
      if (source) paths.unshift(source);
    }
    args.push('--', ...paths.map((value) => `:(literal)${value}`));
    const diff = await runGitStrict(args, cwd);
    if (diff) return diff.trim();
  }

  const canUseNoIndex = headExists ? change?.status === 'untracked' : change !== undefined;
  const fullPath = path.resolve(cwd, ...normalizedPath.split('/'));
  if (!canUseNoIndex || !fs.existsSync(fullPath)) return '';
  return (await executeGit(['diff', '--no-index', '--', '/dev/null', normalizedPath], cwd, [1])).trim();
}

// -----------------------------------------------------------------------------
// Branch Operations
// -----------------------------------------------------------------------------

export interface GitDirtyState {
  isDirty: boolean;
  changedFiles: number;
  untrackedFiles: number;
}

export type GitSwitchHooks = {
  injectBeforeStashPush?: () => Promise<void>;
  injectSwitchFailure?: (branch: string) => Promise<void>;
  injectPopFailure?: () => Promise<void>;
};

export async function getCurrentBranchName(cwd: string): Promise<string | null> {
  const branch = await runGit(['symbolic-ref', '--short', '-q', 'HEAD'], cwd);
  return branch && branch.length > 0 ? branch : null;
}

export async function getHeadShortSha(cwd: string): Promise<string | null> {
  return await runGit(['rev-parse', '--short', 'HEAD'], cwd);
}

export async function isDetachedHead(cwd: string): Promise<boolean> {
  const branch = await getCurrentBranchName(cwd);
  if (branch !== null) return false;
  return await hasHead(cwd);
}

export async function validateBranchName(cwd: string, name: unknown): Promise<string> {
  if (typeof name !== 'string') {
    const err: CodedError = new Error('Branch name must be a string.');
    err.code = 'BRANCH_INVALID_NAME';
    throw err;
  }
  if (
    name.length === 0 ||
    name.length > 255 ||
    name.startsWith('-') ||
    /[\s\x00-\x1f\x7f]/.test(name) ||
    name === 'HEAD' ||
    name.includes('@{')
  ) {
    const err: CodedError = new Error(`Invalid branch name: '${name}'.`);
    err.code = 'BRANCH_INVALID_NAME';
    throw err;
  }

  try {
    const output = await executeGit(['check-ref-format', '--branch', name], cwd);
    if (output.trim() !== name) {
      const err: CodedError = new Error(`Invalid branch name: '${name}'.`);
      err.code = 'BRANCH_INVALID_NAME';
      throw err;
    }
  } catch {
    const err: CodedError = new Error(`Invalid branch name: '${name}'.`);
    err.code = 'BRANCH_INVALID_NAME';
    throw err;
  }

  return name;
}

export async function verifyBranchExists(cwd: string, name: string): Promise<boolean> {
  const res = await runGit(['rev-parse', '--verify', '--quiet', `refs/heads/${name}`], cwd);
  return res !== null;
}

export async function getGitDirtyState(cwd: string): Promise<GitDirtyState> {
  const statusOutput = (await runGit(['status', '--porcelain=v1', '-z'], cwd, false)) ?? '';
  let changedFiles = 0;
  let untrackedFiles = 0;
  const entries = statusOutput.split('\0');
  for (let index = 0; index < entries.length; index++) {
    const entry = entries[index];
    if (!entry || entry.length < 3) continue;
    const indexCode = entry[0];
    const worktreeCode = entry[1];
    if (indexCode === '?' && worktreeCode === '?') {
      untrackedFiles++;
    } else {
      changedFiles++;
    }
    if (indexCode === 'R' || indexCode === 'C' || worktreeCode === 'R' || worktreeCode === 'C') {
      index++;
    }
  }
  return {
    isDirty: changedFiles + untrackedFiles > 0,
    changedFiles,
    untrackedFiles
  };
}

/** One of the repository's worktrees other than the one at `rootPath`, as `git worktree list` reports it. */
export interface LinkedWorktree extends WorkspaceWorktreeInfo {
  /** The path as Git stores it, for Git commands run in the repository. */
  gitPath: string;
  branch: string | null;
}

/** A worktree path Git reported, in the form this machine opens: a UNC path for a WSL repository. */
function worktreeDisplayPath(gitPath: string, wslInfo: WslPathInfo | null): string {
  if (wslInfo && gitPath.startsWith('/') && !gitPath.startsWith('//')) return toWslUncPath(gitPath, wslInfo.uncPrefix);
  return path.normalize(gitPath);
}

/** Whether two folder paths name the same folder, WSL UNC hosts (`wsl$`, `wsl.localhost`) included. */
export function sameFolder(a: string, b: string): boolean {
  const wslA = parseWslPath(a);
  const wslB = parseWslPath(b);
  if (wslA || wslB) {
    return (
      wslA !== null &&
      wslB !== null &&
      wslA.distro.toLowerCase() === wslB.distro.toLowerCase() &&
      wslA.linuxPath === wslB.linuxPath
    );
  }
  const normalize = (value: string) => {
    const resolved = path.resolve(value);
    return process.platform === 'win32' ? resolved.toLowerCase() : resolved;
  };
  return normalize(a) === normalize(b);
}

/**
 * The repository's other worktrees and the branch each has checked out (#175). A `prunable` worktree whose folder
 * still exists has broken links (for example written by Windows Git for a WSL repository) and is repaired, never
 * pruned; one whose folder is gone is `missing`.
 */
export async function listLinkedWorktrees(rootPath: string): Promise<LinkedWorktree[]> {
  return (await listAllWorktrees(rootPath)).filter((worktree) => !sameFolder(worktree.path, rootPath));
}

/** Every worktree of the repository, `rootPath` included, in the order Git lists them (#176). */
export async function listAllWorktrees(rootPath: string): Promise<LinkedWorktree[]> {
  const output = (await runGit(['worktree', 'list', '--porcelain'], rootPath, false, 30000)) ?? '';
  const wslInfo = parseWslPath(rootPath);
  const worktrees: LinkedWorktree[] = [];
  for (const block of output.split(/\r?\n\r?\n/)) {
    const lines = block.split(/\r?\n/).filter(Boolean);
    const gitPath = lines.find((line) => line.startsWith('worktree '))?.slice('worktree '.length);
    if (!gitPath) continue;
    const displayPath = worktreeDisplayPath(gitPath, wslInfo);
    const branchLine = lines.find((line) => line.startsWith('branch refs/heads/'));
    const prunable = lines.some((line) => line.startsWith('prunable'));
    worktrees.push({
      gitPath,
      path: displayPath,
      branch: branchLine ? branchLine.slice('branch refs/heads/'.length) : null,
      state: !prunable ? 'ok' : fs.existsSync(displayPath) ? 'brokenLinks' : 'missing'
    });
  }
  return worktrees;
}

/** Repairs the links of one of the repository's worktrees, named by the path `listLinkedWorktrees` reports. */
export async function repairGitWorktree(rootPath: string, worktreePath: string): Promise<WorkspaceWorktreeInfo> {
  const target = (await listLinkedWorktrees(rootPath)).find((worktree) => sameFolder(worktree.path, worktreePath));
  if (!target) {
    throw createCodedError(`'${worktreePath}' is not a worktree of this repository.`, 'COMMAND_REJECTED');
  }
  // Repair from the folder's real location, as Git in the repository sees it.
  const folder = parseWslPath(target.path)?.linuxPath ?? target.path;
  let failure: unknown = null;
  try {
    await runGitStrict(['worktree', 'repair', folder], rootPath, 30000);
  } catch (error: unknown) {
    // `repair` exits non-zero when it reports a broken link, also when it then fixed it: judge by the result.
    failure = error;
  }
  const repaired = (await listLinkedWorktrees(rootPath)).find((worktree) => sameFolder(worktree.path, target.path));
  const state = repaired?.state ?? 'missing';
  if (state !== 'ok' && failure !== null) throw failure;
  return { path: target.path, state };
}

/** Rejects a switch to a branch another worktree has checked out, or removes that worktree's record if asked and its folder is gone. */
async function releaseBranchFromWorktree(
  rootPath: string,
  branch: string,
  pruneMissingWorktree: boolean
): Promise<void> {
  const holder = (await listLinkedWorktrees(rootPath)).find((worktree) => worktree.branch === branch);
  if (!holder) return;
  if (holder.state === 'missing' && pruneMissingWorktree) {
    // Only this record: `git worktree prune` would also drop worktrees whose links are merely broken.
    await runGitStrict(['worktree', 'remove', '--force', holder.gitPath], rootPath, 30000);
    return;
  }
  const err: CodedError = new Error(`Branch '${branch}' is checked out in another worktree: ${holder.path}`);
  err.code = 'BRANCH_IN_WORKTREE';
  err.details = { worktreePath: holder.path, worktreeState: holder.state };
  throw err;
}

export async function listGitBranches(cwd: string): Promise<WorkspaceListBranchesResult> {
  const { isRepo, rootPath } = await checkIsGitRepo(cwd);
  if (!isRepo || !rootPath) {
    throw Object.assign(new Error('Working directory is not inside a Git repository.'), {
      code: 'WORKSPACE_NOT_REPOSITORY'
    });
  }

  const currentBranch = await getCurrentBranchName(rootPath);
  const headShortSha = await getHeadShortSha(rootPath);
  const headExists = await hasHead(rootPath);
  const detached = headExists && currentBranch === null;

  if (!headExists) {
    return {
      branches: [],
      currentBranch,
      detached: false,
      headShortSha: null
    };
  }

  const output = await runGit(
    [
      'for-each-ref',
      '--format=%(refname:short)%00%(HEAD)%00%(upstream:short)%00%(upstream:track,nobracket)%00%(committerdate:unix)',
      'refs/heads'
    ],
    rootPath,
    false
  );

  const heldBy = new Map<string, WorkspaceWorktreeInfo>();
  for (const worktree of await listLinkedWorktrees(rootPath)) {
    if (worktree.branch) heldBy.set(worktree.branch, { path: worktree.path, state: worktree.state });
  }

  const branches: WorkspaceBranchInfo[] = [];
  if (output) {
    const lines = output.split(/\r?\n/).filter(Boolean);
    for (const line of lines) {
      const parts = line.split('\0');
      if (parts.length < 5) continue;
      const name = parts[0] ?? '';
      const headFlag = (parts[1] ?? '').trim();
      const upstreamRaw = (parts[2] ?? '').trim();
      const trackRaw = (parts[3] ?? '').trim();
      const dateRaw = (parts[4] ?? '').trim();

      const isCurrent = currentBranch !== null && (name === currentBranch || headFlag === '*');
      const upstream = upstreamRaw.length > 0 ? upstreamRaw : null;
      let ahead: number | null = null;
      let behind: number | null = null;

      if (upstream) {
        if (trackRaw === 'gone') {
          ahead = null;
          behind = null;
        } else {
          const aheadMatch = trackRaw.match(/ahead\s+(\d+)/);
          const behindMatch = trackRaw.match(/behind\s+(\d+)/);
          ahead = aheadMatch ? parseInt(aheadMatch[1] ?? '', 10) : 0;
          behind = behindMatch ? parseInt(behindMatch[1] ?? '', 10) : 0;
        }
      }

      const parsedDate = parseInt(dateRaw, 10);
      const lastCommitUnix = Number.isNaN(parsedDate) ? null : parsedDate;

      branches.push({
        name,
        isCurrent,
        upstream,
        ahead,
        behind,
        lastCommitUnix,
        worktree: isCurrent ? null : (heldBy.get(name) ?? null)
      });
    }
  }

  // Current first, then by lastCommit desc, then alphabetical
  branches.sort((a, b) => {
    if (a.isCurrent && !b.isCurrent) return -1;
    if (!a.isCurrent && b.isCurrent) return 1;
    const timeA = a.lastCommitUnix ?? -1;
    const timeB = b.lastCommitUnix ?? -1;
    if (timeB !== timeA) return timeB - timeA;
    return a.name.localeCompare(b.name);
  });

  return {
    branches,
    currentBranch,
    detached,
    headShortSha
  };
}

async function resolveStashRefBySha(cwd: string, targetSha: string): Promise<string | null> {
  const output = (await runGit(['stash', 'list', '--format=%gd%x00%H%x00%gs'], cwd, false, 30000)) ?? '';
  const lines = output.split(/\r?\n/).filter(Boolean);
  for (const line of lines) {
    const parts = line.split('\0');
    if (parts.length >= 2) {
      const ref = (parts[0] ?? '').trim();
      const sha = (parts[1] ?? '').trim();
      if (sha === targetSha) {
        return ref;
      }
    }
  }
  return null;
}

export async function switchGitBranch(
  cwd: string,
  branch: string,
  onDirty: 'block' | 'stash' = 'block',
  hooks?: GitSwitchHooks,
  pruneMissingWorktree = false
): Promise<WorkspaceSwitchBranchResult> {
  const current = await getCurrentBranchName(cwd);
  if (current === branch) {
    return {
      currentBranch: branch,
      stashed: false,
      stashMessage: null
    };
  }
  await releaseBranchFromWorktree(cwd, branch, pruneMissingWorktree);

  const dirtyState = await getGitDirtyState(cwd);
  if (dirtyState.isDirty) {
    if (onDirty === 'block') {
      const err: CodedError = new Error(
        `Working directory has uncommitted changes (${dirtyState.changedFiles} changed, ${dirtyState.untrackedFiles} untracked).`
      );
      err.code = 'WORKSPACE_DIRTY';
      err.details = {
        changedFiles: dirtyState.changedFiles,
        untrackedFiles: dirtyState.untrackedFiles
      };
      throw err;
    }

    // onDirty === 'stash'
    if (hooks?.injectBeforeStashPush) {
      await hooks.injectBeforeStashPush();
    }
    const isoTime = new Date().toISOString();
    const stashMessage = `piframe: before switching to ${branch} (${isoTime})`;
    await runGitStrict(['stash', 'push', '--include-untracked', '-m', stashMessage], cwd, 30000);

    const stashSha = await runGit(['rev-parse', '-q', '--verify', 'refs/stash'], cwd, true, 30000);
    let createdStashSha: string | null = null;
    let effectiveStashMessage: string | null = null;

    if (stashSha) {
      const stashListOutput = (await runGit(['stash', 'list', '--format=%gd%x00%H%x00%gs'], cwd, false, 30000)) ?? '';
      const lines = stashListOutput.split(/\r?\n/).filter(Boolean);
      for (const line of lines) {
        const parts = line.split('\0');
        if (parts.length >= 3) {
          const sha = (parts[1] ?? '').trim();
          const subject = (parts[2] ?? '').trim();
          if (sha === stashSha && subject.includes(stashMessage)) {
            createdStashSha = stashSha;
            effectiveStashMessage = stashMessage;
            break;
          }
        }
      }
    }

    try {
      if (hooks?.injectSwitchFailure) {
        await hooks.injectSwitchFailure(branch);
      } else {
        await runGitStrict(['switch', '--no-guess', '--', branch], cwd, 30000);
      }
    } catch (switchError: unknown) {
      const rawStderr = String(readProperty(switchError, 'stderr') || errorMessage(switchError) || '').trim();
      const stderrTrimmed = rawStderr.slice(0, 2048);

      if (!createdStashSha) {
        const err: CodedError = new Error(`Failed to switch to branch '${branch}': ${stderrTrimmed}`);
        err.code = 'BRANCH_SWITCH_FAILED';
        err.details = { stderr: stderrTrimmed };
        throw err;
      }

      const targetRef = await resolveStashRefBySha(cwd, createdStashSha);
      if (!targetRef) {
        const err: CodedError = new Error(
          `Failed to switch to branch '${branch}', and stash could not be restored: ${stderrTrimmed}`
        );
        err.code = 'BRANCH_SWITCH_FAILED';
        err.details = {
          stderr: stderrTrimmed,
          stashRetained: true,
          stashMessage: effectiveStashMessage
        };
        throw err;
      }

      try {
        if (hooks?.injectPopFailure) {
          await hooks.injectPopFailure();
        } else {
          await runGitStrict(['stash', 'pop', targetRef], cwd, 30000);
        }
      } catch (popError: unknown) {
        const err: CodedError = new Error(
          `Failed to switch to branch '${branch}', and stash could not be restored: ${stderrTrimmed}`
        );
        err.code = 'BRANCH_SWITCH_FAILED';
        err.details = {
          stderr: stderrTrimmed,
          stashRetained: true,
          stashMessage: effectiveStashMessage
        };
        throw err;
      }

      const err: CodedError = new Error(`Failed to switch to branch '${branch}': ${stderrTrimmed}`);
      err.code = 'BRANCH_SWITCH_FAILED';
      err.details = { stderr: stderrTrimmed };
      throw err;
    }

    return {
      currentBranch: branch,
      stashed: createdStashSha !== null,
      stashMessage: effectiveStashMessage
    };
  }

  // Not dirty
  try {
    if (hooks?.injectSwitchFailure) {
      await hooks.injectSwitchFailure(branch);
    } else {
      await runGitStrict(['switch', '--no-guess', '--', branch], cwd, 30000);
    }
  } catch (switchError: unknown) {
    const rawStderr = String(readProperty(switchError, 'stderr') || errorMessage(switchError) || '').trim();
    const stderrTrimmed = rawStderr.slice(0, 2048);
    const err: CodedError = new Error(`Failed to switch to branch '${branch}': ${stderrTrimmed}`);
    err.code = 'BRANCH_SWITCH_FAILED';
    err.details = { stderr: stderrTrimmed };
    throw err;
  }

  return {
    currentBranch: branch,
    stashed: false,
    stashMessage: null
  };
}
