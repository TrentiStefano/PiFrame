import { isRecord, type JsonRecord } from '../errors/errors.js';

const maxSourceBytes = 1024 * 1024;
const maxDataBytes = 2 * 1024 * 1024;
/** A saved copy: JSON writes a control character in six bytes, and the envelope adds a little. */
export const maxVisualFileBytes = 6 * maxSourceBytes + maxDataBytes + 16 * 1024;

/** A `ui_visualize` definition within its budgets. The worker and the client check the whole contract. */
export function visualDefinition(value: unknown): JsonRecord | undefined {
  if (
    !isRecord(value) ||
    value.schemaVersion !== 1 ||
    typeof value.title !== 'string' ||
    typeof value.alternative !== 'string' ||
    !isRecord(value.visual)
  )
    return;
  const { surfaceId, source, data } = value.visual;
  if (typeof surfaceId !== 'string' || typeof source !== 'string' || !isRecord(data)) return;
  if (Buffer.byteLength(source) > maxSourceBytes) return;
  try {
    return Buffer.byteLength(JSON.stringify(data)) <= maxDataBytes ? value : undefined;
  } catch {
    // Nested too deeply to serialize.
    return;
  }
}
