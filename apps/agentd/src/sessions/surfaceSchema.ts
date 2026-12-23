/**
 * PiFrame versions its surface schema on its own (ADR 0032). A saved definition is never rewritten: it is
 * converted each time it is read, and one that cannot be converted is read as its title and summary.
 * Nothing here looks at what a surface draws.
 */
import { isRecord, readProperty, type JsonRecord } from '../errors/errors.js';
import { visualDefinition } from './visualDefinition.js';

export const surfaceSchemaVersion = 1;

/** Version N's entry turns a copy of its definition into version N+1. */
export type SurfaceMigrations = ReadonlyMap<unknown, (older: JsonRecord) => JsonRecord>;

/** Empty while version 1 is the only one. */
export const surfaceMigrations: SurfaceMigrations = new Map();

/** A summary is a sentence or two; this only bounds what a damaged record can put in a transcript. */
const maxSummaryCharacters = 4000;

/** What every version keeps, so a reader that knows nothing else can still name and describe the view. */
export type SavedSurface = JsonRecord & { schemaVersion: number; title: string; alternative: string };

export function isSavedSurface(value: unknown): value is SavedSurface {
  return (
    isRecord(value) &&
    typeof value.schemaVersion === 'number' &&
    typeof value.title === 'string' &&
    typeof value.alternative === 'string'
  );
}

export function surfaceIdOf(definition: unknown): string | undefined {
  const id =
    readProperty(readProperty(readProperty(definition, 'message'), 'createSurface'), 'surfaceId') ??
    readProperty(readProperty(definition, 'visual'), 'surfaceId');
  return typeof id === 'string' ? id : undefined;
}

/** A custom visual has budgets of its own for its source and data; every other view has one for the whole. */
export function withinLimit(definition: JsonRecord, maxBytes: number) {
  if (definition.visual !== undefined) return visualDefinition(definition) !== undefined;
  return Buffer.byteLength(JSON.stringify(definition)) <= maxBytes;
}

function migrate(saved: SavedSurface, migrations: SurfaceMigrations) {
  let definition: JsonRecord = saved;
  let version = saved.schemaVersion;
  while (version < surfaceSchemaVersion) {
    const step = migrations.get(version);
    if (!step) return;
    definition = step(structuredClone(definition));
    version += 1;
  }
  return version === surfaceSchemaVersion && surfaceIdOf(definition) !== undefined ? definition : undefined;
}

/** The definition a client gets for [saved], or a summary with nothing to draw. */
export function readSurface(saved: SavedSurface, migrations = surfaceMigrations, maxBytes = Infinity): JsonRecord {
  try {
    const current = migrate(saved, migrations);
    if (current && withinLimit(current, maxBytes)) return current;
  } catch {
    /* A definition a migration cannot read is as good as an unknown one. */
  }
  const surfaceId = surfaceIdOf(saved);
  const source = readProperty(readProperty(saved, 'visual'), 'source');
  // A visual from another version keeps its program as text to read; nothing here or in a client runs it.
  if (
    saved.schemaVersion !== surfaceSchemaVersion &&
    typeof source === 'string' &&
    Buffer.byteLength(source) <= 1 << 20
  )
    return {
      schemaVersion: saved.schemaVersion,
      title: saved.title.slice(0, maxSummaryCharacters),
      alternative: saved.alternative.slice(0, maxSummaryCharacters),
      visual: { ...(surfaceId === undefined ? {} : { surfaceId }), source }
    };
  return {
    schemaVersion: saved.schemaVersion,
    title: saved.title.slice(0, maxSummaryCharacters),
    alternative: saved.alternative.slice(0, maxSummaryCharacters),
    message: { createSurface: { ...(surfaceId === undefined ? {} : { surfaceId }), components: [] } }
  };
}
