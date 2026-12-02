import * as fs from 'node:fs';
import * as path from 'node:path';
import { checkIsGitRepo, getGitStatus, parseWslPath } from './gitClient.js';

/** Wait after the first file event of a burst before reading the status once for the whole burst. */
export const WATCH_SETTLE_MS = 400;
/** How often the status is read where the tree cannot be watched (Linux, WSL, a failed watch). */
export const WATCH_POLL_MS = 2_000;

/** At most this many changed files are stat-ed for the signature; a larger change set is rare and changes the status anyway. */
const MAX_STAT_FILES = 500;

export interface WatchSource {
  close(): void;
}

export interface WorkspaceWatchDeps {
  /** The repository root of `cwd`, or null when it is not inside a repository. */
  resolveRoot(cwd: string): Promise<string | null>;
  /** A string that changes whenever the Git Changes list or a file's diff would change. */
  readSignature(root: string): Promise<string>;
  /**
   * Starts a recursive watch of `root`, reporting each changed path relative to it (null when unknown).
   * Returns null where the platform cannot watch the tree cheaply; the watcher then polls.
   */
  watchTree(root: string, onPath: (relativePath: string | null) => void, onError: () => void): WatchSource | null;
  emit(sessionIds: string[], rootPath: string): void;
  settleMs?: number;
  pollMs?: number;
}

/**
 * Whether a changed path can change the Git status. Inside `.git`, only the files that record the branch, the
 * commits and the staged set count; objects, logs and lock files change on every Git command.
 */
export function isRelevantChange(relativePath: string | null): boolean {
  if (relativePath === null) return true;
  const normalized = relativePath.replace(/\\/g, '/');
  if (normalized === '.git') return false;
  if (!normalized.startsWith('.git/')) return true;
  const inside = normalized.slice('.git/'.length);
  if (inside.endsWith('.lock')) return false;
  return inside === 'HEAD' || inside === 'index' || inside === 'packed-refs' || inside.startsWith('refs/');
}

interface RootWatch {
  root: string;
  /** Subscriber key → session id. */
  subscribers: Map<string, string>;
  source: WatchSource | null;
  poll: NodeJS.Timeout | null;
  settle: NodeJS.Timeout | null;
  checking: boolean;
  checkAgain: boolean;
  signature: string | undefined;
  closed: boolean;
}

/**
 * Watches the repositories of the sessions that clients are attached to, and reports when one's Git status
 * changed, so the Git Changes pane refreshes on its own (#161). One watch per repository root, shared by all its
 * sessions. A burst of file events costs one status read, and an event is sent only when the status really
 * changed, so builds writing ignored files send nothing.
 */
export class WorkspaceWatcher {
  private readonly settleMs: number;
  private readonly pollMs: number;
  /** Subscriber key → the cwd it asked for, while its root resolves or is watched. */
  private readonly wanted = new Map<string, string>();
  /** Subscriber key → its root. */
  private readonly keyRoot = new Map<string, string>();
  private readonly roots = new Map<string, RootWatch>();
  private disposed = false;

  constructor(private readonly deps: WorkspaceWatchDeps) {
    this.settleMs = deps.settleMs ?? WATCH_SETTLE_MS;
    this.pollMs = deps.pollMs ?? WATCH_POLL_MS;
  }

  watch(connectionId: string, sessionId: string, cwd: string): void {
    if (this.disposed || !cwd) return;
    const key = subscriberKey(connectionId, sessionId);
    if (this.wanted.get(key) === cwd) return;
    this.unwatchKey(key);
    this.wanted.set(key, cwd);
    void this.deps
      .resolveRoot(cwd)
      .catch(() => null)
      .then((root) => {
        if (!root || this.disposed || this.wanted.get(key) !== cwd) return;
        this.keyRoot.set(key, root);
        const existing = this.roots.get(root);
        if (existing) {
          existing.subscribers.set(key, sessionId);
          return;
        }
        const watch: RootWatch = {
          root,
          subscribers: new Map([[key, sessionId]]),
          source: null,
          poll: null,
          settle: null,
          checking: false,
          checkAgain: false,
          signature: undefined,
          closed: false
        };
        this.roots.set(root, watch);
        this.start(watch);
      });
  }

  unwatch(connectionId: string, sessionId: string): void {
    this.unwatchKey(subscriberKey(connectionId, sessionId));
  }

  dropConnection(connectionId: string): void {
    const prefix = subscriberKey(connectionId, '');
    for (const key of [...this.wanted.keys()]) {
      if (key.startsWith(prefix)) this.unwatchKey(key);
    }
  }

  dispose(): void {
    this.disposed = true;
    for (const watch of this.roots.values()) this.stop(watch);
    this.roots.clear();
    this.wanted.clear();
    this.keyRoot.clear();
  }

  private unwatchKey(key: string): void {
    this.wanted.delete(key);
    const root = this.keyRoot.get(key);
    this.keyRoot.delete(key);
    if (!root) return;
    const watch = this.roots.get(root);
    if (!watch) return;
    watch.subscribers.delete(key);
    if (watch.subscribers.size === 0) {
      this.stop(watch);
      this.roots.delete(root);
    }
  }

  private start(watch: RootWatch): void {
    // The first read is the baseline: the client loads the status itself when it attaches.
    void this.check(watch);
    let source: WatchSource | null = null;
    try {
      source = this.deps.watchTree(
        watch.root,
        (relativePath) => {
          if (isRelevantChange(relativePath)) this.schedule(watch);
        },
        () => this.fallBackToPolling(watch)
      );
    } catch {
      source = null;
    }
    if (source) watch.source = source;
    else this.startPolling(watch);
  }

  private fallBackToPolling(watch: RootWatch): void {
    if (watch.closed) return;
    watch.source?.close();
    watch.source = null;
    this.startPolling(watch);
  }

  private startPolling(watch: RootWatch): void {
    if (watch.closed || watch.poll) return;
    watch.poll = setInterval(() => void this.check(watch), this.pollMs);
    watch.poll.unref?.();
  }

  private schedule(watch: RootWatch): void {
    // Not a reset on each event: a build that writes files without pause still gets a read per settle window.
    if (watch.closed || watch.settle) return;
    watch.settle = setTimeout(() => {
      watch.settle = null;
      void this.check(watch);
    }, this.settleMs);
    watch.settle.unref?.();
  }

  private async check(watch: RootWatch): Promise<void> {
    if (watch.closed) return;
    if (watch.checking) {
      watch.checkAgain = true;
      return;
    }
    watch.checking = true;
    try {
      const signature = await this.deps.readSignature(watch.root);
      if (watch.closed) return;
      const previous = watch.signature;
      watch.signature = signature;
      if (previous !== undefined && previous !== signature) {
        this.deps.emit([...new Set(watch.subscribers.values())], watch.root);
      }
    } catch {
      // A failed read (a Git command racing a rebase, say) is retried by the next event or poll.
    } finally {
      watch.checking = false;
      if (watch.checkAgain && !watch.closed) {
        watch.checkAgain = false;
        this.schedule(watch);
      }
    }
  }

  private stop(watch: RootWatch): void {
    watch.closed = true;
    watch.source?.close();
    watch.source = null;
    if (watch.poll) clearInterval(watch.poll);
    if (watch.settle) clearTimeout(watch.settle);
    watch.poll = null;
    watch.settle = null;
  }
}

function subscriberKey(connectionId: string, sessionId: string): string {
  return `${connectionId}\u0000${sessionId}`;
}

/** The daemon's real dependencies: Git through `gitClient`, and Node's recursive `fs.watch`. */
export function createWorkspaceWatchDeps(): Omit<WorkspaceWatchDeps, 'emit'> {
  return {
    resolveRoot: async (cwd) => (await checkIsGitRepo(cwd)).rootPath ?? null,
    readSignature: async (root) => {
      const status = await getGitStatus(root);
      // Line counts alone miss an edit that keeps them, so each changed file's size and time count too.
      const stats = await Promise.all(
        status.files.slice(0, MAX_STAT_FILES).map(async (file) => {
          try {
            const stat = await fs.promises.stat(path.join(root, file.path));
            return `${stat.size}:${stat.mtimeMs}`;
          } catch {
            return 'missing';
          }
        })
      );
      return JSON.stringify([status, stats]);
    },
    watchTree: (root, onPath, onError) => {
      // Recursive watches are cheap kernel subscriptions on Windows and macOS. On Linux, Node adds one inotify
      // watch per directory (node_modules included), and events on WSL paths do not reach Windows reliably.
      const native = process.platform === 'win32' || process.platform === 'darwin';
      if (!native || parseWslPath(root)) return null;
      const watcher = fs.watch(root, { recursive: true, persistent: false }, (_event, filename) => {
        onPath(filename === null ? null : filename.toString());
      });
      watcher.on('error', onError);
      return { close: () => watcher.close() };
    }
  };
}
