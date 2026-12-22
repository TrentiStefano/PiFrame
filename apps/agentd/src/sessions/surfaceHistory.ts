import { createHash } from 'node:crypto';
import * as fs from 'node:fs';
import * as path from 'node:path';
import { getPiFrameBaseDir } from '../config/config.js';
import { isRecord, type JsonRecord } from '../errors/errors.js';
import { isProvisional } from './messageIdentity.js';
import { maxVisualFileBytes, visualDefinition } from './visualDefinition.js';

const maxDefinitionBytes = 2 * 1024 * 1024;
/** A saved copy also holds its revision number. */
const maxFileBytes = Math.max(maxDefinitionBytes + 1024, maxVisualFileBytes);
function key(...parts: string[]) {
  return createHash('sha256').update(JSON.stringify(parts)).digest('hex');
}
function directory(sessionId: string) {
  return path.join(getPiFrameBaseDir(), 'surfaces', key(sessionId));
}
export function deleteSurfaceHistory(sessionId: string) {
  fs.rmSync(directory(sessionId), { recursive: true, force: true });
}

function definition(value: unknown): JsonRecord | undefined {
  if (isRecord(value) && value.visual !== undefined) return visualDefinition(value);
  if (
    !isRecord(value) ||
    value.schemaVersion !== 1 ||
    typeof value.title !== 'string' ||
    typeof value.alternative !== 'string' ||
    !isRecord(value.message) ||
    !isRecord(value.message.createSurface) ||
    !Array.isArray(value.message.createSurface.components)
  )
    return;
  return Buffer.byteLength(JSON.stringify(value)) <= maxDefinitionBytes ? value : undefined;
}

type Revision = { revision?: number; definition: JsonRecord };

/** A successful result's details: a numbered revision, or the bare definition saved before revisions. */
function revisionOf(value: unknown): Revision | undefined {
  if (isRecord(value) && isRecord(value.definition)) {
    const found = definition(value.definition);
    const revision = typeof value.revision === 'number' ? value.revision : undefined;
    return found && { revision, definition: found };
  }
  const found = definition(value);
  return found && { definition: found };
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
  if (recorded) {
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

/** Only rehydrate calls on the active branch with a matching successful result. Each call's
 * arguments become the complete definition it published, numbered by `surfaceRevision`.
 * Calls Pi has not named yet are rehydrated in memory only.
 * The client validates the catalog and tree again before rendering. Never run a tool on replay.
 */
export function restoreSurfaces(sessionId: string, entries: JsonRecord[], newResults?: Set<string>) {
  const calls = new Map<string, { entryId: string; provisional: boolean; block: JsonRecord }>();
  const latest = new Map<unknown, number>();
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
    const { block } = call;
    const restored = definition(block.arguments);
    let saved =
      revisionOf(entry.details) ??
      (restored && { definition: restored, revision: block.surfaceRevision as number | undefined });
    const committed = !call.provisional && !isProvisional(entry);
    if (committed && (!newResults || newResults.has(entry.id))) {
      const file = path.join(directory(sessionId), key(call.entryId, entry.toolCallId) + '.json');
      saved = recover(file, saved);
    }
    if (!saved) continue;
    const surface = saved.definition as { message?: { createSurface: JsonRecord }; visual?: JsonRecord };
    const id = (surface.message?.createSurface ?? surface.visual!).surfaceId;
    const revision = saved.revision ?? (latest.get(id) ?? 0) + 1;
    latest.set(id, revision);
    block.arguments = saved.definition;
    block.surfaceRevision = revision;
  }
}
