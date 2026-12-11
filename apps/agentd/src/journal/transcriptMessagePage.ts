export const TRANSCRIPT_MESSAGE_PAGE_SIZE = 20;

type Entry = Record<string, unknown>;

function isRecord(value: unknown): value is Entry {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

function entryId(entry: Entry | undefined): string | undefined {
  const id = entry?.id ?? entry?.entryId;
  return typeof id === 'string' ? id : undefined;
}

function isReplyText(message: Entry, blocks: Entry[]): boolean {
  const content = message.content ?? message.text;
  const text = (
    typeof content === 'string'
      ? content
      : blocks
          .filter((block) => block.type === 'text' && typeof block.text === 'string')
          .map((block) => block.text)
          .join('')
  ).trim();
  return (
    text.length > 0 &&
    text !== '(exit 0, no output)' &&
    !text
      .split('\n')
      .map((line) => line.trim())
      .filter(Boolean)
      .every((line) => line.startsWith('warning:') && line.includes('LF will be replaced by CRLF'))
  );
}

/**
 * Each counted message starts a page unit. A reply owns the preceding steps
 * since the latest prompt or reply. Unanswered steps stay with what preceded
 * them, including partial output from a stopped run.
 */
export function transcriptMessagePage(entries: Entry[], limit: number, beforeId?: string) {
  const cursor = beforeId === undefined ? -1 : entries.findIndex((entry) => entryId(entry) === beforeId);
  const endIndex = cursor < 0 ? entries.length : cursor;
  const starts: number[] = [];
  let stepStart = 0;
  let pendingLegacyReply = false;
  const addMessage = (start: number) => starts.push(starts.length === 0 ? 0 : start);

  for (let index = 0; index < endIndex; index++) {
    const entry = entries[index]!;
    const message = isRecord(entry.message) ? entry.message : entry;
    if (message.role === 'user') {
      if (pendingLegacyReply) addMessage(stepStart);
      addMessage(index);
      stepStart = index + 1;
      pendingLegacyReply = false;
    } else if (message.role === 'assistant') {
      const blocks = Array.isArray(message.content) ? message.content.filter(isRecord) : [];
      const hasTools =
        (Array.isArray(message.toolCalls) && message.toolCalls.length > 0) ||
        blocks.some((block) => ['toolCall', 'tool_call', 'tool_use'].includes(String(block.type)));
      const stopReason = message.stopReason;
      if (hasTools || stopReason === 'toolUse' || stopReason === 'aborted' || stopReason === 'error') {
        pendingLegacyReply = false;
      } else if (message.customType !== 'subagent-notification' && isReplyText(message, blocks)) {
        if (typeof stopReason === 'string') {
          addMessage(stepStart);
          stepStart = index + 1;
          pendingLegacyReply = false;
        } else {
          pendingLegacyReply = true;
        }
      }
    }
  }
  if (pendingLegacyReply) addMessage(stepStart);

  const olderMessageCount = Math.max(0, starts.length - limit);
  const startIndex = starts[olderMessageCount] ?? 0;
  return {
    entries: entries.slice(startIndex, endIndex),
    startIndex,
    endIndex,
    hasMore: startIndex > 0,
    olderMessageCount,
    beforeId: startIndex < endIndex ? entryId(entries[startIndex]) : undefined
  };
}
