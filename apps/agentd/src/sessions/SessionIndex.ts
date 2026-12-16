import * as fs from 'node:fs';
import * as path from 'node:path';
import * as os from 'node:os';
import * as readline from 'node:readline';
import { getPiFrameBaseDir } from '../config/config.js';
import { isRecord, type JsonRecord } from '../errors/errors.js';
import { conversationMessageTimestamp, parseSessionTimestamp } from './messageTimestamp.js';

export function isTemporarySessionCwd(cwd: string, tempDir = os.tmpdir()): boolean {
  const pathApi = path.win32.isAbsolute(cwd) || path.win32.isAbsolute(tempDir) ? path.win32 : path;
  const relative = pathApi.relative(pathApi.resolve(tempDir), pathApi.resolve(cwd));
  return (
    relative === '' || (!relative.startsWith(`..${pathApi.sep}`) && relative !== '..' && !pathApi.isAbsolute(relative))
  );
}

/** A transcript entry or message as read from JSON. Fields are narrowed where they are read. */
function messageText(message: unknown): string {
  if (!isRecord(message)) return '';
  const content = message.content;
  let text =
    typeof content === 'string'
      ? content
      : Array.isArray(content)
        ? content
            .filter((block): block is JsonRecord => isRecord(block) && block.type === 'text')
            .map((block) => String(block.text || ''))
            .join('')
        : '';
  if (!text && message.role === 'bashExecution') {
    text = message.command ? `!${String(message.command)}` : String(message.output || '');
  }
  if (!text && (message.role === 'branchSummary' || message.role === 'compactionSummary')) {
    text = String(message.summary || '');
  }
  return text;
}

/** Longest first prompt carried in a session summary, in characters. */
export const FIRST_PROMPT_MAX_LENGTH = 120;

const SESSION_INDEX_CACHE_VERSION = 3;

/** The prompt text when [message] is a user message, else an empty string. */
function firstPromptOf(message: unknown): string {
  if (!isRecord(message) || message.role !== 'user') return '';
  return messageText(message).replace(/\s+/g, ' ').trim().slice(0, FIRST_PROMPT_MAX_LENGTH);
}

function parseCost(value: unknown): number | undefined {
  const raw = isRecord(value) ? (value.total ?? value.amount) : value;
  return typeof raw === 'number' && Number.isFinite(raw) && raw >= 0 ? raw : undefined;
}

/** Token counts and cost one model (or the tools bucket) reported across a session. */
export interface ModelUsage {
  cost?: number;
  tokens: { total: number; input: number; output: number };
}

/** Usage totals a session file reports; `byModel` and `models` hold the same per-model buckets. */
export type SessionUsage = {
  cost?: number;
  totalTokens?: number;
  tokens?: { total: number; input: number; output: number };
  byModel?: Record<string, ModelUsage>;
  models?: Record<string, ModelUsage>;
};

export interface SessionSummary {
  id: string;
  name?: string;
  cwd: string;
  gitRoot?: string | null;
  sessionFile: string;
  createdAt: number;
  lastActivityAt: number;
  sizeBytes: number;
  messageCount?: number;
  lastMessagePreview?: string;
  /** Text of the first user prompt, cut to FIRST_PROMPT_MAX_LENGTH. Empty when there is none. */
  firstUserPrompt?: string;
  isActive: boolean;
  parentSession?: string;
  isSubsession?: boolean;
  isProvisional?: boolean;
}

export class SessionIndex {
  private cachePath: string;
  private sessionsDir: string;
  private cache = new Map<string, { mtime: number; ctime?: number; cacheVersion: number; summary: SessionSummary }>();
  private unstableFiles = false;
  private fastSnapshot = new Map<string, SessionSummary>();
  private fastSnapshotReady = false;
  private fastSnapshotRevision = -1;
  private fastScanVersion = 0;
  private cacheRevisionValue = 0;
  private scanProgressCallbacks = new Set<(cacheRevision: number) => void>();
  private cacheSavePromise: Promise<void> = Promise.resolve();
  private fileRevisionCounter = 0;
  private fileRemovalRevisions = new Map<string, number>();
  private fullScanPromise?: Promise<SessionSummary[]>;
  private fastScanPromise?: Promise<{ sessions: SessionSummary[]; needsRefresh: boolean }>;

  public get cacheRevision(): number {
    return this.cacheRevisionValue;
  }

  public get hasUnstableFiles(): boolean {
    return this.unstableFiles;
  }

  public getCachedSnapshot(activeSessionIds = new Set<string>()): SessionSummary[] {
    const summaries =
      this.fastSnapshotReady && this.fastSnapshotRevision === this.cacheRevisionValue
        ? [...this.fastSnapshot.values()]
        : [...this.cache.values()].map(({ summary }) => summary);
    return summaries
      .filter((summary) => !isTemporarySessionCwd(summary.cwd) || !!summary.parentSession)
      .map((summary) => ({ ...summary, isActive: activeSessionIds.has(summary.id) }))
      .sort((a, b) => b.lastActivityAt - a.lastActivityAt);
  }

  private bumpCacheRevision(): void {
    const revision = ++this.cacheRevisionValue;
    for (const callback of [...this.scanProgressCallbacks]) {
      try {
        callback(revision);
      } catch {
        /* Progress observers cannot interrupt indexing. */
      }
    }
  }

  constructor(opts: { sessionsDir?: string; cachePath?: string } = {}) {
    this.sessionsDir =
      opts.sessionsDir ||
      process.env.PI_CODING_AGENT_SESSION_DIR ||
      path.join(process.env.PI_CODING_AGENT_DIR || path.join(os.homedir(), '.pi', 'agent'), 'sessions');
    this.cachePath = opts.cachePath || path.join(getPiFrameBaseDir(), 'index.json');
    this.loadCache();
  }

  private loadCache(): void {
    if (fs.existsSync(this.cachePath)) {
      try {
        const raw = fs.readFileSync(this.cachePath, 'utf8');
        const list = JSON.parse(raw);
        for (const item of list) {
          // Entries from before this cache version are reparsed so summary parsing
          // fixes also apply to existing installations.
          if (
            item.id &&
            item.mtime &&
            item.cacheVersion === SESSION_INDEX_CACHE_VERSION &&
            item.summary &&
            'firstUserPrompt' in item.summary
          ) {
            this.cache.set(item.id, item);
          }
        }
      } catch {}
    }
  }

  private saveCacheAsync(): Promise<void> {
    const write = this.cacheSavePromise
      .catch(() => {})
      .then(async () => {
        while (true) {
          const revision = this.cacheRevisionValue;
          const list = Array.from(this.cache, ([id, value]) => ({ id, ...value }));
          const temp = `${this.cachePath}.tmp.${process.pid}.${Date.now()}.${Math.random().toString(36).slice(2)}`;
          try {
            await fs.promises.mkdir(path.dirname(this.cachePath), { recursive: true });
            await fs.promises.writeFile(temp, JSON.stringify(list, null, 2), 'utf8');
            if (revision !== this.cacheRevisionValue) {
              await fs.promises.unlink(temp).catch(() => {});
              continue;
            }
            await fs.promises.rename(temp, this.cachePath);
            if (revision === this.cacheRevisionValue) return;
          } catch {
            await fs.promises.unlink(temp).catch(() => {});
            return;
          }
        }
      });
    this.cacheSavePromise = write;
    return write;
  }

  private async enumerateSessionFiles(): Promise<Array<{ filePath: string; dirName: string }>> {
    const rootEntries = await fs.promises.readdir(this.sessionsDir, { withFileTypes: true });
    const groups = await this.mapBounded(rootEntries, 32, async (entry) => {
      const fullPath = path.join(this.sessionsDir, entry.name);
      let isDirectory = entry.isDirectory();
      let isFile = entry.isFile();
      if (entry.isSymbolicLink()) {
        try {
          const stat = await fs.promises.stat(fullPath);
          isDirectory = stat.isDirectory();
          isFile = stat.isFile();
        } catch {
          return [];
        }
      }
      if (isDirectory) {
        let children: fs.Dirent[];
        try {
          children = await fs.promises.readdir(fullPath, { withFileTypes: true });
        } catch (cause) {
          if ((cause as NodeJS.ErrnoException).code === 'ENOENT') return [];
          const error = new Error(`Failed to enumerate session directory: ${fullPath}`, {
            cause
          }) as NodeJS.ErrnoException;
          error.code = 'SESSION_DIRECTORY_READ_FAILED';
          throw error;
        }
        const files = children
          .filter((child) => child.isFile() || child.isSymbolicLink())
          .map((child) => ({ filePath: path.join(fullPath, child.name), dirName: entry.name }));
        const nested = await this.agentSessionFiles(fullPath, children);
        return [...files, ...nested.map((filePath) => ({ filePath, dirName: entry.name }))];
      }
      return isFile ? [{ filePath: fullPath, dirName: entry.name }] : [];
    });
    return groups.flat().filter(({ filePath }) => {
      const file = path.basename(filePath);
      return file.endsWith('.json') || file.endsWith('.jsonl');
    });
  }

  /**
   * pi-subagents (0.27 and later) saves an agent's session in a folder named after the session that spawned it,
   * `<project dir>/<parent session id>/`. Only folders named after a session file beside them are read, so other
   * folders in a project directory stay out of the index.
   */
  private async agentSessionFiles(projectDir: string, entries: fs.Dirent[]): Promise<string[]> {
    const sessionFiles = entries.filter((entry) => !entry.isDirectory()).map((entry) => entry.name);
    const isParentFolder = (name: string): boolean =>
      sessionFiles.some((file) => file === `${name}.jsonl` || file.endsWith(`_${name}.jsonl`));
    const folders = entries.filter((entry) => entry.isDirectory() && isParentFolder(entry.name));
    const groups = await this.mapBounded(folders, 8, async (folder) => {
      const folderPath = path.join(projectDir, folder.name);
      try {
        const files = await fs.promises.readdir(folderPath, { withFileTypes: true });
        return files.filter((file) => file.isFile()).map((file) => path.join(folderPath, file.name));
      } catch {
        // A folder removed or unreadable mid-scan hides only its agents, not the session list.
        return [];
      }
    });
    return groups.flat();
  }

  private async mapBounded<T, R>(items: T[], concurrency: number, fn: (item: T) => Promise<R>): Promise<R[]> {
    const result = new Array<R>(items.length);
    let next = 0;
    await Promise.all(
      Array.from({ length: Math.min(concurrency, items.length) }, async () => {
        while (true) {
          const index = next++;
          if (index >= items.length) return;
          // index was checked against items.length above, so the element exists.
          result[index] = await fn(items[index]!);
        }
      })
    );
    return result;
  }

  private cacheMatches(
    value: { mtime: number; ctime?: number; cacheVersion: number; summary: SessionSummary },
    stat: fs.Stats
  ): boolean {
    return (
      value.mtime === stat.mtimeMs &&
      value.summary.sizeBytes === stat.size &&
      (value.ctime === undefined || value.ctime === stat.ctimeMs)
    );
  }

  private touchCache(filePath: string, value: { mtime: number; ctime: number; summary: SessionSummary }): void {
    const previous = this.cache.get(filePath);
    if (
      !previous ||
      previous.mtime !== value.mtime ||
      previous.ctime !== value.ctime ||
      JSON.stringify(previous.summary) !== JSON.stringify(value.summary)
    ) {
      this.cache.set(filePath, { ...value, cacheVersion: SESSION_INDEX_CACHE_VERSION });
      this.bumpCacheRevision();
    }
  }

  /** Scans Pi sessions asynchronously without changing their files. */
  public async scan(
    activeSessionIds = new Set<string>(),
    onProgress?: (cacheRevision: number) => void
  ): Promise<SessionSummary[]> {
    const listener = onProgress ? (revision: number) => onProgress(revision) : undefined;
    if (listener) this.scanProgressCallbacks.add(listener);
    try {
      if (!this.fullScanPromise) {
        this.fullScanPromise = this.scanAuthoritative().finally(() => {
          this.fullScanPromise = undefined;
        });
      }
      const summaries = await this.fullScanPromise;
      return summaries.map((summary) => ({ ...summary, isActive: activeSessionIds.has(summary.id) }));
    } finally {
      if (listener) this.scanProgressCallbacks.delete(listener);
    }
  }

  private async scanAuthoritative(): Promise<SessionSummary[]> {
    this.unstableFiles = false;
    const scanRevision = this.fileRevisionCounter;
    let files: Array<{ filePath: string; dirName: string }>;
    try {
      files = await this.enumerateSessionFiles();
    } catch (err) {
      if ((err as NodeJS.ErrnoException).code === 'ENOENT') {
        if (this.cache.size) {
          this.cache.clear();
          this.bumpCacheRevision();
          await this.saveCacheAsync();
        }
        this.fastSnapshot.clear();
        this.fastSnapshotReady = true;
        this.fastSnapshotRevision = this.cacheRevisionValue;
        this.fastScanVersion++;
        return [];
      }
      throw err;
    }

    const present = new Set(files.map(({ filePath }) => filePath));
    let changed = false;
    for (const cachedPath of this.cache.keys()) {
      if (!present.has(cachedPath)) {
        this.cache.delete(cachedPath);
        this.bumpCacheRevision();
        this.fastScanVersion++;
        changed = true;
      }
    }
    for (const snapshotPath of this.fastSnapshot.keys()) {
      if (!present.has(snapshotPath)) {
        this.fastSnapshot.delete(snapshotPath);
        this.fastScanVersion++;
      }
    }

    type Candidate = { filePath: string; dirName: string; stat: fs.Stats };
    const candidates = await this.mapBounded(files, 8, async ({ filePath, dirName }): Promise<Candidate | null> => {
      try {
        return { filePath, dirName, stat: await fs.promises.stat(filePath) };
      } catch (err) {
        if ((err as NodeJS.ErrnoException).code === 'ENOENT') {
          if (this.cache.delete(filePath)) {
            this.bumpCacheRevision();
            changed = true;
          }
          this.fastSnapshot.delete(filePath);
          this.fastScanVersion++;
        }
        return null;
      }
    });
    const ordered = candidates
      .filter((candidate): candidate is Candidate => candidate !== null)
      .sort((a, b) => b.stat.mtimeMs - a.stat.mtimeMs);
    const summaries = await this.mapBounded(ordered, 8, async ({ filePath, dirName, stat: before }) => {
      try {
        const cached = this.cache.get(filePath);
        let summary: SessionSummary | null;
        if (cached && cached.ctime !== undefined && this.cacheMatches(cached, before)) {
          summary = cached.summary;
        } else {
          summary = await this.parseSessionFileAsync(
            path.basename(filePath, path.extname(filePath)),
            filePath,
            before,
            dirName
          );
          const after = await fs.promises.stat(filePath);
          if ((this.fileRemovalRevisions.get(filePath) ?? 0) > scanRevision) return null;
          if (before.mtimeMs !== after.mtimeMs || before.size !== after.size || before.ctimeMs !== after.ctimeMs) {
            this.unstableFiles = true;
            return null;
          }
          if (!summary) return null;
          this.touchCache(filePath, { mtime: after.mtimeMs, ctime: after.ctimeMs, summary });
          changed = true;
        }
        if ((this.fileRemovalRevisions.get(filePath) ?? 0) > scanRevision) return null;
        if (!summary || (isTemporarySessionCwd(summary.cwd) && !summary.parentSession)) return null;
        return summary;
      } catch (err) {
        if ((err as NodeJS.ErrnoException).code === 'ENOENT') {
          if (this.cache.delete(filePath)) {
            this.bumpCacheRevision();
            changed = true;
          }
          this.fastSnapshot.delete(filePath);
          this.fastScanVersion++;
        }
        return null;
      }
    });

    const existing = await this.mapBounded(
      summaries.filter((summary): summary is SessionSummary => summary !== null),
      8,
      async (summary) => {
        try {
          await fs.promises.stat(summary.sessionFile);
          return summary;
        } catch {
          if (this.cache.delete(summary.sessionFile)) {
            this.bumpCacheRevision();
            changed = true;
          }
          this.fastSnapshot.delete(summary.sessionFile);
          this.fastScanVersion++;
          return null;
        }
      }
    );
    if (changed) await this.saveCacheAsync();
    return existing
      .filter(
        (summary): summary is SessionSummary =>
          summary !== null && (this.fileRemovalRevisions.get(summary.sessionFile) ?? 0) <= scanRevision
      )
      .sort((a, b) => b.lastActivityAt - a.lastActivityAt);
  }

  public async scanFast(
    activeSessionIds = new Set<string>()
  ): Promise<{ sessions: SessionSummary[]; needsRefresh: boolean }> {
    if (!this.fastScanPromise) {
      this.fastScanPromise = this.scanFastSnapshot().finally(() => {
        this.fastScanPromise = undefined;
      });
    }
    const result = await this.fastScanPromise;
    return {
      ...result,
      sessions: result.sessions.map((summary) => ({ ...summary, isActive: activeSessionIds.has(summary.id) }))
    };
  }

  private async scanFastSnapshot(): Promise<{ sessions: SessionSummary[]; needsRefresh: boolean }> {
    const scanVersion = ++this.fastScanVersion;
    const scanRemovalRevision = this.fileRevisionCounter;
    const scanCacheRevision = this.cacheRevisionValue;
    const snapshotAtStart = new Map(this.fastSnapshot);
    let files: Array<{ filePath: string; dirName: string }>;
    try {
      files = await this.enumerateSessionFiles();
    } catch (err) {
      if ((err as NodeJS.ErrnoException).code === 'ENOENT') {
        const snapshotChanged =
          this.fastSnapshot.size !== snapshotAtStart.size ||
          [...snapshotAtStart].some(([filePath, summary]) => this.fastSnapshot.get(filePath) !== summary);
        if (scanVersion !== this.fastScanVersion || this.cacheRevisionValue !== scanCacheRevision || snapshotChanged) {
          return { sessions: this.getCachedSnapshot(), needsRefresh: true };
        }
        if (this.cache.size) {
          this.cache.clear();
          this.bumpCacheRevision();
          const clearRevision = this.cacheRevisionValue;
          await this.saveCacheAsync();
          if (scanVersion !== this.fastScanVersion || this.cacheRevisionValue !== clearRevision) {
            return { sessions: this.getCachedSnapshot(), needsRefresh: true };
          }
        }
        this.fastSnapshot.clear();
        this.fastSnapshotReady = true;
        this.fastSnapshotRevision = this.cacheRevisionValue;
        this.fastScanVersion++;
        return { sessions: [], needsRefresh: false };
      }
      throw err;
    }

    let needsRefresh = false;
    const removedDuringScan = new Set<string>();
    let cacheChangedDuringScan = false;
    const present = new Set(files.map(({ filePath }) => filePath));
    const cacheChangedDuringEnumeration = this.cacheRevisionValue !== scanCacheRevision;
    const snapshotChangedDuringEnumeration =
      this.fastSnapshot.size !== snapshotAtStart.size ||
      [...snapshotAtStart].some(([filePath, summary]) => this.fastSnapshot.get(filePath) !== summary);
    if (cacheChangedDuringEnumeration || snapshotChangedDuringEnumeration) needsRefresh = true;
    let removedCache = false;
    if (!cacheChangedDuringEnumeration && !snapshotChangedDuringEnumeration) {
      for (const cachedPath of this.cache.keys()) {
        if (!present.has(cachedPath)) {
          this.cache.delete(cachedPath);
          this.bumpCacheRevision();
          removedCache = true;
        }
      }
    } else {
      needsRefresh = true;
    }
    const cacheRevisionAfterPrune = this.cacheRevisionValue;
    if (removedCache) await this.saveCacheAsync();
    const cacheChangedDuringSave = this.cacheRevisionValue !== cacheRevisionAfterPrune;
    if (cacheChangedDuringSave) needsRefresh = true;
    const snapshotCacheRevision = this.cacheRevisionValue;

    const results = await this.mapBounded(files, 32, async ({ filePath, dirName }) => {
      try {
        const stat = await fs.promises.stat(filePath);
        const cached = this.cache.get(filePath);
        if (cached && this.cacheMatches(cached, stat)) {
          if (isTemporarySessionCwd(cached.summary.cwd) && !cached.summary.parentSession) return null;
          if (cached.ctime === undefined) needsRefresh = true;
          return {
            summary: {
              ...cached.summary,
              sizeBytes: stat.size
            },
            stat
          };
        }
        const provisional = await this.parseSessionFileFast(filePath, stat, dirName);
        if (!provisional) return null;
        needsRefresh = true;
        return { summary: provisional, stat };
      } catch (err) {
        if ((err as NodeJS.ErrnoException).code === 'ENOENT') {
          if (this.cache.delete(filePath)) {
            this.bumpCacheRevision();
            cacheChangedDuringScan = true;
          }
          removedDuringScan.add(filePath);
        }
        return null;
      }
    });

    const checked = await this.mapBounded(
      results.filter((item): item is { summary: SessionSummary; stat: fs.Stats } => item !== null),
      32,
      async ({ summary, stat }) => {
        try {
          const current = await fs.promises.stat(summary.sessionFile);
          if (current.mtimeMs !== stat.mtimeMs || current.ctimeMs !== stat.ctimeMs || current.size !== stat.size)
            needsRefresh = true;
          return summary;
        } catch {
          if (this.cache.delete(summary.sessionFile)) {
            this.bumpCacheRevision();
            cacheChangedDuringScan = true;
          }
          removedDuringScan.add(summary.sessionFile);
          return null;
        }
      }
    );
    if (cacheChangedDuringScan) await this.saveCacheAsync();
    const sessions = checked
      .filter(
        (summary): summary is SessionSummary =>
          summary !== null && (this.fileRemovalRevisions.get(summary.sessionFile) ?? 0) <= scanRemovalRevision
      )
      .sort((a, b) => b.lastActivityAt - a.lastActivityAt);
    if (this.cacheRevisionValue !== snapshotCacheRevision) needsRefresh = true;
    if (
      scanVersion === this.fastScanVersion &&
      !cacheChangedDuringEnumeration &&
      !cacheChangedDuringSave &&
      !cacheChangedDuringScan &&
      this.cacheRevisionValue === snapshotCacheRevision
    ) {
      const nextSnapshot = new Map(sessions.map((summary) => [summary.sessionFile, summary]));
      for (const [filePath, summary] of this.fastSnapshot) {
        if (snapshotAtStart.get(filePath) !== summary) nextSnapshot.set(filePath, summary);
      }
      for (const filePath of removedDuringScan) nextSnapshot.delete(filePath);
      this.fastSnapshot = nextSnapshot;
      this.fastSnapshotReady = true;
      this.fastSnapshotRevision = snapshotCacheRevision;
    } else {
      needsRefresh = true;
    }
    return { sessions, needsRefresh };
  }

  public findFast(sessionId: string): SessionSummary | undefined {
    return this.findInFastSnapshot(sessionId);
  }

  private findInFastSnapshot(sessionId: string): SessionSummary | undefined {
    const items = [...this.fastSnapshot.values()];
    return (
      items.find((summary) => summary.id === sessionId) ||
      items.find((summary) => {
        const basename = path.basename(summary.sessionFile, path.extname(summary.sessionFile));
        return basename === sessionId || basename.startsWith(sessionId);
      })
    );
  }

  public async resolveFast(sessionId: string): Promise<SessionSummary | undefined> {
    const provisional = this.findInFastSnapshot(sessionId);
    if (!provisional) return undefined;
    const snapshotVersion = this.fastScanVersion;
    const filePath = provisional.sessionFile;
    const removalRevision = this.fileRemovalRevisions.get(filePath) ?? 0;
    try {
      const before = await fs.promises.stat(filePath);
      const cached = this.cache.get(filePath);
      if (cached && cached.ctime !== undefined && this.cacheMatches(cached, before)) {
        if ((this.fileRemovalRevisions.get(filePath) ?? 0) !== removalRevision) return undefined;
        const resolved = { ...cached.summary, isActive: provisional.isActive };
        if (snapshotVersion === this.fastScanVersion) this.fastSnapshot.set(filePath, resolved);
        return resolved;
      }
      const summary = await this.parseSessionFileAsync(
        path.basename(filePath, path.extname(filePath)),
        filePath,
        before,
        path.basename(path.dirname(filePath))
      );
      const after = await fs.promises.stat(filePath);
      if (!summary || (isTemporarySessionCwd(summary.cwd) && !summary.parentSession)) return undefined;
      if (before.mtimeMs !== after.mtimeMs || before.size !== after.size || before.ctimeMs !== after.ctimeMs) {
        return { ...provisional, isProvisional: true };
      }
      if ((this.fileRemovalRevisions.get(filePath) ?? 0) !== removalRevision) return undefined;
      this.touchCache(filePath, { mtime: after.mtimeMs, ctime: after.ctimeMs, summary });
      await this.saveCacheAsync();
      if ((this.fileRemovalRevisions.get(filePath) ?? 0) !== removalRevision) return undefined;
      const resolved = { ...summary, isActive: provisional.isActive };
      if (snapshotVersion === this.fastScanVersion) this.fastSnapshot.set(filePath, resolved);
      return resolved;
    } catch (err) {
      if ((err as NodeJS.ErrnoException).code === 'ENOENT') {
        this.fastSnapshot.delete(filePath);
        this.fastScanVersion++;
        if (this.cache.delete(filePath)) {
          this.bumpCacheRevision();
          await this.saveCacheAsync();
        }
      }
      return undefined;
    }
  }

  public async listSessions(
    activeSessionIds = new Set<string>(),
    query?: string,
    limit: number = 50,
    includeSubsessions = false
  ): Promise<SessionSummary[]> {
    let list = await this.scan(activeSessionIds);

    if (!includeSubsessions) {
      list = list.filter((s) => !s.isSubsession);
    }

    if (query && query.trim().length > 0) {
      const q = query.trim().toLowerCase();
      list = list.filter(
        (s) =>
          s.id.toLowerCase().includes(q) ||
          (s.name && s.name.toLowerCase().includes(q)) ||
          s.cwd.toLowerCase().includes(q) ||
          (s.lastMessagePreview && s.lastMessagePreview.toLowerCase().includes(q))
      );
    }

    return list.slice(0, limit);
  }

  public removeSession(sessionId: string): string | null {
    let deletedPath: string | null = null;
    for (const [filePath, cached] of this.cache.entries()) {
      if (cached.summary.id === sessionId || path.basename(filePath, path.extname(filePath)) === sessionId) {
        deletedPath = filePath;
        break;
      }
    }
    if (!deletedPath) {
      for (const [filePath, summary] of this.fastSnapshot.entries()) {
        if (summary.id === sessionId || path.basename(filePath, path.extname(filePath)) === sessionId) {
          deletedPath = filePath;
          break;
        }
      }
    }
    if (deletedPath) {
      if (this.cache.delete(deletedPath)) this.bumpCacheRevision();
      this.fastSnapshot.delete(deletedPath);
      this.fastScanVersion++;
      this.fileRemovalRevisions.set(deletedPath, ++this.fileRevisionCounter);
      if (fs.existsSync(deletedPath)) {
        try {
          fs.unlinkSync(deletedPath);
        } catch (err) {
          console.error('Failed to unlink session file:', deletedPath, err);
        }
      }
    }
    void this.saveCacheAsync();
    return deletedPath;
  }

  /**
   * Reads a session file without blocking the event loop; pass the text to readTranscript and
   * extractSessionMetadata so a large file is read once instead of twice, synchronously.
   */
  public async readSessionText(filePath: string | null | undefined): Promise<string | undefined> {
    if (!filePath) return undefined;
    try {
      return await fs.promises.readFile(filePath, 'utf8');
    } catch {
      return undefined;
    }
  }

  public readTranscript(filePath: string, content?: string): Array<Record<string, unknown>> {
    const entries: JsonRecord[] = [];
    for (const line of (content ?? fs.readFileSync(filePath, 'utf8')).split('\n')) {
      try {
        const entry: unknown = JSON.parse(line);
        if (isRecord(entry) && entry.type !== 'session') entries.push(entry);
      } catch {
        /* An active terminal may have an unfinished final line. */
      }
    }
    return SessionIndex.projectTranscript(entries);
  }

  public static projectTranscript(entries: JsonRecord[]): Array<Record<string, unknown>> {
    const byId = new Map<unknown, JsonRecord>(entries.filter((e) => e.id).map((e) => [e.id, e]));
    const branch: JsonRecord[] = [];
    const visited = new Set<unknown>();
    let cursor: JsonRecord | undefined = entries.at(-1);
    while (cursor && cursor.id && !visited.has(cursor.id)) {
      visited.add(cursor.id);
      branch.unshift(cursor);
      cursor = byId.get(cursor.parentId);
    }
    const messageOf = (entry: JsonRecord): JsonRecord => (isRecord(entry.message) ? entry.message : entry);
    return (branch.length ? branch : entries)
      .filter((entry) => (entry.type === 'message' || entry.role) && messageOf(entry).role !== 'system')
      .map((entry) => ({ ...messageOf(entry), id: entry.id }));
  }

  private makeSummary(
    sessionId: string,
    filePath: string,
    stat: fs.Stats,
    cwd: string,
    name: string | undefined,
    parentSession: string | undefined,
    messageCount?: number,
    lastMessagePreview?: string,
    firstUserPrompt = '',
    activityTimestamp?: number
  ): SessionSummary | null {
    if (isTemporarySessionCwd(cwd) && !parentSession) return null;
    const isSubagentNameOrId =
      Boolean(
        name &&
        (name.includes('worker#') ||
          /(?:^|_)(?:worker|reviewer|scout|oracle|delegate|researcher|evidence-auditor)#/i.test(name) ||
          /#([0-9a-fA-F]+)/.test(name) ||
          name.startsWith('subagent'))
      ) ||
      Boolean(
        sessionId &&
        (sessionId.includes('worker#') ||
          /(?:^|_)(?:worker|reviewer|scout|oracle|delegate|researcher|evidence-auditor)#/i.test(sessionId) ||
          sessionId.startsWith('subagent') ||
          filePath.includes('subagent'))
      );
    const summary: SessionSummary = {
      id: sessionId,
      name,
      cwd,
      gitRoot: null,
      sessionFile: filePath,
      createdAt: stat.birthtimeMs || stat.mtimeMs,
      lastActivityAt: activityTimestamp ?? (stat.birthtimeMs || stat.mtimeMs),
      sizeBytes: stat.size,
      lastMessagePreview,
      firstUserPrompt,
      isActive: false,
      parentSession,
      isSubsession: Boolean(isSubagentNameOrId || (parentSession && isTemporarySessionCwd(cwd)))
    };
    if (messageCount !== undefined) summary.messageCount = messageCount;
    return summary;
  }

  private async parseSessionFileAsync(
    initialId: string,
    filePath: string,
    stat: fs.Stats,
    _dirName: string
  ): Promise<SessionSummary | null> {
    let sessionId = initialId;
    let cwd = process.cwd();
    let name: string | undefined = sessionId;
    let messageCount = 0;
    let lastMessagePreview: string | undefined;
    let firstUserPrompt = '';
    let lastMessageTimestamp: number | undefined;
    let sessionTimestamp: number | undefined;
    let parentSession: string | undefined;
    let firstLine = true;
    let readFailed = false;
    try {
      const stream = fs.createReadStream(filePath, { encoding: 'utf8' });
      const lines = readline.createInterface({ input: stream, crlfDelay: Infinity });
      for await (const line of lines) {
        if (firstLine) {
          firstLine = false;
          try {
            const header = JSON.parse(line);
            if (header.type === 'session') {
              if (header.parentSession) parentSession = header.parentSession;
              if (header.cwd && isTemporarySessionCwd(header.cwd) && !parentSession) {
                lines.close();
                stream.destroy();
                return null;
              }
            }
          } catch {
            /* Legacy or incomplete headers use the normal parser below. */
          }
        }
        if (!line.trim()) continue;
        try {
          const entry = JSON.parse(line);
          if (entry.type === 'session') {
            sessionTimestamp = parseSessionTimestamp(entry.timestamp);
            if (entry.id) sessionId = entry.id;
            if (entry.cwd) cwd = entry.cwd;
            if (entry.parentSession) parentSession = entry.parentSession;
          }
          if (entry.type === 'session_info') name = entry.name;
          if (entry.sessionName) name = entry.sessionName;
          if (entry.type === 'message' || entry.role) {
            const message = entry.message || entry;
            if (message.role === 'system') continue;
            messageCount++;
            const text = messageText(message);
            if (text) lastMessagePreview = text.slice(0, 100);
            if (!firstUserPrompt) firstUserPrompt = firstPromptOf(message);
            const timestamp = conversationMessageTimestamp(message, entry.timestamp);
            if (timestamp !== undefined) lastMessageTimestamp = timestamp;
          }
        } catch {}
      }
    } catch {
      readFailed = true;
    }
    if (readFailed) return null;
    return this.makeSummary(
      sessionId,
      filePath,
      stat,
      cwd,
      name,
      parentSession,
      messageCount,
      lastMessagePreview,
      firstUserPrompt,
      lastMessageTimestamp ?? sessionTimestamp
    );
  }

  private async parseSessionFileFast(
    filePath: string,
    stat: fs.Stats,
    _dirName: string
  ): Promise<SessionSummary | null> {
    let sessionId = path.basename(filePath, path.extname(filePath));
    let cwd = process.cwd();
    let name: string | undefined = sessionId;
    let hasTailTitle = false;
    let parentSession: string | undefined;
    let lastMessagePreview: string | undefined;
    let lastMessageTimestamp: number | undefined;
    let sessionTimestamp: number | undefined;
    const fd = await fs.promises.open(filePath, 'r');
    let startsAtFileBeginning = false;
    try {
      const head = Buffer.alloc(16 * 1024);
      const headRead = await fd.read(head, 0, head.length, 0);
      const headText = head.subarray(0, headRead.bytesRead).toString('utf8');
      const headerEnd = headText.indexOf('\n');
      const headerComplete = headerEnd >= 0 || stat.size <= headRead.bytesRead;
      if (headerComplete) {
        try {
          const header = JSON.parse(headerEnd >= 0 ? headText.slice(0, headerEnd) : headText);
          if (header.type === 'session') {
            sessionTimestamp = parseSessionTimestamp(header.timestamp);
            if (header.id) sessionId = header.id;
            if (header.cwd) cwd = header.cwd;
            if (header.parentSession) parentSession = header.parentSession;
            if (header.cwd && isTemporarySessionCwd(header.cwd) && !parentSession) return null;
          }
        } catch {
          /* An incomplete or legacy header uses filename defaults. */
        }
      }

      const tailLength = Math.min(64 * 1024, stat.size);
      const tail = Buffer.alloc(tailLength);
      const tailRead = await fd.read(tail, 0, tailLength, Math.max(0, stat.size - tailLength));
      let tailText = tail.subarray(0, tailRead.bytesRead).toString('utf8');
      startsAtFileBeginning = stat.size <= tailLength;
      if (!startsAtFileBeginning) {
        const firstNewline = tailText.indexOf('\n');
        if (firstNewline < 0) tailText = '';
        else tailText = tailText.slice(firstNewline + 1);
      }
      const lines = tailText.split('\n');
      for (const line of lines) {
        if (!line.trim()) continue;
        try {
          const entry = JSON.parse(line);
          if (entry.type === 'session') {
            sessionTimestamp = parseSessionTimestamp(entry.timestamp);
            if (entry.id) sessionId = entry.id;
            if (entry.cwd) cwd = entry.cwd;
            if (entry.parentSession) parentSession = entry.parentSession;
          }
          if (entry.type === 'session_info') {
            name = entry.name;
            hasTailTitle = true;
          }
          if (entry.sessionName) {
            name = entry.sessionName;
            hasTailTitle = true;
          }
          if (entry.type === 'message' || entry.role) {
            const message = entry.message || entry;
            if (message.role === 'system') continue;
            const text = messageText(message);
            if (text) lastMessagePreview = text.slice(0, 100);
            const timestamp = conversationMessageTimestamp(message, entry.timestamp);
            if (timestamp !== undefined) lastMessageTimestamp = timestamp;
          }
        } catch {}
      }
      if (!hasTailTitle) {
        const cached = this.cache.get(filePath);
        if (cached) name = cached.summary.name;
      }
    } finally {
      await fd.close();
    }
    // The tail can start inside a large message or contain only later metadata.
    let lastActivityAt = lastMessageTimestamp ?? sessionTimestamp;
    if (lastMessageTimestamp === undefined && !startsAtFileBeginning) {
      const full = await this.parseSessionFileAsync(sessionId, filePath, stat, _dirName);
      lastActivityAt = full?.lastActivityAt ?? lastActivityAt;
    }
    const firstUserPrompt = await this.readFirstUserPrompt(filePath);
    const freshStat = await fs.promises.stat(filePath);
    return this.makeSummary(
      sessionId,
      filePath,
      freshStat,
      cwd,
      name,
      parentSession,
      undefined,
      lastMessagePreview,
      firstUserPrompt,
      lastActivityAt
    );
  }

  /** The first user prompt in a session file. Reading stops at the first match. */
  private async readFirstUserPrompt(filePath: string): Promise<string> {
    const stream = fs.createReadStream(filePath, { encoding: 'utf8' });
    const lines = readline.createInterface({ input: stream, crlfDelay: Infinity });
    try {
      for await (const line of lines) {
        if (!line.trim()) continue;
        try {
          const entry = JSON.parse(line);
          if (entry.type === 'message' || entry.role) {
            const prompt = firstPromptOf(entry.message || entry);
            if (prompt) return prompt;
          }
        } catch {
          /* Skip malformed lines, as the other parsers do. */
        }
      }
      return '';
    } catch {
      return '';
    } finally {
      lines.close();
      stream.destroy();
    }
  }

  /** The Pi sessions an agent of this parent session runs in. */
  private async childSessionsOf(
    parentSessionId: string,
    parentSessionFile?: string | null
  ): Promise<{ children: SessionSummary[]; resolvedParent?: string }> {
    const { sessions: all } = await this.scanFast();
    const resolvedParent =
      parentSessionFile ||
      all.find(
        (session) =>
          session.id === parentSessionId ||
          path.basename(session.sessionFile) === parentSessionId ||
          path.basename(session.sessionFile, path.extname(session.sessionFile)) === parentSessionId
      )?.sessionFile;
    const isChildOfParent = (child: SessionSummary): boolean => {
      const parent = child.parentSession;
      if (!parent) return false;
      if (parent === parentSessionId) return true;
      if (!resolvedParent) return false;
      const parentPath = path.isAbsolute(parent) ? parent : path.resolve(path.dirname(child.sessionFile), parent);
      return path.resolve(parentPath) === path.resolve(resolvedParent);
    };
    return { children: all.filter(isChildOfParent), resolvedParent };
  }

  /**
   * The transcript of one agent's child session, read from its file on every call: the
   * child is written by the parent's worker, so no cached copy stays current. Only
   * children of the given parent are served.
   */
  public async getSubagentEntries(
    parentSessionId: string,
    parentSessionFile: string | null | undefined,
    childSessionId: string
  ): Promise<Array<Record<string, unknown>>> {
    const { children } = await this.childSessionsOf(parentSessionId, parentSessionFile);
    const child = children.find((candidate) => candidate.id === childSessionId);
    if (!child?.sessionFile) {
      throw Object.assign(new Error(`Session ${childSessionId} is not an agent of ${parentSessionId}.`), {
        code: 'SESSION_NOT_FOUND'
      });
    }
    const text = await this.readSessionText(child.sessionFile);
    return text === undefined ? [] : this.readTranscript(child.sessionFile, text);
  }

  public async getSubagents(
    parentSessionId: string,
    parentSessionFile?: string | null
  ): Promise<
    Array<{
      id: string;
      name: string;
      model?: string;
      cost?: number;
      output: string;
      status: string;
      description?: string;
      toolCallId?: string;
      sessionId?: string;
      unlinked?: boolean;
      /** Child session details, so clients can show what a running agent is doing. */
      agentType?: string;
      prompt?: string;
      activity?: string;
      startedAt?: number;
      updatedAt?: number;
      finished?: boolean;
    }>
  > {
    const { children, resolvedParent } = await this.childSessionsOf(parentSessionId, parentSessionFile);

    type Subagent = {
      id: string;
      name: string;
      model?: string;
      cost?: number;
      output: string;
      status: string;
      description?: string;
      toolCallId?: string;
      sessionId?: string;
      unlinked?: boolean;
      agentType?: string;
      prompt?: string;
      activity?: string;
      startedAt?: number;
      updatedAt?: number;
      finished?: boolean;
    };
    const agentResults = new Map<string, Subagent>();
    if (resolvedParent && fs.existsSync(resolvedParent)) {
      try {
        const lines = readline.createInterface({
          input: fs.createReadStream(resolvedParent, { encoding: 'utf8' }),
          crlfDelay: Infinity
        });
        for await (const line of lines) {
          try {
            const entry = JSON.parse(line);
            const message = entry.message || entry;
            if (
              message.role === 'user' ||
              (entry.type === 'custom_message' && entry.customType === 'subagent-notification')
            ) {
              const text = messageText(message);
              for (const match of text.matchAll(/<task-notification>([\s\S]*?)<\/task-notification>/g)) {
                const notification = match[1] ?? '';
                const id = /<task-id>([^<]+)<\/task-id>/.exec(notification)?.[1]?.trim();
                const status = /<status>([^<]+)<\/status>/.exec(notification)?.[1]?.trim().toLowerCase();
                const toolCallId = /<tool-use-id>([^<]+)<\/tool-use-id>/.exec(notification)?.[1]?.trim();
                const byToolCall = toolCallId
                  ? [...agentResults.values()].filter((item) => item.toolCallId === toolCallId)
                  : [];
                const agent =
                  (id ? agentResults.get(id) : undefined) ?? (byToolCall.length === 1 ? byToolCall[0] : undefined);
                if (agent && status) {
                  agent.status = /error|fail/.test(status)
                    ? 'error'
                    : /stop|cancel/.test(status)
                      ? 'stopped'
                      : /wrapped|steered/.test(status)
                        ? 'steered'
                        : 'completed';
                }
              }
            }
            if (
              entry.type === 'custom' &&
              entry.customType === 'subagents:record' &&
              typeof entry.data?.id === 'string'
            ) {
              // pi-subagents persists a finished top-level agent's final state here.
              const agent = agentResults.get(entry.data.id);
              const status = String(entry.data.status ?? '').toLowerCase();
              if (agent && status) {
                agent.status = /error|fail/.test(status)
                  ? 'error'
                  : /stop|cancel|abort/.test(status)
                    ? 'stopped'
                    : /steer/.test(status)
                      ? 'steered'
                      : 'completed';
              }
            }
            const details = message.details || entry.details;
            if (message.role !== 'toolResult' || message.toolName !== 'Agent' || typeof details?.agentId !== 'string')
              continue;
            const previous = agentResults.get(details.agentId);
            const result: Subagent = {
              id: details.agentId,
              name: details.description || details.subagentType || previous?.name || details.agentId,
              output: typeof details.output === 'string' ? details.output : previous?.output || '',
              status:
                details.status === 'background'
                  ? 'running'
                  : typeof details.status === 'string'
                    ? details.status
                    : previous?.status || 'completed',
              description: typeof details.description === 'string' ? details.description : previous?.description,
              toolCallId:
                typeof message.toolCallId === 'string'
                  ? message.toolCallId
                  : typeof entry.toolCallId === 'string'
                    ? entry.toolCallId
                    : previous?.toolCallId
            };
            agentResults.set(details.agentId, result);
          } catch {
            /* Active session files can end with an incomplete line. */
          }
        }
      } catch {
        /* Parent details are optional; persisted child sessions still work. */
      }
    }

    const childData = new Map<
      string,
      {
        child: SessionSummary;
        output: string;
        lastMessagePreview?: string;
        model?: string;
        cost?: number;
        agentPrefix?: string;
        live: ChildLiveState;
      }
    >();
    for (const child of children) {
      let output = '';
      let lastMessagePreview = child.lastMessagePreview;
      let modelChange: string | undefined;
      let messageModel: string | undefined;
      let cost: number | undefined;
      let agentPrefix: string | undefined;
      const live: ChildLiveState = {};
      try {
        if (child.sessionFile && fs.existsSync(child.sessionFile)) {
          const lines = readline.createInterface({
            input: fs.createReadStream(child.sessionFile, { encoding: 'utf8' }),
            crlfDelay: Infinity
          });
          for await (const line of lines) {
            try {
              const entry = JSON.parse(line);
              if (entry.type === 'model_change' && entry.modelId) modelChange = entry.modelId;
              trackChildLiveState(live, entry);
              if (entry.type === 'session_info' && typeof entry.name === 'string') {
                const suffix = entry.name.slice(entry.name.lastIndexOf('#') + 1);
                if (entry.name.includes('#') && suffix) agentPrefix = suffix;
                if (entry.name.includes('#')) live.agentType = entry.name.slice(0, entry.name.lastIndexOf('#'));
              }
              const costValue = entry.usage?.cost !== undefined ? entry.usage.cost : entry.message?.usage?.cost;
              const turnCost = parseCost(costValue);
              if (turnCost !== undefined) cost = (cost ?? 0) + turnCost;
              if (entry.type === 'message' || entry.role) {
                const msg = entry.message || entry;
                if (typeof msg.model === 'string') messageModel = msg.model;
                else if (typeof entry.model === 'string') messageModel = entry.model;
                if (msg.role !== 'system') {
                  const text = messageText(msg);
                  if (text) lastMessagePreview = text.slice(0, 100);
                }
                if (msg.role === 'assistant') {
                  const content = msg.content;
                  if (typeof content === 'string') {
                    output += (output ? '\n' : '') + content;
                  } else if (Array.isArray(content)) {
                    for (const b of content) {
                      if (b.type === 'text' && b.text) output += (output ? '\n' : '') + b.text;
                    }
                  }
                }
              }
            } catch {}
          }
        }
      } catch {}
      try {
        live.updatedAt = (await fs.promises.stat(child.sessionFile)).mtimeMs;
      } catch {}
      childData.set(child.sessionFile, {
        live,
        child,
        output: output.trim(),
        lastMessagePreview,
        model: messageModel || modelChange,
        cost,
        agentPrefix
      });
    }

    const childMatches = new Map<string, Subagent>();
    labelSiblingPrompts([...childData.values()].map((data) => data.live));
    for (const [file, data] of childData) {
      if (!data.agentPrefix) continue;
      const matches = [...agentResults.values()].filter((result) => result.id.startsWith(data.agentPrefix!));
      const samePrefixChildren = [...childData.values()].filter(
        (candidate) => candidate.agentPrefix === data.agentPrefix
      );
      const [onlyMatch] = matches;
      if (matches.length === 1 && samePrefixChildren.length === 1 && onlyMatch) {
        childMatches.set(file, onlyMatch);
      }
    }

    const result: Subagent[] = [...agentResults.values()];
    for (const [file, data] of childData) {
      const { child, output, lastMessagePreview, model, cost, live, agentPrefix } = data;
      const liveFields = {
        agentType: live.agentType,
        prompt: live.prompt,
        activity: live.activity,
        startedAt: live.startedAt,
        updatedAt: live.updatedAt,
        finished: live.finished
      };
      const agent = childMatches.get(file);
      if (agent) {
        const index = result.findIndex((item) => item.id === agent.id);
        result[index] = {
          ...agent,
          sessionId: child.id,
          model,
          cost,
          output: output || lastMessagePreview || agent.output,
          // A background launch stays "running" in the parent until its
          // notification arrives; one that never comes (worker restarted, agent
          // killed) would stay running forever, so ask the child file instead.
          status: child.isActive
            ? 'running'
            : agent.status === 'running'
              ? childStatus(live, Date.now())
              : agent.status,
          description: agent.description || lastMessagePreview,
          ...liveFields
        };
        continue;
      }
      // Keep ambiguous or legacy child sessions visible without claiming an Agent identity.
      result.push({
        id: child.id,
        sessionId: child.id,
        unlinked: true,
        name: live.agentType && agentPrefix ? `${live.agentType}#${agentPrefix}` : child.name || child.id,
        model,
        cost,
        output: output || lastMessagePreview || '',
        status: child.isActive ? 'running' : childStatus(live, Date.now()),
        description: lastMessagePreview,
        ...liveFields
      });
    }
    return result;
  }

  public extractSessionMetadata(
    filePath: string,
    preloaded?: string
  ): {
    usage?: SessionUsage;
    model?: string | null;
    thinkingLevel?: string | null;
  } {
    let model: string | null = null;
    let thinkingLevel: string | null = null;
    let totalCost = 0;
    let hasCost = false;
    let totalTokens = 0;
    let inputTokens = 0;
    let outputTokens = 0;
    let hasTokens = false;
    let currentModel: string | null = null;
    const byModel: Record<string, { cost?: number; tokens: { total: number; input: number; output: number } }> = {};

    try {
      if (preloaded !== undefined || (filePath && fs.existsSync(filePath))) {
        const content = preloaded ?? fs.readFileSync(filePath, 'utf8');
        const lines = content.split('\n').filter(Boolean);
        for (const line of lines) {
          try {
            const entry = JSON.parse(line);
            if (entry.type === 'model_change' && (entry.modelId || entry.model)) {
              model = entry.modelId || entry.model;
              currentModel = model;
            }
            if (entry.type === 'thinking_change' && entry.thinkingLevel) {
              thinkingLevel = entry.thinkingLevel;
            }
            if (entry.thinkingLevel) {
              thinkingLevel = entry.thinkingLevel;
            }
            if (entry.message?.model) {
              currentModel = entry.message.model;
            }
            if (entry.modelId || entry.model) {
              currentModel = entry.modelId || entry.model;
            }

            const u = entry.usage || entry.message?.usage;
            if (u) {
              let lineCost = 0;
              let hasLineCost = false;
              const parsedCost = parseCost(
                entry.usage?.cost !== undefined ? entry.usage.cost : entry.message?.usage?.cost
              );
              if (parsedCost !== undefined) {
                totalCost += parsedCost;
                lineCost = parsedCost;
                hasCost = true;
                hasLineCost = true;
              }

              let lineTotalTokens = 0;
              let lineInputTokens = 0;
              let lineOutputTokens = 0;
              let hasLineTokens = false;

              if (u.tokens && typeof u.tokens === 'object') {
                if (typeof u.tokens.total === 'number') totalTokens = u.tokens.total;
                if (typeof u.tokens.input === 'number') inputTokens = u.tokens.input;
                if (typeof u.tokens.output === 'number') outputTokens = u.tokens.output;
                lineTotalTokens = Number(u.tokens.total) || 0;
                lineInputTokens = Number(u.tokens.input) || 0;
                lineOutputTokens = Number(u.tokens.output) || 0;
                hasTokens = true;
                hasLineTokens = true;
              } else if (u.totalTokens !== undefined) {
                totalTokens = Number(u.totalTokens) || totalTokens;
                lineTotalTokens = Number(u.totalTokens) || 0;
                hasTokens = true;
                hasLineTokens = true;
              } else if (u.total !== undefined) {
                totalTokens = Number(u.total) || totalTokens;
                lineTotalTokens = Number(u.total) || 0;
                hasTokens = true;
                hasLineTokens = true;
              }

              if (hasLineCost || hasLineTokens) {
                let modelKey = entry.message?.model || entry.model || entry.modelId || currentModel;
                if (
                  entry.type === 'compaction' ||
                  entry.role === 'compactionSummary' ||
                  entry.type === 'summary' ||
                  ((entry.message?.role === 'toolResult' || entry.role === 'toolResult') &&
                    !entry.message?.model &&
                    !entry.model)
                ) {
                  modelKey = 'Tools/summaries';
                } else if (!modelKey) {
                  modelKey = model || 'Main model';
                }
                const bucket = (byModel[modelKey] ??= { tokens: { total: 0, input: 0, output: 0 } });
                if (hasLineCost) {
                  bucket.cost = (bucket.cost ?? 0) + lineCost;
                }
                if (hasLineTokens) {
                  bucket.tokens.total += lineTotalTokens;
                  bucket.tokens.input += lineInputTokens;
                  bucket.tokens.output += lineOutputTokens;
                }
              }
            }
          } catch {}
        }
      }
    } catch {}

    const usage: SessionUsage = {};
    if (hasCost) {
      usage.cost = totalCost;
    }
    if (hasTokens) {
      usage.totalTokens = totalTokens;
      usage.tokens = {
        total: totalTokens,
        input: inputTokens,
        output: outputTokens
      };
    }
    if (Object.keys(byModel).length > 0) {
      usage.byModel = byModel;
      usage.models = byModel;
    }

    return {
      usage: Object.keys(usage).length > 0 ? usage : undefined,
      model,
      thinkingLevel
    };
  }
}

/** What a child session's file says about the agent running in it. */
export interface ChildLiveState {
  agentType?: string;
  prompt?: string;
  /** Internal: prompt lines, used to tell sibling workflow agents apart. */
  promptLines?: string[];
  activity?: string;
  startedAt?: number;
  updatedAt?: number;
  finished?: boolean;
  errored?: boolean;
}

const ACTIVITY_ARG_KEYS = ['command', 'path', 'file_path', 'pattern', 'query', 'url', 'description', 'prompt'];

function oneLine(text: string, max: number): string {
  const line = text.replace(/\s+/g, ' ').trim();
  return line.length > max ? `${line.slice(0, max - 1)}…` : line;
}

/** Folds one session-file entry into the child's live state. */
export function trackChildLiveState(live: ChildLiveState, entry: unknown): void {
  if (!isRecord(entry)) return;
  if (entry.type === 'session' && typeof entry.timestamp === 'string') {
    const startedAt = Date.parse(entry.timestamp);
    if (Number.isFinite(startedAt)) live.startedAt = startedAt;
    return;
  }
  const message = entry.type === 'message' ? entry.message : undefined;
  if (!isRecord(message)) return;
  if (message.role === 'user') {
    if (live.prompt === undefined) {
      const lines = messageText(message)
        .split('\n')
        .map((line) => line.trim().replace(/^#+\s*/, ''))
        .filter(Boolean);
      live.promptLines = lines.slice(0, 400);
      // Skip short headings such as "CONTESTO" so the label says what the agent does.
      const text = lines.find((line) => line.length >= 24) ?? lines[0];
      if (text) live.prompt = oneLine(text, 160);
    }
    live.finished = false;
    return;
  }
  if (message.role === 'toolResult') {
    live.finished = false;
    return;
  }
  if (message.role !== 'assistant') return;
  const blocks: unknown[] = Array.isArray(message.content) ? message.content : [];
  const calls = blocks.filter((block): block is JsonRecord => isRecord(block) && block.type === 'toolCall');
  const lastCall = calls[calls.length - 1];
  if (lastCall) {
    const args: JsonRecord = isRecord(lastCall.arguments) ? lastCall.arguments : {};
    const key = ACTIVITY_ARG_KEYS.find((name) => {
      const value = args[name];
      return typeof value === 'string' && value.trim() !== '';
    });
    live.activity = oneLine(key ? `${lastCall.name}: ${args[key]}` : String(lastCall.name ?? 'tool'), 140);
  } else {
    const text =
      blocks
        .filter((block): block is JsonRecord => isRecord(block) && block.type === 'text')
        .map((block) => block.text)
        .join('\n') || (typeof message.content === 'string' ? message.content : '');
    const lastLine = text
      .split('\n')
      .map((line: string) => line.trim())
      .filter(Boolean)
      .pop();
    if (lastLine) live.activity = oneLine(lastLine, 140);
  }
  live.finished = message.stopReason !== 'toolUse' && calls.length === 0;
  live.errored = message.stopReason === 'error' || message.stopReason === 'aborted';
}

// shortcut: a child that stopped writing for this long counts as done; a single
// tool call that runs longer shows as completed until the agent writes again.
const CHILD_IDLE_MS = 10 * 60 * 1000;

const TASK_LINE = /^(compito|task|obiettivo|goal|ruolo|role|mission)\b/i;

/**
 * Workflow agents usually share a long common preamble, so their first prompt
 * line is identical. Label each with its first line the siblings do not share.
 */
export function labelSiblingPrompts(children: ChildLiveState[]): void {
  const groups = new Map<string, ChildLiveState[]>();
  for (const child of children) {
    const first = child.promptLines?.[0];
    if (first === undefined) continue;
    groups.set(first, [...(groups.get(first) ?? []), child]);
  }
  for (const group of groups.values()) {
    if (group.length < 2) continue;
    const sets = group.map((child) => new Set(child.promptLines));
    group.forEach((child, index) => {
      const own = (child.promptLines ?? []).filter((line) =>
        sets.some((set, other) => other !== index && !set.has(line))
      );
      const label = own.find((line) => TASK_LINE.test(line)) ?? own.find((line) => line.length >= 24) ?? own[0];
      if (label) child.prompt = oneLine(label, 160);
    });
  }
}

/** Status of a child session that runs inside a worker, not as a daemon session. */
export function childStatus(live: ChildLiveState, now: number): string {
  if (live.finished) return live.errored ? 'error' : 'completed';
  return live.updatedAt !== undefined && now - live.updatedAt < CHILD_IDLE_MS ? 'running' : 'completed';
}
