import * as fs from 'node:fs';
import * as path from 'node:path';
import type { PinRailMark, PinRailPayload } from '@piframe/pcp-ts';
import { getPiFrameBaseDir } from '../config/config.js';
import { isRecord } from '../errors/errors.js';
import { isProvisional } from './messageIdentity.js';

/**
 * A session's pinned messages (ADR 0031, PCP spec 4.7). The daemon keeps them in its own file per session, keyed by
 * the session-file entry id, and never in Pi's session file. The pin rail is built from the session's transcript:
 * the current branch's user and assistant messages.
 */

/** One stored pin. */
export interface StoredPin {
  entryId: string;
  pinnedAt: number;
}

/** The longest excerpt a mark carries, in characters, before it is cut. */
const EXCERPT_LENGTH = 120;

type TranscriptEntry = Record<string, unknown>;

function pinsPath(sessionId: string): string {
  if (!/^[\w-]+$/.test(sessionId)) throw new Error('Invalid session id');
  return path.join(getPiFrameBaseDir(), 'pins', `${sessionId}.json`);
}

function isStoredPin(value: unknown): value is StoredPin {
  return isRecord(value) && typeof value.entryId === 'string' && typeof value.pinnedAt === 'number';
}

/** The session's stored pins, in the order they were pinned; none when the file is missing or unreadable. */
export function readPins(sessionId: string): StoredPin[] {
  try {
    const parsed: unknown = JSON.parse(fs.readFileSync(pinsPath(sessionId), 'utf8'));
    const pins: unknown = isRecord(parsed) ? parsed.pins : undefined;
    return Array.isArray(pins) ? pins.filter(isStoredPin) : [];
  } catch {
    return [];
  }
}

function writePins(sessionId: string, pins: StoredPin[]): void {
  const file = pinsPath(sessionId);
  if (pins.length === 0) {
    fs.rmSync(file, { force: true });
    return;
  }
  fs.mkdirSync(path.dirname(file), { recursive: true });
  const temporary = `${file}.${process.pid}.tmp`;
  fs.writeFileSync(temporary, JSON.stringify({ pins }), { mode: 0o600 });
  fs.renameSync(temporary, file);
}

/** Pins or unpins [entryId]; pinning a pinned message or unpinning one that is not pinned changes nothing. */
export function setPinned(sessionId: string, entryId: string, pinned: boolean, now = Date.now()): void {
  const pins = readPins(sessionId);
  const has = pins.some((pin) => pin.entryId === entryId);
  if (pinned && !has) writePins(sessionId, [...pins, { entryId, pinnedAt: now }]);
  if (!pinned && has)
    writePins(
      sessionId,
      pins.filter((pin) => pin.entryId !== entryId)
    );
}

/** Deletes the session's pins, with the session. */
export function deletePins(sessionId: string): void {
  fs.rmSync(pinsPath(sessionId), { force: true });
}

function textOf(entry: TranscriptEntry): string {
  const content = entry.content;
  if (typeof content === 'string') return content;
  if (!Array.isArray(content)) return typeof entry.text === 'string' ? entry.text : '';
  return content
    .map((block: unknown) =>
      isRecord(block) && block.type === 'text' && typeof block.text === 'string' ? block.text : ''
    )
    .join('');
}

function excerptOf(text: string): string {
  const collapsed = text.replace(/\s+/g, ' ').trim();
  return collapsed.length > EXCERPT_LENGTH ? `${collapsed.slice(0, EXCERPT_LENGTH).trimEnd()}…` : collapsed;
}

/** A user or assistant message of the branch, with its index among them. */
interface BranchMessage {
  entry: TranscriptEntry;
  position: number;
  text: string;
}

/** The final answer of each run: its message (named by the id the transcript gives it) and its text. */
interface FinalAnswer {
  named: BranchMessage;
  text: string;
}

function branchMessages(entries: readonly TranscriptEntry[]): BranchMessage[] {
  const messages: BranchMessage[] = [];
  for (const entry of entries) {
    if (entry.role !== 'user' && entry.role !== 'assistant') continue;
    messages.push({ entry, position: messages.length, text: textOf(entry) });
  }
  return messages;
}

/**
 * The final answer of each run: the last assistant message with text before the next prompt. The transcript shows
 * an answer that follows a text-less assistant message (tool calls only) as one bubble under that message's id.
 */
function finalAnswers(messages: readonly BranchMessage[]): FinalAnswer[] {
  const answers: FinalAnswer[] = [];
  let last: FinalAnswer | null = null;
  for (let i = 0; i < messages.length; i++) {
    const message = messages[i];
    if (!message) continue;
    if (message.entry.role === 'user') {
      if (last) answers.push(last);
      last = null;
      continue;
    }
    if (!message.text.trim()) continue;
    const previous = messages[i - 1];
    const mergesIntoPrevious = previous?.entry.role === 'assistant' && !previous.text.trim();
    last = { named: mergesIntoPrevious ? previous : message, text: message.text };
  }
  if (last) answers.push(last);
  return answers;
}

function idOf(entry: TranscriptEntry): string | undefined {
  return typeof entry.id === 'string' && entry.id && !isProvisional(entry) ? entry.id : undefined;
}

/** Whether [entryId] is a user prompt or a final answer of [entries] with a stored id. */
export function isPinnable(entries: readonly TranscriptEntry[], entryId: string): boolean {
  const messages = branchMessages(entries);
  if (messages.some((message) => message.entry.role === 'user' && idOf(message.entry) === entryId)) return true;
  return finalAnswers(messages).some((answer) => idOf(answer.named.entry) === entryId);
}

/** A message time in milliseconds: Pi writes a number, some session files an ISO string. */
function timeOf(value: unknown): number | null {
  if (typeof value === 'number' && Number.isFinite(value)) return value;
  if (typeof value !== 'string') return null;
  const parsed = Date.parse(value);
  return Number.isNaN(parsed) ? null : parsed;
}

/** The pin rail of [entries]: every user prompt and every pinned final answer, in branch order. */
export function pinRail(entries: readonly TranscriptEntry[], pinnedIds: readonly string[]): PinRailPayload {
  const pinned = new Set(pinnedIds);
  const messages = branchMessages(entries);
  const answers = new Map(finalAnswers(messages).map((answer) => [answer.named.position, answer.text]));
  const marks: PinRailMark[] = [];
  for (const message of messages) {
    const entryId = idOf(message.entry);
    if (!entryId) continue;
    const isPrompt = message.entry.role === 'user';
    const answerText = answers.get(message.position);
    if (!isPrompt && !(answerText !== undefined && pinned.has(entryId))) continue;
    const timestamp = message.entry.timestamp;
    marks.push({
      entryId,
      role: isPrompt ? 'user' : 'assistant',
      position: message.position,
      excerpt: excerptOf(isPrompt ? message.text : (answerText ?? '')),
      timestamp: timeOf(timestamp),
      pinned: pinned.has(entryId)
    });
  }
  return { messageCount: messages.length, marks };
}
