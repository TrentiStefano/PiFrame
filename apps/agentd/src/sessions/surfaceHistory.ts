import { createHash } from 'node:crypto';
import * as fs from 'node:fs';
import * as path from 'node:path';
import { getPiFrameBaseDir } from '../config/config.js';
import { isRecord, type JsonRecord } from '../errors/errors.js';
import { isProvisional } from './messageIdentity.js';

const maxDefinitionBytes = 2 * 1024 * 1024;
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

function recover(file: string, recorded: JsonRecord | undefined) {
  try {
    const stat = fs.statSync(file, { throwIfNoEntry: false });
    if (stat?.isFile() && stat.size <= maxDefinitionBytes) {
      const original = definition(JSON.parse(fs.readFileSync(file, 'utf8')));
      if (original) return original;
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

/** Only rehydrate calls on the active branch with a matching successful result.
 * The client validates the catalog and tree again before rendering. Never run a tool on replay.
 */
export function restoreSurfaces(sessionId: string, entries: JsonRecord[], newResults?: Set<string>) {
  const calls = new Map<string, { entryId: string; block: JsonRecord }>();
  for (const entry of entries) {
    if (entry.role === 'user') calls.clear();
    if (typeof entry.id !== 'string' || !entry.id || isProvisional(entry)) continue;
    if (entry.role === 'assistant' && Array.isArray(entry.content)) {
      for (const block of entry.content) {
        if (
          isRecord(block) &&
          block.type === 'toolCall' &&
          block.name === 'ui_render' &&
          typeof block.id === 'string'
        ) {
          calls.set(block.id, { entryId: entry.id, block });
        }
      }
    }
    if (entry.role !== 'toolResult' || typeof entry.toolCallId !== 'string') continue;
    const call = calls.get(entry.toolCallId);
    calls.delete(entry.toolCallId);
    if (!call || entry.isError || entry.toolName !== 'ui_render' || (newResults && !newResults.has(entry.id))) continue;
    const file = path.join(directory(sessionId), key(call.entryId, entry.toolCallId) + '.json');
    const saved = recover(file, definition(entry.details) ?? definition(call.block.arguments));
    if (saved) call.block.arguments = saved;
  }
}
