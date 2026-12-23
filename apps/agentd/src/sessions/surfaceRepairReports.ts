import type { SurfacePreferences } from '@piframe/pcp-ts';
import { readSurfacePreferences } from '../config/surfacePreferences.js';
import { createCodedError, readProperty, type JsonRecord } from '../errors/errors.js';

/**
 * Which custom visuals the run still going has published, so that a client's report of a failure reaches only that
 * run, once (PCP spec, "Repair"). Nothing is restored from history: replay and reopening never record anything.
 * How many attempts are left is the worker's to count (`pi/surfaceRepair.ts`).
 */
export class RunVisuals {
  private readonly published = new Map<string, { revision: number; toolCallId: string; reported: boolean }>();
  private cancelled = false;

  /** A message Pi completed in this run. */
  record(message: unknown): void {
    if (readProperty(message, 'role') !== 'toolResult' || readProperty(message, 'isError')) return;
    const details = readProperty(message, 'details');
    const id = readProperty(readProperty(readProperty(details, 'definition'), 'visual'), 'surfaceId');
    const revision = readProperty(details, 'revision');
    const toolCallId = readProperty(message, 'toolCallId');
    if (typeof id !== 'string' || typeof revision !== 'number' || typeof toolCallId !== 'string') return;
    this.published.set(id, { revision, toolCallId, reported: false });
  }

  /** The user stopped the run. */
  cancel(): void {
    this.cancelled = true;
  }

  /** The run is over. */
  settle(): void {
    this.published.clear();
    this.cancelled = false;
  }

  /** Whether this failure is news to the run; a second report of the same revision is not. */
  take(surfaceId: string, revision: number, toolCallId: string): boolean {
    const found = this.published.get(surfaceId);
    if (this.cancelled || !found || found.reported) return false;
    if (found.revision !== revision || found.toolCallId !== toolCallId) return false;
    found.reported = true;
    return true;
  }
}

const reasons = ['error', 'notReady', 'unresponsive', 'exited', 'badMessage'];
const fields = ['surfaceId', 'revision', 'toolCallId', 'reason', 'message'];
const maxMessage = 300;

/**
 * The visual's own words, which are untrusted: no control, format or direction characters, nothing that looks like
 * a path, an address or a secret, and at most 300 characters.
 */
export function cleanVisualText(text: string): string {
  return text
    .slice(0, 4 * 1024)
    .replace(/[\s\p{C}]+/gu, ' ')
    .replace(/\b(?:file|https?|wss?|blob|data):\S+/gi, '[address]')
    .replace(/(?:\b[a-z]:[\\/]|\\\\|(?<![\w.])\/(?=[\w.-]+\/))\S*/gi, '[path]')
    .replace(/[\w+=-]{32,}/g, '[token]')
    .trim()
    .slice(0, maxMessage)
    .replace(/\p{Surrogate}/gu, '');
}

export type ReportingSession = {
  readOnly: boolean;
  isSubsession: boolean;
  runVisuals: RunVisuals;
  worker?: { send(command: { command: string; arguments: JsonRecord }): Promise<unknown> };
};

/**
 * `surface.reportFailure`: tells the worker of the originating run that a visual it published failed in a client.
 * A report that is not about that run is ignored, not an error: a client cannot know whether the run is still going.
 */
export async function reportVisualFailure(
  session: ReportingSession | undefined,
  payload: JsonRecord,
  preferences: () => SurfacePreferences = readSurfacePreferences
): Promise<{ forwarded: boolean }> {
  const { surfaceId, revision, toolCallId, reason, message } = payload;
  if (
    Object.keys(payload).some((key) => !fields.includes(key)) ||
    typeof surfaceId !== 'string' ||
    typeof revision !== 'number' ||
    typeof toolCallId !== 'string' ||
    !reasons.includes(String(reason)) ||
    (message !== undefined && typeof message !== 'string')
  )
    throw createCodedError('Send surfaceId, revision, toolCallId, a known reason and a text.', 'COMMAND_REJECTED');
  const worker = session?.worker;
  // Never starts a worker: without one there is no run to tell.
  if (!session || !worker || session.readOnly || session.isSubsession || !preferences().automaticRepair)
    return { forwarded: false };
  if (!session.runVisuals.take(surfaceId, revision, toolCallId)) return { forwarded: false };
  const text = message === undefined ? '' : cleanVisualText(message);
  const report = JSON.stringify({ surfaceId, revision, reason, ...(text && { message: text }) });
  try {
    // An extension command: Pi runs it at once, also during a run, and records no message of the user.
    await worker.send({ command: 'prompt', arguments: { message: `/piframe-surface-repair ${report}` } });
  } catch {
    return { forwarded: false };
  }
  return { forwarded: true };
}
