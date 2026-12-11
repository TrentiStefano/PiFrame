import type { JsonRecord } from '../errors/errors.js';

export function parseSessionTimestamp(value: unknown): number | undefined {
  const timestamp = typeof value === 'number' ? value : typeof value === 'string' ? Date.parse(value) : NaN;
  return Number.isFinite(timestamp) ? timestamp : undefined;
}

export function conversationMessageTimestamp(message: JsonRecord, entryTimestamp?: unknown): number | undefined {
  if (message.role !== 'user' && message.role !== 'assistant') return undefined;
  return parseSessionTimestamp(message.timestamp) ?? parseSessionTimestamp(entryTimestamp);
}
