import * as fs from 'node:fs';
import * as path from 'node:path';
import type { SurfaceGenerationMode, SurfacePreferences } from '@piframe/pcp-ts';
import { getPiFrameBaseDir } from './config.js';
import { isRecord } from '../errors/errors.js';

/**
 * The generated-surface preferences every client shares (PCP spec 4.8). Main workers read the same file before
 * each run (`pi/nativeSurfaceExtension.ts`), so a change needs no restart.
 */
export const SURFACE_PREFERENCES_FILE = 'surface-preferences.json';

const MODES: readonly SurfaceGenerationMode[] = ['automatic', 'onRequest', 'off'];
const isMode = (value: unknown): value is SurfaceGenerationMode => MODES.some((mode) => mode === value);

function preferencesPath(): string {
  return path.join(getPiFrameBaseDir(), SURFACE_PREFERENCES_FILE);
}

/** The stored preferences; the defaults (automatic generation, repair on) when none are stored or readable. */
export function readSurfacePreferences(): SurfacePreferences {
  let stored: Record<string, unknown> = {};
  try {
    const parsed: unknown = JSON.parse(fs.readFileSync(preferencesPath(), 'utf8'));
    if (isRecord(parsed)) stored = parsed;
  } catch {
    // Nothing saved yet.
  }
  return {
    generation: isMode(stored.generation) ? stored.generation : 'automatic',
    automaticRepair: stored.automaticRepair !== false
  };
}

/** Stores the fields named in [change], which must name at least one and nothing else. */
export function writeSurfacePreferences(change: Record<string, unknown>): SurfacePreferences {
  const next = readSurfacePreferences();
  const { generation, automaticRepair, ...unknown } = change;
  const valid =
    Object.keys(unknown).length === 0 &&
    (generation !== undefined || automaticRepair !== undefined) &&
    (generation === undefined || isMode(generation)) &&
    (automaticRepair === undefined || typeof automaticRepair === 'boolean');
  if (!valid) {
    throw Object.assign(new Error('Send generation (automatic, onRequest or off) and/or automaticRepair.'), {
      code: 'COMMAND_REJECTED'
    });
  }
  if (isMode(generation)) next.generation = generation;
  if (typeof automaticRepair === 'boolean') next.automaticRepair = automaticRepair;
  const file = preferencesPath();
  fs.mkdirSync(path.dirname(file), { recursive: true });
  const temporary = `${file}.${process.pid}.tmp`;
  fs.writeFileSync(temporary, JSON.stringify(next), { mode: 0o600 });
  fs.renameSync(temporary, file);
  return next;
}
