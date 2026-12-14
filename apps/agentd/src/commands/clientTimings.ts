import type { ClientFrameSummary, ClientLaunchMark, ClientReportTimingsPayload } from '@piframe/pcp-ts';
import { createCodedError, isRecord } from '../errors/errors.js';

/**
 * `client.reportTimings` (PCP spec 4.6): a client's launch marks or one interaction's frame summary, written to
 * the daemon's local log as one line (#227, ADR 0016). The payload is checked as strictly as the schema, because
 * it comes from remote devices too and every field ends up in the log.
 */

const LAUNCH_MARKS: readonly ClientLaunchMark[] = [
  'pageStart',
  'bootstrapDone',
  'firstFrame',
  'sessionListUsable',
  'sessionOpened'
];
const DISPLAY_MODES = ['standalone', 'browser', 'desktop'] as const;
const TOP_LEVEL_KEYS = new Set(['report', 'displayMode', 'viewport', 'version', 'marks', 'frames']);
const VIEWPORT_KEYS = new Set(['width', 'height', 'pixelRatio']);
const FRAME_KEYS = new Set(['interaction', 'count', 'dropped', 'worstMs', 'durationMs']);
const MAX_VERSION_LENGTH = 64;
const INTERACTION_PATTERN = /^[A-Za-z][A-Za-z0-9.]{0,63}$/;
const VERSION_PATTERN = /^[^\s\u0000-\u001f]*$/;

function reject(message: string): Error {
  return createCodedError(`client.reportTimings: ${message}`, 'COMMAND_REJECTED');
}

function onlyKeys(value: Record<string, unknown>, allowed: ReadonlySet<string>, where: string): void {
  for (const key of Object.keys(value)) {
    if (!allowed.has(key)) throw reject(`unknown field '${key}' in ${where}`);
  }
}

function nonNegative(value: unknown, where: string): number {
  if (typeof value !== 'number' || !Number.isFinite(value) || value < 0) {
    throw reject(`${where} must be a number of at least 0`);
  }
  return value;
}

function count(value: unknown, where: string): number {
  const n = nonNegative(value, where);
  if (!Number.isInteger(n)) throw reject(`${where} must be an integer`);
  return n;
}

function record(value: unknown, where: string): Record<string, unknown> {
  if (!isRecord(value)) throw reject(`${where} must be an object`);
  return value;
}

function parseMarks(value: unknown): Partial<Record<ClientLaunchMark, number>> {
  const marks = record(value, 'marks');
  onlyKeys(marks, new Set(LAUNCH_MARKS), 'marks');
  const parsed: Partial<Record<ClientLaunchMark, number>> = {};
  for (const name of LAUNCH_MARKS) {
    if (marks[name] !== undefined) parsed[name] = nonNegative(marks[name], `marks.${name}`);
  }
  return parsed;
}

function parseFrames(value: unknown): ClientFrameSummary {
  const frames = record(value, 'frames');
  onlyKeys(frames, FRAME_KEYS, 'frames');
  const interaction = frames.interaction;
  if (typeof interaction !== 'string' || !INTERACTION_PATTERN.test(interaction)) {
    throw reject('frames.interaction must be a short name of letters, digits and dots');
  }
  return {
    interaction,
    count: count(frames.count, 'frames.count'),
    dropped: count(frames.dropped, 'frames.dropped'),
    worstMs: nonNegative(frames.worstMs, 'frames.worstMs'),
    durationMs: nonNegative(frames.durationMs, 'frames.durationMs')
  };
}

/** Checks a `client.reportTimings` payload; throws `COMMAND_REJECTED` for anything the schema would refuse. */
export function parseClientTimings(payload: unknown): ClientReportTimingsPayload {
  const body = record(payload, 'payload');
  onlyKeys(body, TOP_LEVEL_KEYS, 'payload');

  const displayMode = DISPLAY_MODES.find((mode) => mode === body.displayMode);
  if (!displayMode) throw reject(`displayMode must be one of ${DISPLAY_MODES.join(', ')}`);

  const viewport = record(body.viewport, 'viewport');
  onlyKeys(viewport, VIEWPORT_KEYS, 'viewport');
  const pixelRatio = nonNegative(viewport.pixelRatio, 'viewport.pixelRatio');
  if (pixelRatio === 0) throw reject('viewport.pixelRatio must be above 0');

  const version = body.version;
  if (typeof version !== 'string' || version.length > MAX_VERSION_LENGTH || !VERSION_PATTERN.test(version)) {
    throw reject(`version must be a string of at most ${MAX_VERSION_LENGTH} characters without spaces`);
  }

  const common = {
    displayMode,
    viewport: {
      width: nonNegative(viewport.width, 'viewport.width'),
      height: nonNegative(viewport.height, 'viewport.height'),
      pixelRatio
    },
    version
  };

  if (body.report === 'launch') {
    if (body.frames !== undefined) throw reject('a launch report carries no frames');
    if (body.marks === undefined) throw reject('a launch report needs marks');
    return { report: 'launch', ...common, marks: parseMarks(body.marks) };
  }
  if (body.report === 'frames') {
    if (body.marks !== undefined) throw reject('a frames report carries no marks');
    if (body.frames === undefined) throw reject('a frames report needs frames');
    return { report: 'frames', ...common, frames: parseFrames(body.frames) };
  }
  throw reject("report must be 'launch' or 'frames'");
}

function round(value: number, digits = 0): string {
  return value.toFixed(digits);
}

/** One log line for a checked report, for example `launch client=remote mode=standalone ... firstFrame=2411ms`. */
export function formatClientTimings(report: ClientReportTimingsPayload, isRemote: boolean): string {
  const { width, height, pixelRatio } = report.viewport;
  const parts = [
    report.report,
    `client=${isRemote ? 'remote' : 'local'}`,
    `mode=${report.displayMode}`,
    `viewport=${round(width)}x${round(height)}@${Number(pixelRatio.toFixed(2))}`,
    `version=${report.version || '-'}`
  ];
  if (report.marks) {
    for (const name of LAUNCH_MARKS) {
      const ms = report.marks[name];
      if (ms !== undefined) parts.push(`${name}=${round(ms)}ms`);
    }
  }
  if (report.frames) {
    const f = report.frames;
    parts.push(
      `interaction=${f.interaction}`,
      `frames=${f.count}`,
      `dropped=${f.dropped}`,
      `worst=${round(f.worstMs, 1)}ms`,
      `duration=${round(f.durationMs)}ms`
    );
  }
  return parts.join(' ');
}
