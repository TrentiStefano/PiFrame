import { ulid } from 'ulid';
import { isKnownPiEvent, type PiEvent, type PiMessage, type PiUsage } from './piCommands.js';
import type { PcpEventType } from '@piframe/pcp-ts';

/** The key a live message carries while its id is provisional: Pi names a message only in its session file. */
export const PROVISIONAL_KEY = 'provisional';

export interface SessionContext {
  sessionId: string;
  /** Pi sends the call id only at start, then identifies fragments by message-local index. */
  /** The call being written at each content index; null for one whose arguments are not streamed. */
  surfaceCalls?: Map<number, string | null>;
  lastUsage?: { inputTokens?: number; outputTokens?: number; totalTokens?: number };
}

function checkUsage(
  rawEvent: { usage?: PiUsage; message?: PiMessage },
  ctx: SessionContext,
  results: Array<{ type: PcpEventType; payload: Record<string, unknown> }>
) {
  const usage = rawEvent.usage || rawEvent.message?.usage;
  if (usage) {
    const inTokens = usage.input ?? usage.inputTokens;
    const outTokens = usage.output ?? usage.outputTokens;
    if (!ctx.lastUsage || ctx.lastUsage.inputTokens !== inTokens || ctx.lastUsage.outputTokens !== outTokens) {
      ctx.lastUsage = { inputTokens: inTokens, outputTokens: outTokens };
      results.push({
        type: 'usage.updated',
        payload: { usage }
      });
    }
  }
}

export function adaptPiEvent(
  rawEvent: PiEvent,
  ctx: SessionContext
): Array<{ type: PcpEventType; payload: Record<string, unknown> }> {
  const results: Array<{ type: PcpEventType; payload: Record<string, unknown> }> = [];

  if (!isKnownPiEvent(rawEvent)) {
    // Unknown event: never drop silently
    results.push({
      type: 'worker.diagnostic',
      payload: {
        level: 'info',
        message: `Unknown Pi event type: ${rawEvent.type}`,
        source: 'supervisor',
        raw: rawEvent
      }
    });
    return results;
  }

  switch (rawEvent.type) {
    case 'agent_start':
      ctx.surfaceCalls?.clear();
      results.push({ type: 'run.started', payload: {} });
      break;

    case 'agent_end': {
      const willRetry = !!rawEvent.willRetry;
      results.push({ type: 'run.ended', payload: { willRetry } });
      checkUsage(rawEvent, ctx, results);
      break;
    }

    case 'agent_settled':
      results.push({ type: 'run.settled', payload: {} });
      break;

    case 'turn_start':
      results.push({ type: 'turn.started', payload: {} });
      break;

    case 'turn_end':
      results.push({ type: 'turn.ended', payload: {} });
      checkUsage(rawEvent, ctx, results);
      break;

    case 'message_start':
      ctx.surfaceCalls?.clear();
      results.push({
        type: 'message.started',
        payload: {
          messageId: rawEvent.message?.id || rawEvent.id || `msg_${ulid()}`,
          role: rawEvent.message?.role || rawEvent.role || 'assistant'
        }
      });
      break;

    case 'message_update': {
      const sub = rawEvent.assistantMessageEvent;
      if (sub) {
        if (sub.type === 'text_delta') {
          results.push({
            type: 'text.delta',
            payload: {
              contentIndex: sub.contentIndex ?? 0,
              delta: sub.delta ?? ''
            }
          });
        } else if (sub.type === 'thinking_delta') {
          results.push({
            type: 'thinking.delta',
            payload: {
              contentIndex: sub.contentIndex ?? 0,
              delta: sub.delta ?? ''
            }
          });
        } else if (sub.type === 'toolcall_start' || sub.type === 'tool_call_start') {
          const contentIndex = sub.contentIndex ?? 0;
          ctx.surfaceCalls?.delete(contentIndex);
          const toolCallId = sub.id ?? sub.toolCallId;
          // A custom visual is shown only complete, so its source never streams.
          const visual = sub.toolName === 'ui_visualize';
          if ((sub.toolName === 'ui_render' || visual) && toolCallId) {
            (ctx.surfaceCalls ??= new Map()).set(contentIndex, visual ? null : toolCallId);
            results.push({ type: 'toolcall.started', payload: { contentIndex, toolCallId, toolName: sub.toolName } });
          }
        } else if (
          (sub.type === 'toolcall_delta' || sub.type === 'tool_call_delta') &&
          ctx.surfaceCalls?.get(sub.contentIndex ?? 0) !== null
        ) {
          results.push({
            type: 'toolcall.argsDelta',
            payload: {
              contentIndex: sub.contentIndex ?? 0,
              toolCallId: sub.toolCallId ?? ctx.surfaceCalls?.get(sub.contentIndex ?? 0),
              delta: sub.delta ?? ''
            }
          });
        }
      }

      // Check usage update
      checkUsage(rawEvent, ctx, results);
      break;
    }

    case 'message_end':
      ctx.surfaceCalls?.clear();
      checkUsage(rawEvent, ctx, results);
      results.push({
        type: 'message.completed',
        payload: {
          // Pi names a message only in its session file: until the daemon reads that id (message.identified),
          // the message travels under a provisional one.
          message: rawEvent.message
            ? rawEvent.message.id
              ? rawEvent.message
              : {
                  ...rawEvent.message,
                  id: `msg_${rawEvent.message.timestamp ?? ulid()}`,
                  [PROVISIONAL_KEY]: true
                }
            : undefined
        }
      });
      break;

    case 'tool_execution_start':
      results.push({
        type: 'tool.started',
        payload: {
          toolCallId: rawEvent.toolCallId,
          toolName: rawEvent.toolName,
          args: rawEvent.args
        }
      });
      break;

    case 'tool_execution_update':
      results.push({
        type: 'tool.progress',
        payload: {
          toolCallId: rawEvent.toolCallId,
          toolName: rawEvent.toolName,
          partialResult: rawEvent.partialResult
        }
      });
      break;

    case 'tool_execution_end':
      results.push({
        type: 'tool.completed',
        payload: {
          toolCallId: rawEvent.toolCallId,
          toolName: rawEvent.toolName,
          result: rawEvent.result,
          isError: !!rawEvent.isError,
          durationMs: rawEvent.durationMs
        }
      });
      break;

    case 'queue_update':
      results.push({
        type: 'queue.changed',
        payload: {
          steering: rawEvent.steering || [],
          followUp: rawEvent.followUp || []
        }
      });
      break;

    case 'compaction_start':
      results.push({
        type: 'compaction.started',
        payload: { reason: rawEvent.reason }
      });
      break;

    case 'compaction_end':
      results.push({
        type: 'compaction.ended',
        payload: {
          result: rawEvent.result,
          aborted: !!rawEvent.aborted,
          willRetry: !!rawEvent.willRetry,
          errorMessage: rawEvent.errorMessage
        }
      });
      break;

    case 'auto_retry_start':
      results.push({
        type: 'retry.started',
        payload: {
          attempt: rawEvent.attempt,
          maxAttempts: rawEvent.maxAttempts,
          delayMs: rawEvent.delayMs,
          errorMessage: rawEvent.errorMessage
        }
      });
      break;

    case 'auto_retry_end':
      results.push({
        type: 'retry.ended',
        payload: {
          success: !!rawEvent.success,
          attempt: rawEvent.attempt,
          finalError: rawEvent.finalError
        }
      });
      break;

    case 'bash_execution_update':
      results.push({
        type: 'bash.output',
        payload: {
          commandId: rawEvent.id,
          delta: rawEvent.delta
        }
      });
      break;

    case 'extension_ui_request': {
      const method = rawEvent.method;
      if (method === 'notify') {
        results.push({
          type: 'ui.notify',
          payload: { level: rawEvent.notifyType ?? rawEvent.level ?? 'info', message: rawEvent.message ?? '' }
        });
      } else if (method === 'setStatus') {
        results.push({
          type: 'ui.status',
          payload: { statusKey: rawEvent.statusKey, statusText: rawEvent.statusText }
        });
      } else if (method === 'setWidget') {
        results.push({
          type: 'ui.widget',
          payload: {
            widgetKey: rawEvent.widgetKey,
            lines: rawEvent.widgetLines ?? rawEvent.lines,
            placement: rawEvent.widgetPlacement ?? rawEvent.placement
          }
        });
      } else if (method === 'set_editor_text') {
        results.push({
          type: 'ui.editorText',
          payload: { text: rawEvent.text ?? '' }
        });
      } else if (method === 'setTitle') {
        results.push({
          type: 'ui.title',
          payload: { title: rawEvent.title ?? '' }
        });
      } else {
        // Dialog requests requiring response
        const title = String(rawEvent.title ?? '');
        const localAuthRequest = title.startsWith('piframe-local:');
        const secretInput =
          rawEvent.method === 'input' && String(rawEvent.placeholder ?? '').startsWith('piframe-secret:');
        results.push({
          type: 'ui.request',
          payload: {
            requestId: rawEvent.requestId || rawEvent.id || `ui_${ulid()}`,
            method: rawEvent.method,
            title: localAuthRequest ? title.slice('piframe-local:'.length) : title,
            message: rawEvent.message,
            options: rawEvent.options,
            placeholder: rawEvent.placeholder,
            prefill: rawEvent.prefill,
            localOnly: localAuthRequest || secretInput,
            timeoutMs: rawEvent.timeout ?? rawEvent.timeoutMs,
            dialog: true,
            claimedBy: null
          }
        });
      }
      break;
    }

    case 'extension_error':
      results.push({
        type: 'extension.error',
        payload: {
          extensionPath: rawEvent.extensionPath,
          event: rawEvent.event,
          error: rawEvent.error
        }
      });
      break;

    case 'worker.diagnostic':
      results.push({
        type: 'worker.diagnostic',
        payload: {
          level: rawEvent.level || 'info',
          message: rawEvent.message || '',
          source: rawEvent.source || 'supervisor'
        }
      });
      break;
  }

  return results;
}
