import { isRecord, readProperty } from '../errors/errors.js';
import { PROVISIONAL_KEY } from '../pi/PiEventAdapter.js';

/**
 * Pi's live `message_end` carries no id; Pi gives a message its entry id only when it writes the message to the
 * session file. The daemon forwards a live message under a provisional id (ADR 0031, PCP spec 5.3) and, when a turn
 * ends, matches the provisional messages to the entries Pi wrote, so a client can name each message by its stored id.
 */

/** One provisional message named by its session-file entry id. */
export interface MessageIdentification {
  provisionalId: string;
  entryId: string;
}

/** Whether a transcript entry still carries a provisional id. */
export function isProvisional(entry: Record<string, unknown>): boolean {
  return entry[PROVISIONAL_KEY] === true;
}

/** The id of the last entry with a stored id: the `since` cursor for Pi's `get_entries`. */
export function lastStoredId(entries: ReadonlyArray<Record<string, unknown>>): string | undefined {
  for (let i = entries.length - 1; i >= 0; i--) {
    const entry = entries[i];
    if (entry && !isProvisional(entry) && typeof entry.id === 'string' && entry.id) return entry.id;
  }
  return undefined;
}

/**
 * Matches the provisional messages of [transcript], in order, to the message entries of [stored] (Pi's
 * `get_entries` result), in order. A provisional message takes the next stored message of the same role, with the
 * same timestamp when both carry one; a stored message with no live counterpart is skipped.
 */
export function identifyMessages(
  transcript: ReadonlyArray<Record<string, unknown>>,
  stored: readonly unknown[]
): MessageIdentification[] {
  const candidates = stored.flatMap((entry) => {
    const message = readProperty(entry, 'message');
    const id = readProperty(entry, 'id');
    return readProperty(entry, 'type') === 'message' && isRecord(message) && typeof id === 'string' && id
      ? [{ id, role: message.role, timestamp: message.timestamp }]
      : [];
  });
  const found: MessageIdentification[] = [];
  let cursor = 0;
  for (const entry of transcript) {
    if (!isProvisional(entry) || typeof entry.id !== 'string') continue;
    for (let i = cursor; i < candidates.length; i++) {
      const candidate = candidates[i];
      if (!candidate || candidate.role !== entry.role) continue;
      const bothTimed = typeof candidate.timestamp === 'number' && typeof entry.timestamp === 'number';
      if (bothTimed && candidate.timestamp !== entry.timestamp) continue;
      found.push({ provisionalId: entry.id, entryId: candidate.id });
      cursor = i + 1;
      break;
    }
  }
  return found;
}
