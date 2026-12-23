/**
 * The surfaces of one session's history, for a client that has only loaded part of it (PCP spec "Listing a
 * session's surfaces"). It reads the entries `restoreSurfaces` numbered and completed, which are the active branch
 * of that session: another branch, session, side conversation or subagent is never in them.
 */
import { isRecord, type JsonRecord } from '../errors/errors.js';
import { successfulCalls } from './surfaceHistory.js';
import { surfaceIdOf } from './surfaceSchema.js';

/** The newest surfaces, and the newest revisions of each, that one list holds: it stays a small message. */
const maxListedSurfaces = 200;
const maxListedRevisions = 50;
const maxTitleCharacters = 200;

type Publication = {
  entryId: string;
  toolCallId: string;
  toolName: string;
  revision: number;
  surfaceId?: string;
  definition: JsonRecord & { title: string };
  editedByUser: boolean;
};

function* publications(entries: JsonRecord[]): Generator<Publication> {
  for (const { entryId, toolCallId, block, result } of successfulCalls(entries)) {
    const definition = block.arguments;
    if (!isRecord(definition) || typeof definition.title !== 'string') continue;
    // Calls saved before revisions were numbered are first revisions.
    const revision = typeof block.surfaceRevision === 'number' ? block.surfaceRevision : 1;
    yield {
      entryId,
      toolCallId,
      toolName: String(result.toolName),
      revision,
      surfaceId: surfaceIdOf(definition),
      editedByUser: block.editedByUser === true,
      definition: definition as JsonRecord & { title: string }
    };
  }
}

export function listSurfaces(entries: JsonRecord[]) {
  type Listed = {
    surfaceId?: string;
    title: string;
    revisions: Array<{ revision: number; entryId: string; toolCallId: string; editedByUser?: true }>;
  };
  const surfaces = new Map<string, Listed>();
  let truncated = false;
  for (const { entryId, toolCallId, revision, surfaceId, definition, editedByUser } of publications(entries)) {
    // A view from before surface ids stands alone under its call.
    const identity = surfaceId ?? toolCallId;
    const listed = surfaces.get(identity) ?? { surfaceId, title: '', revisions: [] };
    listed.title = definition.title.slice(0, maxTitleCharacters);
    listed.revisions.push({ revision, entryId, toolCallId, ...(editedByUser && { editedByUser }) });
    if (listed.revisions.length > maxListedRevisions) {
      listed.revisions.shift();
      truncated = true;
    }
    // Keeps the map in the order of each surface's latest publication.
    surfaces.delete(identity);
    surfaces.set(identity, listed);
  }
  const newest = [...surfaces.values()].reverse();
  return { truncated: truncated || newest.length > maxListedSurfaces, surfaces: newest.slice(0, maxListedSurfaces) };
}

/** One revision's definition, as the transcript would send it, or nothing when this history does not hold it. */
export function findSurface(entries: JsonRecord[], toolCallId: unknown, revision: unknown) {
  let found: Publication | undefined;
  for (const call of publications(entries))
    if (call.toolCallId === toolCallId && call.revision === revision) found = call;
  return (
    found && {
      toolName: found.toolName,
      toolCallId: found.toolCallId,
      revision: found.revision,
      definition: found.definition
    }
  );
}
