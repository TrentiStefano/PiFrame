import { createHash } from 'node:crypto';
import * as fs from 'node:fs';
import * as path from 'node:path';
import { getPiFrameBaseDir } from '../config/config.js';
import { isRecord, type JsonRecord } from '../errors/errors.js';
import { isProvisional } from './messageIdentity.js';
import { maxVisualFileBytes } from './visualDefinition.js';
import {
  isSavedSurface,
  readSurface,
  surfaceIdOf,
  surfaceMigrations,
  withinLimit,
  type SavedSurface
} from './surfaceSchema.js';

const maxDefinitionBytes = 2 * 1024 * 1024;
/** A saved copy also holds its revision number. */
const maxFileBytes = Math.max(maxDefinitionBytes + 1024, maxVisualFileBytes);
function key(...parts: string[]) {
  return createHash('sha256').update(JSON.stringify(parts)).digest('hex');
}
/** Everything the daemon keeps about one session's surfaces; deleting the session removes it. */
export function surfaceDirectory(sessionId: string) {
  return path.join(getPiFrameBaseDir(), 'surfaces', key(sessionId));
}
export function deleteSurfaceHistory(sessionId: string) {
  fs.rmSync(surfaceDirectory(sessionId), { recursive: true, force: true });
}

type Revision = { revision?: number; definition: SavedSurface };

/** A successful result's details: a numbered revision, or the bare definition saved before revisions. */
function revisionOf(value: unknown): Revision | undefined {
  if (isRecord(value) && isRecord(value.definition)) {
    const revision = typeof value.revision === 'number' ? value.revision : undefined;
    return isSavedSurface(value.definition) ? { revision, definition: value.definition } : undefined;
  }
  return isSavedSurface(value) ? { definition: value } : undefined;
}

/** Keeps the first copy of each call's revision: it is never rewritten. */
function recover(file: string, recorded: Revision | undefined) {
  try {
    const stat = fs.statSync(file, { throwIfNoEntry: false });
    if (stat?.isFile() && stat.size <= maxFileBytes) {
      const original = revisionOf(JSON.parse(fs.readFileSync(file, 'utf8')));
      if (original) return { ...original, revision: original.revision ?? recorded?.revision };
    }
  } catch {
    /* A damaged copy can be recovered from Pi's recorded call. */
  }
  if (recorded && withinLimit(recorded.definition, maxDefinitionBytes)) {
    const temp = file + '.' + process.pid + '.tmp';
    try {
      fs.mkdirSync(path.dirname(file), { recursive: true });
      fs.writeFileSync(temp, JSON.stringify(recorded), { mode: 0o600 });
      fs.renameSync(temp, file);
    } catch {
      /* A read-only home must not make the transcript unreadable. */
    }
  }
  return recorded;
}

export function isSurfaceTool(name: unknown) {
  return name === 'ui_render' || name === 'ui_update' || name === 'ui_visualize';
}

/** A call's arguments as Pi recorded them, for blocks whose arguments were replaced by what they published. */
const recordedArguments = new WeakMap<object, unknown>();

type SurfaceCall = { entryId: string; provisional: boolean; block: JsonRecord };

/** Each successful surface call of the branch with its result, in order. */
export function* successfulCalls(entries: JsonRecord[]) {
  const calls = new Map<string, SurfaceCall>();
  for (const entry of entries) {
    if (entry.role === 'user') calls.clear();
    if (typeof entry.id !== 'string' || !entry.id) continue;
    if (entry.role === 'assistant' && Array.isArray(entry.content)) {
      for (const block of entry.content) {
        if (isRecord(block) && block.type === 'toolCall' && isSurfaceTool(block.name) && typeof block.id === 'string') {
          calls.set(block.id, { entryId: entry.id, provisional: isProvisional(entry), block });
        }
      }
    }
    if (entry.role !== 'toolResult' || typeof entry.toolCallId !== 'string') continue;
    const call = calls.get(entry.toolCallId);
    calls.delete(entry.toolCallId);
    if (!call || entry.isError || !isSurfaceTool(entry.toolName)) continue;
    yield { ...call, toolCallId: entry.toolCallId, result: entry };
  }
}

function savedFile(sessionId: string, entryId: string, toolCallId: string) {
  return path.join(surfaceDirectory(sessionId), key(entryId, toolCallId) + '.json');
}

/**
 * A fork takes its own copy of each saved revision on its branch, so that nothing that later happens to the
 * parent, deletion included, reaches it. Pi keeps entry ids when it forks.
 */
export function inheritSurfaceHistory(parentId: string, forkId: string, entries: JsonRecord[]) {
  for (const { entryId, toolCallId } of successfulCalls(entries)) {
    const source = savedFile(parentId, entryId, toolCallId);
    try {
      if (!fs.statSync(source, { throwIfNoEntry: false })?.isFile()) continue;
      fs.mkdirSync(surfaceDirectory(forkId), { recursive: true });
      fs.copyFileSync(source, savedFile(forkId, entryId, toolCallId));
    } catch {
      /* The fork still reads Pi's recorded calls. */
    }
  }
  restoreSurfaces(forkId, entries);
}

/** Only rehydrate calls on the active branch with a matching successful result. Each call's
 * arguments become the complete definition it published, numbered by `surfaceRevision`.
 * Calls Pi has not named yet are rehydrated in memory only.
 * The client validates the catalog and tree again before rendering. Never run a tool on replay.
 */
export function restoreSurfaces(
  sessionId: string,
  entries: JsonRecord[],
  newResults?: Set<string>,
  migrations = surfaceMigrations
) {
  const latest = new Map<unknown, number>();
  for (const { entryId, provisional, block, toolCallId, result } of successfulCalls(entries)) {
    const args = recordedArguments.has(block) ? recordedArguments.get(block) : block.arguments;
    let saved =
      revisionOf(result.details) ??
      (isSavedSurface(args) ? { definition: args, revision: block.surfaceRevision as number | undefined } : undefined);
    const resultId = result.id as string;
    const committed = !provisional && !isProvisional(result);
    if (committed && (!newResults || newResults.has(resultId))) {
      saved = recover(savedFile(sessionId, entryId, toolCallId), saved);
    }
    if (!saved) continue;
    const id = surfaceIdOf(saved.definition);
    const revision = saved.revision ?? (latest.get(id) ?? 0) + 1;
    latest.set(id, revision);
    recordedArguments.set(block, args);
    block.arguments = readSurface(saved.definition, migrations, maxDefinitionBytes);
    block.surfaceRevision = revision;
  }
}
