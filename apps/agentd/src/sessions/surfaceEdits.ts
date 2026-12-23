/**
 * The revisions a reader saved from an edited definition (PCP spec "Saving an edited surface"). Pi's session file
 * is never written: each is a file of its own beside the session's other surfaces, keyed to the Pi entry it was
 * saved after, so that it belongs to the branches holding that entry. For everything that reads surfaces it is a
 * successful call placed after that entry, which `withSurfaceEdits` adds to the entries.
 */
import * as fs from 'node:fs';
import * as path from 'node:path';
import { isDeepStrictEqual } from 'node:util';
import { ulid } from 'ulid';
import type { SurfaceEditSummary } from '@piframe/pcp-ts';
import { createCodedError, isRecord, readProperty, type JsonRecord } from '../errors/errors.js';
import { isProvisional, lastStoredId } from './messageIdentity.js';
import { successfulCalls, surfaceDirectory } from './surfaceHistory.js';
import { surfaceIdOf } from './surfaceSchema.js';
import { surfaceDefinitionError } from './surfaceValidation.js';

/** What a session can hold: a reader saves by hand, so this only stops a client that does not. */
export const maxSavedEdits = 200;

export type SavedEdit = {
  toolCallId: string;
  entryId: string;
  surfaceId: string;
  revision: number;
  definition: JsonRecord & { title: string; alternative: string };
};

function directory(sessionId: string) {
  return path.join(surfaceDirectory(sessionId), 'edits');
}

function isSavedEdit(value: unknown): value is SavedEdit {
  return (
    isRecord(value) &&
    typeof value.toolCallId === 'string' &&
    typeof value.entryId === 'string' &&
    typeof value.surfaceId === 'string' &&
    typeof value.revision === 'number' &&
    isRecord(value.definition)
  );
}

/** Every saved edit of the session, on any branch, in the order they were saved. */
export function readSurfaceEdits(sessionId: string): SavedEdit[] {
  let names: string[];
  try {
    names = fs.readdirSync(directory(sessionId)).filter((name) => name.endsWith('.json'));
  } catch {
    return [];
  }
  // The names are ULIDs, so they sort by the time of the save.
  return names.sort().flatMap((name) => {
    try {
      const saved: unknown = JSON.parse(fs.readFileSync(path.join(directory(sessionId), name), 'utf8'));
      return isSavedEdit(saved) ? [saved] : [];
    } catch {
      return [];
    }
  });
}

function write(sessionId: string, edit: SavedEdit) {
  const file = path.join(directory(sessionId), edit.toolCallId + '.json');
  fs.mkdirSync(path.dirname(file), { recursive: true });
  const temp = `${file}.${process.pid}.tmp`;
  fs.writeFileSync(temp, JSON.stringify(edit), { mode: 0o600 });
  fs.renameSync(temp, file);
}

function toolOf(definition: JsonRecord) {
  return definition.visual === undefined ? 'ui_render' : 'ui_visualize';
}

/** [entries] with each saved edit of this branch as a successful call after the entry it was saved after. */
export function withSurfaceEdits(sessionId: string, entries: JsonRecord[]): JsonRecord[] {
  const edits = readSurfaceEdits(sessionId);
  if (edits.length === 0) return entries;
  const after = new Map<unknown, SavedEdit[]>();
  for (const edit of edits) after.set(edit.entryId, [...(after.get(edit.entryId) ?? []), edit]);
  return entries.flatMap((entry) => [
    entry,
    ...(after.get(entry.id) ?? []).flatMap(({ toolCallId, entryId, revision, definition }) => [
      {
        id: entryId,
        role: 'assistant',
        content: [
          {
            type: 'toolCall',
            id: toolCallId,
            name: toolOf(definition),
            arguments: definition,
            surfaceRevision: revision,
            editedByUser: true
          }
        ]
      },
      { id: entryId, role: 'toolResult', toolName: toolOf(definition), toolCallId, content: [], details: null }
    ])
  ]);
}

function summaryOf({ toolCallId, entryId, surfaceId, revision, definition }: SavedEdit): SurfaceEditSummary {
  const { title, alternative } = definition;
  return { surfaceId, revision, toolCallId, entryId, title, alternative, custom: definition.visual !== undefined };
}

/** What a snapshot says of the saved edits of the active branch: no definitions. */
export function surfaceEditSummaries(sessionId: string, entries: JsonRecord[]): SurfaceEditSummary[] {
  const held = new Set(entries.map((entry) => entry.id));
  return readSurfaceEdits(sessionId)
    .filter((edit) => held.has(edit.entryId))
    .map(summaryOf);
}

/** A fork takes its own copy of each edit saved within its branch. */
export function inheritSurfaceEdits(parentId: string, forkId: string, entries: JsonRecord[]) {
  const held = new Set(entries.map((entry) => entry.id));
  for (const edit of readSurfaceEdits(parentId)) {
    if (!held.has(edit.entryId)) continue;
    try {
      write(forkId, edit);
    } catch {
      /* A read-only home must not stop a fork. */
    }
  }
}

function refuse(reason: string, details?: object): never {
  throw Object.assign(createCodedError(`The view was not saved: ${reason}`, 'COMMAND_REJECTED'), { details });
}

export type SavingSession = {
  id: string;
  readOnly: boolean;
  isSubsession: boolean;
  isStreaming: boolean;
  runStartedAt: number | null;
  entries: JsonRecord[];
};

/** The newest publication of a surface on the branch, and whether Pi has recorded its result yet. */
function latestOf(entries: JsonRecord[], surfaceId: string) {
  let latest: { revision: number; definition: unknown; toolCallId: string; recorded: boolean } | undefined;
  for (const { block, result, toolCallId, provisional } of successfulCalls(entries)) {
    if (surfaceIdOf(block.arguments) !== surfaceId) continue;
    const revision = typeof block.surfaceRevision === 'number' ? block.surfaceRevision : 1;
    const recorded = !provisional && !isProvisional(result);
    latest = { revision, definition: block.arguments, toolCallId, recorded };
  }
  return latest;
}

/**
 * Saves [payload] as the revision after `baseRevision`. Nothing is awaited between reading the latest revision and
 * writing the next one, so two clients can never get the same number. A run is refused: its worker could be
 * publishing that number at this moment.
 */
export async function saveSurfaceEdit(session: SavingSession, payload: JsonRecord): Promise<SurfaceEditSummary> {
  const { surfaceId, baseRevision, definition } = payload;
  // The only wait: what follows reads and writes in one turn.
  const invalid = await surfaceDefinitionError(definition);
  if (session.readOnly || session.isSubsession) refuse('this session is read-only.');
  if (typeof surfaceId !== 'string' || typeof baseRevision !== 'number' || !isRecord(definition))
    refuse('the request is malformed.');
  if (session.isStreaming || session.runStartedAt !== null)
    refuse('Pi is working. Save when it has finished; your edit is kept.');
  if (invalid) refuse(invalid);
  if (surfaceIdOf(definition) !== surfaceId) refuse(`definition must keep surfaceId ${surfaceId}.`);
  const latest = latestOf(withSurfaceEdits(session.id, session.entries), surfaceId);
  if (!latest) refuse('this session has no such view.');
  const edits = readSurfaceEdits(session.id);
  if (latest.revision !== baseRevision) {
    // The repeat of a save whose answer was lost.
    const made = edits.find((edit) => edit.toolCallId === latest.toolCallId);
    if (made && latest.revision === baseRevision + 1 && isDeepStrictEqual(made.definition, definition))
      return summaryOf(made);
    refuse(`it is at revision ${latest.revision} now, not ${baseRevision}.`, {
      surfaceConflict: { latestRevision: latest.revision }
    });
  }
  if ((readProperty(latest.definition, 'visual') === undefined) !== (definition.visual === undefined))
    refuse('a view stays native or custom.');
  const entryId = lastStoredId(session.entries);
  if (!latest.recorded || !entryId) refuse('Pi has not recorded this answer yet. Try again in a moment.');
  if (edits.length >= maxSavedEdits) refuse(`this session already holds ${maxSavedEdits} saved edits.`);
  const edit: SavedEdit = {
    toolCallId: `edit_${ulid()}`,
    entryId,
    surfaceId,
    revision: baseRevision + 1,
    definition: definition as SavedEdit['definition']
  };
  write(session.id, edit);
  return summaryOf(edit);
}
