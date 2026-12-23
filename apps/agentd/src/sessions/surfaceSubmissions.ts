import { createHash } from 'node:crypto';
import * as fs from 'node:fs';
import * as path from 'node:path';
import { createCodedError, isRecord, readProperty, type JsonRecord } from '../errors/errors.js';
import { isSurfaceTool, surfaceDirectory } from './surfaceHistory.js';
import { assertSurfaceSubmission, dataLine } from './surfaceSubmission.js';
import { withSurfaceEdits } from './surfaceEdits.js';

/**
 * Accepts each form submission once and tells a client that has not caught up about conflicting ones
 * (PCP spec, "Form submission"). One small file per session, deleted with the session's surfaces. A fork does
 * not take it: a retry names the session it was first sent to, and what a fork has sent is in its own history.
 */

/** The newest submissions of a session that are kept. An older one is only known from the history. */
export const keptSubmissions = 100;
/** A larger answer from Pi is not kept: its retry is still answered as successful. */
const maxAnswerBytes = 4 * 1024;

type Submission = {
  id: string;
  hash: string;
  textHash: string;
  form: string;
  /** False from just before the message is handed to Pi until Pi has answered. */
  done: boolean;
  data?: unknown;
};

export type SubmittingSession = {
  id: string;
  readOnly: boolean;
  /** A subagent's or workflow's transcript, which is only read. */
  isSubsession?: boolean;
  entries: JsonRecord[];
  queue: { steering: string[]; followUp: string[] };
};

/** Submissions of this process that have not settled, by session and ID. */
const running = new Map<string, { hash: string; form: string; textHash: string; outcome: Promise<unknown> }>();

function sha(value: unknown) {
  return createHash('sha256').update(JSON.stringify(value)).digest('hex');
}

function fileOf(sessionId: string) {
  return path.join(surfaceDirectory(sessionId), 'submissions.json');
}

function read(sessionId: string): Submission[] {
  try {
    const parsed: unknown = JSON.parse(fs.readFileSync(fileOf(sessionId), 'utf8'));
    return Array.isArray(parsed) ? (parsed as Submission[]).filter((record) => isRecord(record)) : [];
  } catch {
    return [];
  }
}

function write(sessionId: string, records: Submission[]) {
  const file = fileOf(sessionId);
  fs.mkdirSync(path.dirname(file), { recursive: true });
  const temp = `${file}.${process.pid}.tmp`;
  fs.writeFileSync(temp, JSON.stringify(records.slice(-keptSubmissions)), { mode: 0o600 });
  fs.renameSync(temp, file);
}

/** Changes a record that is still there: a session deleted meanwhile must not get its file back. */
function update(sessionId: string, id: string, change: (record: Submission) => Submission[]) {
  const records = read(sessionId);
  if (!records.some((record) => record.id === id)) return;
  write(
    sessionId,
    records.flatMap((record) => (record.id === id ? change(record) : [record]))
  );
}

function formOf(data: unknown) {
  return sha(['surfaceId', 'revision', 'toolCallId'].map((name) => readProperty(data, name)));
}

/** A user message of the transcript as it was sent. */
function textOf(entry: JsonRecord) {
  if (typeof entry.content === 'string') return entry.content;
  if (!Array.isArray(entry.content)) return typeof entry.text === 'string' ? entry.text : '';
  return entry.content.map((block: unknown) => String(readProperty(block, 'text') ?? '')).join('');
}

/** The messages the session holds or has queued for Pi. */
function sentTexts(session: SubmittingSession) {
  return [
    ...session.entries.filter((entry) => entry.role === 'user').map(textOf),
    ...session.queue.steering,
    ...session.queue.followUp
  ];
}

/** A saved edit is a revision as any other. */
function latestRevision(session: SubmittingSession, surfaceId: unknown) {
  let latest = 0;
  for (const entry of withSurfaceEdits(session.id, session.entries)) {
    if (entry.role !== 'assistant' || !Array.isArray(entry.content)) continue;
    for (const block of entry.content) {
      if (!isRecord(block) || !isSurfaceTool(block.name) || typeof block.surfaceRevision !== 'number') continue;
      const published =
        readProperty(readProperty(readProperty(block.arguments, 'message'), 'createSurface'), 'surfaceId') ??
        readProperty(readProperty(block.arguments, 'visual'), 'surfaceId');
      if (published === surfaceId) latest = Math.max(latest, block.surfaceRevision);
    }
  }
  return latest;
}

/** What has been sent from one form revision, counting what is on its way. */
function submissionsOf(session: SubmittingSession, form: string) {
  const ids = new Set(read(session.id).flatMap((record) => (record.form === form ? [record.id] : [])));
  for (const [key, pending] of running) {
    const [sessionId, id] = JSON.parse(key) as [string, string];
    if (sessionId === session.id && pending.form === form) ids.add(id);
  }
  const inHistory = sentTexts(session).filter((text) => {
    const data = dataLine(text);
    return data !== undefined && formOf(data) === form;
  });
  return Math.max(ids.size, inHistory.length);
}

/** A refusal the client can act on: show these numbers and, if the user goes ahead, send them back. */
function conflict(session: SubmittingSession, surface: unknown, reason: string, unconfirmed?: true): never {
  throw Object.assign(createCodedError(`The form was not sent: ${reason}`, 'COMMAND_REJECTED'), {
    details: {
      surfaceConflict: {
        submissions: submissionsOf(session, formOf(surface)),
        latestRevision: latestRevision(session, readProperty(surface, 'surfaceId')),
        ...(unconfirmed && { unconfirmed })
      }
    }
  });
}

function assertSameContent(earlier: { hash: string }, hash: string) {
  if (earlier.hash === hash) return;
  throw createCodedError('The form was not sent: its submission ID was used for other content.', 'COMMAND_REJECTED');
}

/** The answer to a repeat of a recorded submission. */
function repeat(session: SubmittingSession, record: Submission, surface: unknown) {
  if (record.done) return record.data;
  // The daemon stopped while handing it to Pi: only the history can tell whether it arrived.
  const earlier = read(session.id).filter((other) => other.textHash === record.textHash);
  const position = earlier.findIndex((other) => other.id === record.id);
  if (sentTexts(session).filter((text) => sha(text) === record.textHash).length > position) {
    update(session.id, record.id, (found) => [{ ...found, done: true }]);
    return;
  }
  conflict(session, surface, 'it was interrupted before Pi confirmed it, so it may or may not have arrived.', true);
}

/**
 * Runs [deliver] for a new submission and answers a repeated one with the first answer. [deliver] calls
 * `commit` immediately before it writes to Pi. A failure before that leaves nothing behind, and so does a refusal
 * by Pi. Any other failure after it may or may not have reached Pi, so the record stays unconfirmed.
 */
export async function submitSurfaceOnce(
  session: SubmittingSession,
  payload: JsonRecord,
  deliver: (commit: () => void) => Promise<unknown>
): Promise<unknown> {
  const { text, surface } = payload;
  const id = readProperty(surface, 'submissionId');
  const hash = sha([text, formOf(surface), Object.entries(Object(readProperty(surface, 'values'))).sort()]);
  const key = JSON.stringify([session.id, id]);
  const pending = running.get(key);
  if (pending) {
    assertSameContent(pending, hash);
    return pending.outcome;
  }
  const record = read(session.id).find((other) => other.id === id);
  if (record) {
    assertSameContent(record, hash);
    return repeat(session, record, surface);
  }

  // Nothing is awaited from here to `running.set`, so two clients cannot both pass the checks.
  assertSurfaceSubmission(
    {
      readOnly: session.readOnly || Boolean(session.isSubsession),
      entries: withSurfaceEdits(session.id, session.entries)
    },
    payload
  );
  const form = formOf(surface);
  const revision = Number(readProperty(surface, 'revision'));
  const latest = latestRevision(session, readProperty(surface, 'surfaceId'));
  if (latest > Number(readProperty(surface, 'knownRevision') ?? revision))
    conflict(session, surface, 'a newer version of this view was published.');
  if (submissionsOf(session, form) > Number(readProperty(surface, 'knownSubmissions') ?? 0))
    conflict(session, surface, 'this version of the form was already submitted.');

  const submissionId = String(id);
  const textHash = sha(text);
  let committed = false;
  const commit = () => {
    write(session.id, [...read(session.id), { id: submissionId, hash, textHash, form, done: false }]);
    committed = true;
  };
  const outcome = Promise.resolve()
    .then(() => deliver(commit))
    .then(
      (data) => {
        const kept = Buffer.byteLength(JSON.stringify(data) ?? '') <= maxAnswerBytes ? data : undefined;
        update(session.id, submissionId, (found) => [{ ...found, done: true, data: kept }]);
        return data;
      },
      (error: unknown) => {
        if (committed && readProperty(error, 'refusedByPi')) update(session.id, submissionId, () => []);
        throw error;
      }
    )
    .finally(() => running.delete(key));
  running.set(key, { hash, form, textHash, outcome });
  return outcome;
}

/** Queued messages the user took back never reached Pi: their submissions can be sent again. */
export function forgetDroppedSubmissions(sessionId: string, queued: string[]) {
  const records = read(sessionId);
  if (records.length === 0) return;
  for (const text of queued) {
    const index = records.map((record) => record.textHash).lastIndexOf(sha(text));
    if (index >= 0) records.splice(index, 1);
  }
  write(sessionId, records);
}
