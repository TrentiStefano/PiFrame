/**
 * A snapshot or a history page can hold many revisions of a large custom visual. A client with
 * `surfaces.deferred.v1` gets those as their title and summary, and asks `session.getSurface` for one when it shows
 * it (PCP spec "Large custom visuals"). Only what is sent changes, never what the daemon holds.
 */
import { isRecord } from '../errors/errors.js';
import { surfaceIdOf } from '../sessions/surfaceSchema.js';

/** Arguments of a call above this many bytes are named instead of sent. */
export const inlineVisualBytes = 64 * 1024;

/** A `JSON.stringify` replacer for the calls a history numbered. */
export function deferLargeVisuals(_key: string, value: unknown): unknown {
  if (!isRecord(value) || value.type !== 'toolCall' || typeof value.surfaceRevision !== 'number') return value;
  const definition = value.arguments;
  if (!isRecord(definition) || !isRecord(definition.visual)) return value;
  if (Buffer.byteLength(JSON.stringify(definition)) <= inlineVisualBytes) return value;
  const { schemaVersion, title, alternative } = definition;
  const surfaceId = surfaceIdOf(definition);
  return { ...value, arguments: { schemaVersion, title, alternative, deferred: true, visual: { surfaceId } } };
}
