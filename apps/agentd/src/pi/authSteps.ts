import { isRecord } from '../errors/errors.js';

/** Starts the status key a login reports through; `contextLimitExtension` repeats it, since it cannot import. */
export const AUTH_CHANNEL_PREFIX = 'piframe-auth:';

/** The payload of an `auth.step` event (PCP spec 5.5). */
export type AuthStep =
  | { step: 'signIn'; url: string; instructions?: string }
  | { step: 'deviceCode'; url: string; code: string }
  | { step: 'message' | 'failed'; message: string };

/**
 * Where a running login's steps go. The channel is a random key only that login knows, so another extension cannot
 * make PiFrame open a page.
 */
export interface AuthSink {
  channel: string;
  deliver: (step: AuthStep) => void;
}

const text = (value: unknown): string => (typeof value === 'string' ? value.trim() : '');

/** The step an extension status carries, or null. An address that is not https becomes text, which nothing opens. */
export function parseAuthStep(status: unknown): AuthStep | null {
  if (typeof status !== 'string') return null;
  let raw: unknown;
  try {
    raw = JSON.parse(status);
  } catch {
    return null;
  }
  if (!isRecord(raw)) return null;
  const url = text(raw.url);
  const isHttps = URL.canParse(url) && new URL(url).protocol === 'https:';
  switch (raw.step) {
    case 'signIn': {
      const instructions = text(raw.instructions);
      if (isHttps) return { step: 'signIn', url, ...(instructions ? { instructions } : {}) };
      return message('message', [instructions, url]);
    }
    case 'deviceCode': {
      const code = text(raw.code);
      if (isHttps && code) return { step: 'deviceCode', url, code };
      return message('message', [code, url]);
    }
    case 'message':
    case 'failed':
      return message(raw.step, [text(raw.message)]);
    default:
      return null;
  }
}

function message(step: 'message' | 'failed', lines: string[]): AuthStep | null {
  const joined = lines.filter(Boolean).join('\n');
  return joined ? { step, message: joined } : null;
}
