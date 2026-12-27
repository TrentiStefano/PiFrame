import * as fs from 'node:fs';
import * as http from 'node:http';
import * as path from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';
import { getDaemonJsonPath, getRuntimeDir, readRuntimeInfo } from './runtime.js';
import { errorCode } from '../errors/errors.js';

/** A busy daemon can answer late; the app's probe (DaemonLocator) waits as long. */
const HEALTH_TIMEOUT_MS = 3_000;
/** A daemon writes daemon.json within seconds of its lock (finding Pi is the slow part, 5 s per attempt). */
const STARTUP_GRACE_MS = 60_000;
/** A takeover is a few synchronous file calls; an older claim was left by a crash. */
const TAKEOVER_CLAIM_MAX_AGE_MS = 10_000;
/** Windows denies access to a file that another daemon is deleting right now; the denial ends with the deletion. */
const BUSY_FILE_CODES = ['EPERM', 'EACCES', 'EBUSY'];
const BUSY_FILE_RETRIES = 5;
const BUSY_FILE_RETRY_DELAY_MS = 50;

export interface LockHandle {
  release: () => void;
}

/** The lock file as read once, to tell later whether it is still the same lock. */
interface LockSnapshot {
  content: string;
  mtimeMs: number;
}

export function isPidAlive(pid: number): boolean {
  if (!pid || pid <= 0) return false;
  try {
    process.kill(pid, 0);
    return true;
  } catch (err: unknown) {
    return errorCode(err) === 'EPERM'; // Process exists but lacks permission to signal
  }
}

export function getLockFilePath(): string {
  return path.join(getRuntimeDir(), 'daemon.lock');
}

/**
 * Takes the single-instance lock, or returns null when another daemon holds it. A lock left by a crash is taken
 * over, also when its process id now belongs to an unrelated program.
 */
export async function acquireSingleInstanceLock(): Promise<LockHandle | null> {
  for (let retry = 0; ; retry++) {
    try {
      return await tryAcquire();
    } catch (err: unknown) {
      if (retry === BUSY_FILE_RETRIES || !BUSY_FILE_CODES.includes(String(errorCode(err)))) throw err;
      await delay(BUSY_FILE_RETRY_DELAY_MS);
    }
  }
}

async function tryAcquire(): Promise<LockHandle | null> {
  const lockFile = getLockFilePath();
  const existing = readLock(lockFile);
  if (existing && (await isHeldByDaemon(existing))) return null;

  const acquired = existing ? takeOver(lockFile, existing) : createExclusively(lockFile, String(process.pid));
  if (!acquired) return null; // Race condition: another daemon was faster

  return {
    release: () => {
      try {
        if (readLock(lockFile)?.content === String(process.pid)) fs.unlinkSync(lockFile);
      } catch {}
    }
  };
}

function readLock(lockFile: string): LockSnapshot | null {
  try {
    return { content: fs.readFileSync(lockFile, 'utf8').trim(), mtimeMs: fs.statSync(lockFile).mtimeMs };
  } catch (err: unknown) {
    if (errorCode(err) === 'ENOENT') return null;
    throw err;
  }
}

/** Creates the file with this content; false when it already exists. */
function createExclusively(file: string, content: string): boolean {
  try {
    fs.writeFileSync(file, content, { flag: 'wx', encoding: 'utf8' });
    return true;
  } catch (err: unknown) {
    if (errorCode(err) === 'EEXIST') return false;
    throw err;
  }
}

/**
 * A live process id alone proves nothing: the system reuses the id of a crashed daemon. The holder is a daemon when
 * it answers as one on the port in daemon.json, or when its lock is so recent that it may still be starting.
 */
async function isHeldByDaemon(lock: LockSnapshot): Promise<boolean> {
  const mayBeStarting = Math.abs(Date.now() - lock.mtimeMs) < STARTUP_GRACE_MS;
  const pid = parseInt(lock.content, 10);
  if (Number.isNaN(pid)) return mayBeStarting; // Created by another daemon but not filled yet, or corrupt
  if (pid === process.pid || !isPidAlive(pid)) return false;

  const info = readRuntimeInfo();
  if (info?.pid !== pid) return mayBeStarting;
  if (await mayBeDaemon(info.port, pid)) return true;
  // A daemon.json older than the lock is from the crashed daemon, whose id the starting one happened to get.
  return mayBeStarting && !isWrittenAfter(getDaemonJsonPath(), lock.mtimeMs);
}

function isWrittenAfter(file: string, timeMs: number): boolean {
  try {
    return fs.statSync(file).mtimeMs >= timeMs;
  } catch {
    return false;
  }
}

/**
 * Asks the loopback health endpoint for its process id. Only a refused connection or a complete answer from someone
 * else says no: a late answer or a dropped connection can come from a busy daemon.
 */
function mayBeDaemon(port: number, pid: number): Promise<boolean> {
  return new Promise((resolve) => {
    const req = http.get({ host: '127.0.0.1', port, path: '/api/health', agent: false }, (res) => {
      let body = '';
      res.setEncoding('utf8');
      res.on('data', (chunk: string) => (body += chunk));
      res.on('end', () => finish(healthPid(body) === pid));
      res.on('error', () => finish(true));
    });
    const timer = setTimeout(() => finish(true), HEALTH_TIMEOUT_MS);
    const finish = (answer: boolean): void => {
      clearTimeout(timer);
      resolve(answer);
      req.destroy();
    };
    req.on('error', (err) => finish(errorCode(err) !== 'ECONNREFUSED'));
  });
}

function healthPid(body: string): unknown {
  try {
    const health: unknown = JSON.parse(body);
    return typeof health === 'object' && health !== null && 'pid' in health ? health.pid : undefined;
  } catch {
    return undefined;
  }
}

/**
 * Replaces a stale lock. Two daemons can find the same lock stale: without the claim file, the slower one would
 * delete the lock that the faster one has just written, and both would run.
 */
function takeOver(lockFile: string, stale: LockSnapshot): boolean {
  const claim = `${lockFile}.takeover`;
  if (!claimTakeover(claim)) return false;
  try {
    const current = readLock(lockFile);
    if (current) {
      if (current.content !== stale.content || current.mtimeMs !== stale.mtimeMs) return false;
      fs.unlinkSync(lockFile);
    }
    return createExclusively(lockFile, String(process.pid));
  } finally {
    try {
      fs.rmSync(claim, { force: true });
    } catch {} // A claim left behind expires
  }
}

function claimTakeover(claim: string): boolean {
  if (createExclusively(claim, String(process.pid))) return true;
  const existing = readLock(claim);
  if (existing && Math.abs(Date.now() - existing.mtimeMs) < TAKEOVER_CLAIM_MAX_AGE_MS) return false;
  fs.rmSync(claim, { force: true });
  return createExclusively(claim, String(process.pid));
}
