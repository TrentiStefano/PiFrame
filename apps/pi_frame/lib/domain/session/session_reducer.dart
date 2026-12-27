import 'package:pi_frame_protocol/pi_frame_protocol.dart';

import 'agent_status.dart';
import 'attachment_model.dart';
import 'generated_surface.dart';
import 'surface_edit.dart';
import 'session_state.dart';

// Providers can reuse a call ID in a later answer. A result belongs to the
// current prompt, even if an earlier entry contains the same ID.
int _turnStart(List<SessionEntry> entries) => entries.lastIndexWhere((entry) => entry.role == 'user') + 1;

List<SessionEntry> _updateTurn(List<SessionEntry> entries, SessionEntry Function(SessionEntry) update) {
  final start = _turnStart(entries);
  return [...entries.take(start), ...entries.skip(start).map(update)];
}

Set<String> _recordedIds(List<SessionEntry> entries) => {
  for (final entry in entries.skip(_turnStart(entries)))
    for (final tool in entry.toolCalls)
      if (tool.toolCallId.isNotEmpty) tool.toolCallId,
};

List<SessionEntry> _mergeRecordedTools(
  List<SessionEntry> entries,
  Map<String, ToolExecutionState> activeTools, {
  int? settledAt,
}) {
  return _updateTurn(entries, (entry) {
    if (!entry.toolCalls.any((tool) => tool.toolCallId.isNotEmpty && activeTools.containsKey(tool.toolCallId))) {
      return entry;
    }
    return entry.copyWith(
      toolCalls: entry.toolCalls.map((tool) {
        final active = tool.toolCallId.isEmpty ? null : activeTools[tool.toolCallId];
        if (active == null) return tool;
        return tool.copyWith(
          args: active.surfaceRevision == null ? null : active.args,
          surfaceRevision: active.surfaceRevision,
          output: active.output.isEmpty ? tool.output : active.output,
          isRunning: settledAt == null && active.isRunning,
          isError: active.isError || tool.isError,
          durationMs:
              (settledAt != null && active.isRunning ? active.elapsedMsAt(settledAt) : active.durationMs) ??
              tool.durationMs,
          startedAt: active.startedAt,
        );
      }).toList(),
    );
  });
}

SessionState reduceSessionState(SessionState current, PcpEvent event) {
  // Deduplicate on sequence number if assigned
  if (event.seq > 0 && event.seq <= current.lastAppliedSeq) {
    return current;
  }

  final nextSeq = event.seq > current.lastAppliedSeq ? event.seq : current.lastAppliedSeq;

  // Only live argument streams own a preview. The recorded message and tool
  // lifecycle take over even if a provider never sends a toolcall end event.
  final pending = current.pendingSurfaces;
  if (pending.isNotEmpty) {
    switch (event) {
      case RunStartedEvent() ||
          RunEndedEvent() ||
          RunSettledEvent() ||
          TurnEndedEvent() ||
          RetryStartedEvent() ||
          WorkerCrashedEvent() ||
          MessageCompletedEvent():
        current = current.copyWith(pendingSurfaces: const {});
      case ToolStartedEvent(:final toolCallId) || ToolCompletedEvent(:final toolCallId):
        if (pending.containsKey(toolCallId)) {
          current = current.copyWith(pendingSurfaces: {...pending}..remove(toolCallId));
        }
      default:
        break;
    }
  }

  switch (event) {
    case ToolCallStartedEvent(:final toolName, :final toolCallId):
      if ((toolName != 'ui_render' && toolName != 'ui_visualize') ||
          toolCallId.isEmpty ||
          pending.containsKey(toolCallId)) {
        return current;
      }
      return current.copyWith(pendingSurfaces: {...pending, toolCallId: ''}, lastAppliedSeq: nextSeq);
    case ToolCallArgsDeltaEvent(:final delta):
      final id = event.payload['toolCallId'];
      if (id is! String || !pending.containsKey(id) || delta.isEmpty) return current;
      // Bound the transient copy even for a tool call that will fail validation.
      const maxPreviewUnits = 2 * 1024 * 1024;
      final previous = pending[id]!;
      final next = {...pending};
      if (previous.length + delta.length > maxPreviewUnits) {
        next.remove(id);
      } else {
        next[id] = previous + delta;
      }
      return current.copyWith(pendingSurfaces: next, lastAppliedSeq: nextSeq);
    case SessionStatusEvent(:final status):
      final normalizedStatus = status.toLowerCase();
      final AgentStatus newStatus;
      switch (normalizedStatus) {
        case 'working':
          newStatus = AgentStatus.working;
          break;
        case 'retrying':
          newStatus = AgentStatus.retrying;
          break;
        case 'compacting':
          newStatus = AgentStatus.compacting;
          break;
        case 'awaiting_user':
          newStatus = AgentStatus.awaitingUser;
          break;
        case 'worker_error':
        case 'error':
          newStatus = AgentStatus.workerError;
          break;
        case 'settled':
        case 'idle':
        default:
          newStatus = AgentStatus.settled;
          break;
      }

      if (newStatus == AgentStatus.settled) {
        final updatedTools = current.activeToolCalls.map(
          (k, v) => MapEntry(k, v.isRunning ? v.copyWith(isRunning: false, durationMs: v.elapsedMsAt(event.ts)) : v),
        );
        return current.copyWith(
          agentStatus: AgentStatus.settled,
          pendingSurfaces: const {},
          clearRunStartedAt: true,
          activeToolCalls: updatedTools,
          streamingTextBlocks: const {},
          streamingThinkingBlocks: const {},
          lastAppliedSeq: nextSeq,
        );
      }

      return current.copyWith(
        agentStatus: newStatus,
        pendingSurfaces: newStatus == AgentStatus.workerError ? const {} : pending,
        lastAppliedSeq: nextSeq,
      );

    case SurfaceEditedEvent():
      final saved = SurfaceEditRef.fromJson(event.payload);
      if (saved == null || current.surfaceEdits.any((edit) => edit.toolCallId == saved.toolCallId)) return current;
      return current.copyWith(surfaceEdits: [...current.surfaceEdits, saved], lastAppliedSeq: nextSeq);

    case RunStartedEvent():
      return current.copyWith(
        toolOutputs: const {},
        agentStatus: AgentStatus.working,
        runStartedAt: (event.payload['startedAt'] as num?)?.toInt() ?? event.ts,
        lastAppliedSeq: nextSeq,
      );

    case RunEndedEvent(:final willRetry):
      return current.copyWith(
        agentStatus: willRetry
            ? AgentStatus.retrying
            : (current.activeToolCalls.values.any((t) => t.isRunning) ||
                      current.streamingTextBlocks.isNotEmpty ||
                      current.streamingThinkingBlocks.isNotEmpty
                  ? current.agentStatus
                  : AgentStatus.settled),
        lastAppliedSeq: nextSeq,
      );

    case TurnEndedEvent():
      return current.copyWith(streamingTextBlocks: const {}, lastAppliedSeq: nextSeq);

    case MessageIdentifiedEvent(:final provisionalId, :final entryId):
      final identified = identifyEntry(current.entries, provisionalId, entryId);
      return identified == null
          ? current.copyWith(lastAppliedSeq: nextSeq)
          : current.copyWith(entries: identified, lastAppliedSeq: nextSeq);

    case RunSettledEvent():
      var updatedEntries = _mergeRecordedTools(current.entries, current.activeToolCalls, settledAt: event.ts);
      final recordedIds = _recordedIds(updatedEntries);
      final unrecordedTools = current.activeToolCalls.values.where((tool) => !recordedIds.contains(tool.toolCallId));
      final liveThinking = current.currentStreamingThinking.trim();
      final liveText = current.currentStreamingText.trim();
      if (unrecordedTools.isNotEmpty ||
          liveThinking.isNotEmpty ||
          (liveText.isNotEmpty && !isInternalOrJunkMessageText(current.currentStreamingText))) {
        if (updatedEntries.isNotEmpty && updatedEntries.last.role == 'assistant') {
          final last = updatedEntries.last;
          final mergedTools = List<ToolExecutionState>.from(last.toolCalls);
          for (final t in unrecordedTools) {
            final completedT = t.isRunning ? t.copyWith(isRunning: false, durationMs: t.elapsedMsAt(event.ts)) : t;
            final index = mergedTools.indexWhere((e) => e.toolCallId == t.toolCallId);
            if (index < 0) {
              mergedTools.add(completedT);
            } else {
              mergedTools[index] = completedT;
            }
          }
          final newThinking = liveThinking.isNotEmpty ? liveThinking : null;
          final lastThinking = last.thinking?.trim();
          final combinedThinking = lastThinking != null && newThinking != null && lastThinking != newThinking
              ? '$lastThinking\n\n$newThinking'
              : (lastThinking ?? newThinking);
          final updatedLast = SessionEntry(
            id: last.id,
            role: last.role,
            text: last.text.isNotEmpty ? last.text : current.currentStreamingText,
            thinking: combinedThinking,
            toolCalls: mergedTools,
            timestamp: last.timestamp,
            metadata: last.metadata,
          );
          updatedEntries = List<SessionEntry>.from(updatedEntries)..[updatedEntries.length - 1] = updatedLast;
        } else {
          updatedEntries = List<SessionEntry>.from(updatedEntries)
            ..add(
              SessionEntry(
                id: 'msg_${DateTime.now().millisecondsSinceEpoch}',
                role: 'assistant',
                text: current.currentStreamingText,
                thinking: liveThinking.isNotEmpty ? liveThinking : null,
                toolCalls: unrecordedTools
                    .map((t) => t.isRunning ? t.copyWith(isRunning: false, durationMs: t.elapsedMsAt(event.ts)) : t)
                    .toList(),
                timestamp: DateTime.now().millisecondsSinceEpoch,
                metadata: {if (current.currentModel != null) 'model': current.currentModel},
              ),
            );
        }
      }
      return current.copyWith(
        agentStatus: AgentStatus.settled,
        clearRunStartedAt: true,
        entries: updatedEntries,
        streamingTextBlocks: const {},
        streamingThinkingBlocks: const {},
        activeToolCalls: const {},
        lastAppliedSeq: nextSeq,
      );

    case TextDeltaEvent(:final contentIndex, :final delta):
      final updated = Map<int, String>.from(current.streamingTextBlocks);
      updated[contentIndex] = (updated[contentIndex] ?? '') + delta;
      return current.copyWith(agentStatus: AgentStatus.working, streamingTextBlocks: updated, lastAppliedSeq: nextSeq);

    case ThinkingDeltaEvent(:final contentIndex, :final delta):
      final updated = Map<int, String>.from(current.streamingThinkingBlocks);
      updated[contentIndex] = (updated[contentIndex] ?? '') + delta;
      return current.copyWith(
        agentStatus: AgentStatus.working,
        streamingThinkingBlocks: updated,
        lastAppliedSeq: nextSeq,
      );

    case MessageCompletedEvent(:final message):
      final msg = message ?? {};
      final role = (msg['role'] as String?) ?? 'assistant';
      if (role == 'system' || role == 'toolResult' || role == 'tool') {
        if (role == 'toolResult' || role == 'tool') {
          final toolCallId = (msg['toolCallId'] ?? msg['tool_call_id'] ?? msg['id'])?.toString();
          String? output = msg['result']?.toString() ?? msg['output']?.toString();
          if (output == null) {
            if (msg['content'] is String) {
              output = msg['content'] as String;
            } else if (msg['content'] is List) {
              output = (msg['content'] as List)
                  .whereType<Map<String, dynamic>>()
                  .where((b) => b['type'] == 'text')
                  .map((b) => b['text']?.toString() ?? '')
                  .join();
            }
          }
          final isError = msg['isError'] == true;
          final resolvedOutput = output ?? '';
          if (toolCallId != null) {
            final nextOutputs = Map<String, String>.from(current.toolOutputs);
            nextOutputs[toolCallId] = resolvedOutput;
            final updatedTools = Map<String, ToolExecutionState>.from(current.activeToolCalls);
            if (updatedTools.containsKey(toolCallId)) {
              final existing = updatedTools[toolCallId]!;
              updatedTools[toolCallId] = existing.copyWith(
                output: resolvedOutput.isNotEmpty ? resolvedOutput : existing.output,
                isRunning: false,
                isError: isError || existing.isError,
                durationMs: existing.elapsedMsAt(event.ts),
              );
            }
            final updatedEntries = _updateTurn(current.entries, (entry) {
              if (entry.toolCalls.any((t) => t.toolCallId == toolCallId)) {
                final updatedToolCalls = entry.toolCalls.map((t) {
                  if (t.toolCallId == toolCallId) {
                    return t.copyWith(
                      output: resolvedOutput.isNotEmpty ? resolvedOutput : t.output,
                      isRunning: false,
                      isError: isError || t.isError,
                      durationMs: updatedTools[toolCallId]?.durationMs ?? t.elapsedMsAt(event.ts),
                      startedAt: updatedTools[toolCallId]?.startedAt,
                    );
                  }
                  return t;
                }).toList();
                return entry.copyWith(toolCalls: updatedToolCalls);
              }
              return entry;
            });

            return current.copyWith(
              activeToolCalls: updatedTools,
              toolOutputs: nextOutputs,
              entries: updatedEntries,
              lastAppliedSeq: nextSeq,
            );
          }
        }
        return current.copyWith(lastAppliedSeq: nextSeq);
      }

      if (role == 'bashExecution') {
        final command = (msg['command'] ?? msg['cmd'])?.toString() ?? '!bash';
        final output = (msg['output'] ?? msg['result'] ?? '')?.toString() ?? '';
        final exitCode = msg['exitCode'] is num ? (msg['exitCode'] as num).toInt() : null;
        final cancelled = msg['cancelled'] == true;
        final truncated = msg['truncated'] == true;
        final entry = SessionEntry(
          id: (msg['id'] ?? 'bash_${current.entries.length}').toString(),
          role: 'bashExecution',
          text: output,
          timestamp: (msg['timestamp'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch,
          metadata: {'command': command, 'exitCode': exitCode, 'cancelled': cancelled, 'truncated': truncated},
        );
        return current.copyWith(
          entries: [...current.entries, entry],
          streamingTextBlocks: const {},
          streamingThinkingBlocks: const {},
          lastAppliedSeq: nextSeq,
        );
      }

      if (role == 'branchSummary') {
        final summary = (msg['summary'] ?? msg['text'])?.toString() ?? '';
        final fromId = (msg['fromId'] ?? msg['from_id'])?.toString() ?? '';
        final entry = SessionEntry(
          id: (msg['id'] ?? 'branch_${current.entries.length}').toString(),
          role: 'branchSummary',
          text: summary,
          timestamp: (msg['timestamp'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch,
          metadata: {'fromId': fromId},
        );
        return current.copyWith(
          entries: [...current.entries, entry],
          streamingTextBlocks: const {},
          streamingThinkingBlocks: const {},
          lastAppliedSeq: nextSeq,
        );
      }

      if (role == 'compactionSummary') {
        final summary = (msg['summary'] ?? msg['text'])?.toString() ?? '';
        final tokensBefore = ((msg['tokensBefore'] ?? msg['tokens_before']) as num?)?.toInt();
        final entry = SessionEntry(
          id: (msg['id'] ?? 'compact_${current.entries.length}').toString(),
          role: 'compactionSummary',
          text: summary,
          timestamp: (msg['timestamp'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch,
          metadata: {'tokensBefore': tokensBefore},
        );
        return current.copyWith(
          entries: [...current.entries, entry],
          streamingTextBlocks: const {},
          streamingThinkingBlocks: const {},
          lastAppliedSeq: nextSeq,
        );
      }

      if (role == 'custom') {
        final customType = (msg['customType'] ?? msg['custom_type'] ?? 'custom')?.toString() ?? 'custom';
        final display = msg['display'] != false;
        String text = '';
        if (msg['content'] is String) {
          text = msg['content'] as String;
        } else if (msg['content'] is List) {
          text = (msg['content'] as List)
              .whereType<Map<String, dynamic>>()
              .where((b) => b['type'] == 'text')
              .map((b) => b['text']?.toString() ?? '')
              .join();
        }
        final entry = SessionEntry(
          id: (msg['id'] ?? 'custom_${current.entries.length}').toString(),
          role: 'custom',
          text: text,
          timestamp: (msg['timestamp'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch,
          metadata: {'customType': customType, 'display': display, 'details': msg['details']},
        );
        return current.copyWith(
          entries: [...current.entries, entry],
          streamingTextBlocks: const {},
          streamingThinkingBlocks: const {},
          lastAppliedSeq: nextSeq,
        );
      }

      // Extract text content if message contains content blocks
      String text = '';
      if (msg['content'] is String) {
        text = msg['content'] as String;
      } else if (msg['content'] is List) {
        for (final block in (msg['content'] as List)) {
          if (block is Map && block['type'] == 'text') {
            text += (block['text'] as String?) ?? '';
          }
        }
      }
      if (text.isEmpty && current.currentStreamingText.isNotEmpty) {
        text = current.currentStreamingText;
      }

      // If content has image blocks, convert to ChatAttachment:
      if (msg['content'] is List) {
        final attachments = <ChatAttachment>[];
        for (final block in (msg['content'] as List).whereType<Map<String, dynamic>>()) {
          if (block['type'] == 'image') {
            final data = block['data']?.toString() ?? '';
            final mimeType = block['mimeType']?.toString() ?? 'image/png';
            if (data.isNotEmpty) {
              attachments.add(
                ChatAttachment(
                  id: 'att_${attachments.length}',
                  name: 'image_${attachments.length + 1}.${mimeType.split('/').last}',
                  type: AttachmentType.image,
                  pathOrUrl: 'data:$mimeType;base64,$data',
                ),
              );
            }
          }
        }
        if (attachments.isNotEmpty && !text.contains('<!--pi-attachments:')) {
          text = '$text\n${encodeAttachmentsTag(attachments)}'.trim();
        }
      }

      // Extract thinking from streaming blocks or message content blocks
      String? thinking = current.currentStreamingThinking.trim().isNotEmpty
          ? current.currentStreamingThinking.trim()
          : (msg['thinking']?.toString().trim().isNotEmpty == true ? msg['thinking'].toString().trim() : null);
      if (thinking == null && msg['content'] is List) {
        final tb = (msg['content'] as List)
            .whereType<Map<String, dynamic>>()
            .where((b) => b['type'] == 'thinking' || b['type'] == 'thought')
            .map((b) => (b['thinking'] ?? b['thought'] ?? b['text'])?.toString() ?? '')
            .join()
            .trim();
        if (tb.isNotEmpty) thinking = tb;
      }

      // Already recorded calls stay on their original assistant entry.
      final recordedIds = _recordedIds(current.entries);
      final Map<String, ToolExecutionState> turnTools = {
        for (final tool in current.activeToolCalls.values)
          if (!recordedIds.contains(tool.toolCallId)) tool.toolCallId: tool,
      };
      if (msg['content'] is List) {
        for (final b in (msg['content'] as List).whereType<Map<String, dynamic>>()) {
          if (b['type'] == 'toolCall' || b['type'] == 'tool_call' || b['type'] == 'tool_use') {
            final callId = (b['id'] ?? b['toolCallId'])?.toString() ?? 'tc_${turnTools.length}';
            final name = (b['name'] ?? b['toolName'])?.toString() ?? '';
            final args = Map<String, dynamic>.from((b['arguments'] ?? b['args'] ?? b['input']) as Map? ?? {});
            if (!turnTools.containsKey(callId)) {
              turnTools[callId] = ToolExecutionState(
                toolCallId: callId,
                toolName: name,
                args: args,
                output: current.toolOutputs[callId] ?? '',
                isRunning: false,
                surfaceRevision: (b['surfaceRevision'] as num?)?.toInt(),
              );
            }
          }
        }
      }
      if (msg['toolCalls'] is List) {
        for (final b in (msg['toolCalls'] as List).whereType<Map<String, dynamic>>()) {
          final callId = (b['id'] ?? b['toolCallId'])?.toString() ?? 'tc_${turnTools.length}';
          final name = (b['name'] ?? b['toolName'])?.toString() ?? '';
          final args = Map<String, dynamic>.from((b['arguments'] ?? b['args'] ?? b['input']) as Map? ?? {});
          if (!turnTools.containsKey(callId)) {
            turnTools[callId] = ToolExecutionState(
              toolCallId: callId,
              toolName: name,
              args: args,
              output: b['output']?.toString() ?? current.toolOutputs[callId] ?? '',
              isRunning: b['isRunning'] == true,
              isError: b['isError'] == true,
            );
          }
        }
      }

      if (isInternalOrJunkMessageText(text)) {
        return current.copyWith(streamingTextBlocks: const {}, lastAppliedSeq: nextSeq);
      }

      if (text.trim().isEmpty && (thinking == null || thinking.trim().isEmpty) && turnTools.isEmpty) {
        // An empty assistant message can still carry how the turn ended
        // (e.g. a provider error). Keep that on the previous assistant entry.
        final terminal = role == 'assistant' ? terminalStopMetadata(msg) : null;
        final stopped = terminal == null ? null : applyTerminalStop(current.entries, terminal);
        if (stopped != null) {
          return current.copyWith(entries: stopped, streamingTextBlocks: const {}, lastAppliedSeq: nextSeq);
        }
        return current.copyWith(streamingTextBlocks: const {}, lastAppliedSeq: nextSeq);
      }

      final id = (msg['id'] as String?) ?? 'msg_${DateTime.now().millisecondsSinceEpoch}';

      final entryModel = msg['model'] ?? msg['modelId'] ?? current.currentModel;
      final entryUsage = msg['usage'];
      final entry = SessionEntry(
        id: id,
        role: role,
        text: role == 'user' ? userMessageDisplayText(text) : text,
        thinking: thinking,
        toolCalls: turnTools.values.toList(),
        timestamp: (msg['timestamp'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch,
        metadata: {
          'model': ?entryModel,
          'usage': ?entryUsage,
          'stopReason': ?msg['stopReason']?.toString(),
          if (msg[provisionalIdKey] == true) provisionalIdKey: true,
        },
      );

      final isTaskNotif = text.contains('<task-notification>');
      if (isTaskNotif) {
        final nextEntries = List<SessionEntry>.from(current.entries)..add(entry);
        return current.copyWith(entries: nextEntries, lastAppliedSeq: nextSeq);
      }

      final nextEntries = _mergeRecordedTools(current.entries, current.activeToolCalls);
      if (role == 'user') {
        final optimisticIndex = nextEntries.lastIndexWhere(
          (existing) =>
              existing.role == 'user' &&
              existing.id.startsWith(optimisticPromptIdPrefix) &&
              existing.text == entry.text,
        );
        if (optimisticIndex >= 0) {
          final existing = nextEntries[optimisticIndex];
          final optimisticId = (existing.metadata?['optimisticId'] as String?) ?? existing.id;
          final mergedMetadata = <String, dynamic>{
            ...?existing.metadata,
            ...?entry.metadata,
            'optimisticId': optimisticId,
          };
          nextEntries[optimisticIndex] = entry.copyWith(metadata: mergedMetadata);
          return current.copyWith(
            entries: nextEntries,
            streamingTextBlocks: const {},
            streamingThinkingBlocks: const {},
            activeToolCalls: const {},
            lastAppliedSeq: nextSeq,
          );
        }
      }

      if (role == 'assistant' &&
          nextEntries.isNotEmpty &&
          nextEntries.last.role == 'assistant' &&
          nextEntries.last.text.isEmpty &&
          text.isNotEmpty) {
        final prev = nextEntries.removeLast();
        nextEntries.add(mergeTextIntoTextlessAssistant(prev, entry));
      } else {
        nextEntries.add(entry);
      }

      return current.copyWith(
        entries: nextEntries,
        streamingTextBlocks: const {},
        streamingThinkingBlocks: const {},
        activeToolCalls: const {},
        lastAppliedSeq: nextSeq,
      );

    case ToolStartedEvent(:final toolCallId, :final toolName, :final args):
      final nextActive = Map<String, ToolExecutionState>.from(current.activeToolCalls);
      nextActive[toolCallId] = ToolExecutionState(
        toolCallId: toolCallId,
        toolName: toolName,
        args: args,
        isRunning: true,
        startedAt:
            current.activeToolCalls[toolCallId]?.startedAt ?? (event.payload['startedAt'] as num?)?.toInt() ?? event.ts,
      );
      return current.copyWith(activeToolCalls: nextActive, lastAppliedSeq: nextSeq);

    case ToolProgressEvent(:final toolCallId, :final toolName, :final partialResult):
      // Cumulative replacement rule: partialResult is NOT a delta
      final outputStr = partialResult?.toString() ?? '';
      final nextOutputs = Map<String, String>.from(current.toolOutputs);
      nextOutputs[toolCallId] = outputStr;

      final nextActive = Map<String, ToolExecutionState>.from(current.activeToolCalls);
      final existing = nextActive[toolCallId];
      if (existing != null) {
        nextActive[toolCallId] = existing.copyWith(output: outputStr);
      } else {
        nextActive[toolCallId] = ToolExecutionState(
          toolCallId: toolCallId,
          toolName: toolName,
          output: outputStr,
          isRunning: true,
        );
      }

      return current.copyWith(activeToolCalls: nextActive, toolOutputs: nextOutputs, lastAppliedSeq: nextSeq);

    case ToolCompletedEvent(:final toolCallId, :final toolName, :final result, :final isError, :final durationMs):
      final outputStr = result?.toString() ?? '';
      final nextOutputs = Map<String, String>.from(current.toolOutputs);
      nextOutputs[toolCallId] = outputStr;

      final nextActive = Map<String, ToolExecutionState>.from(current.activeToolCalls);
      final existing = nextActive[toolCallId];
      final resolvedDuration = durationMs ?? existing?.elapsedMsAt(event.ts);
      // A surface result carries the complete definition it published, which an update's
      // arguments do not.
      final published = !isError && GeneratedSurface.isSurfaceTool(toolName) && result is Map
          ? result['details']
          : null;
      final (definition, revision) = switch (published) {
        {'definition': Map<String, dynamic> definition, 'revision': int revision} => (definition, revision),
        _ => (null, null),
      };
      if (existing != null) {
        nextActive[toolCallId] = existing.copyWith(
          args: definition,
          surfaceRevision: revision,
          output: outputStr.isNotEmpty ? outputStr : existing.output,
          isRunning: false,
          isError: isError,
          durationMs: resolvedDuration,
        );
      } else {
        nextActive[toolCallId] = ToolExecutionState(
          toolCallId: toolCallId,
          toolName: toolName,
          args: definition ?? const {},
          output: outputStr,
          isRunning: false,
          isError: isError,
          durationMs: durationMs,
          surfaceRevision: revision,
        );
      }

      final updatedEntries = _updateTurn(current.entries, (entry) {
        if (entry.toolCalls.any((t) => t.toolCallId == toolCallId)) {
          final updatedToolCalls = entry.toolCalls.map((t) {
            if (t.toolCallId == toolCallId) {
              return t.copyWith(
                args: definition,
                surfaceRevision: revision,
                output: outputStr.isNotEmpty ? outputStr : t.output,
                isRunning: false,
                isError: isError || t.isError,
                durationMs: resolvedDuration ?? t.durationMs,
                startedAt: existing?.startedAt,
              );
            }
            return t;
          }).toList();
          return entry.copyWith(toolCalls: updatedToolCalls);
        }
        return entry;
      });

      return current.copyWith(
        activeToolCalls: nextActive,
        toolOutputs: nextOutputs,
        entries: updatedEntries,
        lastAppliedSeq: nextSeq,
      );

    case QueueChangedEvent(:final steering, :final followUp):
      return current.copyWith(
        steeringQueue: List<String>.from(steering),
        followUpQueue: List<String>.from(followUp),
        lastAppliedSeq: nextSeq,
      );

    case UsageUpdatedEvent(:final usage):
      final nextStats = Map<String, dynamic>.from(current.sessionStats ?? const {});
      if (usage.containsKey('cost')) {
        final c = usage['cost'];
        final num? rawCost = c is Map ? (c['total'] as num? ?? c['amount'] as num?) : (c is num ? c : null);
        if (rawCost != null) {
          final existingCost = (nextStats['cost'] as num?)?.toDouble() ?? 0.0;
          if (rawCost > existingCost) {
            nextStats['cost'] = rawCost;
          }
        }
      }
      if (usage.containsKey('totalTokens')) {
        final currentTotal = ((nextStats['tokens'] as Map?)?['total'] as num?)?.toInt() ?? 0;
        final newTotal = (usage['totalTokens'] as num?)?.toInt() ?? 0;
        if (newTotal >= currentTotal) {
          nextStats['tokens'] = {
            'total': newTotal,
            'input': usage['input'] ?? usage['inputTokens'] ?? 0,
            'output': usage['output'] ?? usage['outputTokens'] ?? 0,
          };
        }
      }
      if (usage.containsKey('byModel')) {
        nextStats['byModel'] = usage['byModel'];
        nextStats['models'] = usage['byModel'];
      } else if (usage.containsKey('models')) {
        nextStats['models'] = usage['models'];
        nextStats['byModel'] = usage['models'];
      }
      return current.copyWith(
        usage: usage,
        sessionStats: nextStats.isNotEmpty ? nextStats : current.sessionStats,
        lastAppliedSeq: nextSeq,
      );

    case UiStatusEvent(:final statusKey, :final statusText):
      final statuses = Map<String, String>.from(current.extensionStatuses);
      if (statusText == null || statusText.isEmpty) {
        statuses.remove(statusKey);
      } else {
        statuses[statusKey] = statusText;
      }
      return current.copyWith(extensionStatuses: statuses, lastAppliedSeq: nextSeq);

    case CompactionStartedEvent():
      return current.copyWith(agentStatus: AgentStatus.compacting, lastAppliedSeq: nextSeq);

    case CompactionEndedEvent():
      return current.copyWith(
        agentStatus: current.isStreaming ? AgentStatus.working : AgentStatus.settled,
        lastAppliedSeq: nextSeq,
      );

    case RetryStartedEvent():
      // The error stop before a retry marked the user message as failed. Pi is still working on it, so the
      // message is failed only if the retries end in failure (retry.ended below).
      final userIndex = current.entries.lastIndexWhere((entry) => entry.role == 'user');
      final userEntry = userIndex < 0 ? null : current.entries[userIndex];
      if (userEntry == null || userEntry.metadata?['sendError'] == null) {
        return current.copyWith(agentStatus: AgentStatus.retrying, lastAppliedSeq: nextSeq);
      }
      final entries = List<SessionEntry>.from(current.entries)
        ..[userIndex] = userEntry.copyWith(metadata: {...?userEntry.metadata}..remove('sendError'));
      return current.copyWith(entries: entries, agentStatus: AgentStatus.retrying, lastAppliedSeq: nextSeq);

    case RetryEndedEvent(:final success):
      final errorMessage = event.payload['finalError']?.toString();
      final userIndex = current.entries.lastIndexWhere((entry) => entry.role == 'user');
      if (success || errorMessage == null || errorMessage.isEmpty || userIndex < 0) {
        return current.copyWith(lastAppliedSeq: nextSeq);
      }
      final entries = List<SessionEntry>.from(current.entries);
      final userEntry = entries[userIndex];
      entries[userIndex] = SessionEntry(
        id: userEntry.id,
        role: userEntry.role,
        text: userEntry.text,
        thinking: userEntry.thinking,
        toolCalls: userEntry.toolCalls,
        timestamp: userEntry.timestamp,
        metadata: {...?userEntry.metadata, 'sendError': errorMessage},
      );
      return current.copyWith(entries: entries, lastAppliedSeq: nextSeq);

    case UiRequestEvent(:final requestId, :final method, :final title, :final message, :final dialog):
      final nextRequests = List<Map<String, dynamic>>.from(current.pendingUiRequests);
      nextRequests.add({
        'requestId': requestId,
        'method': method,
        'title': title,
        'message': message,
        'dialog': dialog,
        ...event.payload,
      });
      return current.copyWith(
        pendingUiRequests: nextRequests,
        agentStatus: dialog ? AgentStatus.awaitingUser : current.agentStatus,
        lastAppliedSeq: nextSeq,
      );

    case UiResolvedEvent(:final requestId):
      final nextRequests = current.pendingUiRequests.where((r) => r['requestId'] != requestId).toList();
      return current.copyWith(
        pendingUiRequests: nextRequests,
        agentStatus: current.agentStatus == AgentStatus.awaitingUser
            ? (current.isStreaming ? AgentStatus.working : AgentStatus.settled)
            : current.agentStatus,
        lastAppliedSeq: nextSeq,
      );

    case WorkerCrashedEvent():
      return current.copyWith(
        agentStatus: AgentStatus.workerError,
        clearRunStartedAt: true,
        activeToolCalls: current.activeToolCalls.map(
          (id, tool) => MapEntry(id, tool.copyWith(isRunning: false, durationMs: tool.elapsedMsAt(event.ts))),
        ),
        lastAppliedSeq: nextSeq,
      );

    // An event that changes nothing returns the same state, so nothing watching the session rebuilds (#300): Pi
    // streams a tool call's arguments as thousands of toolcall.argsDelta events per reply. lastAppliedSeq only
    // drops duplicates, and a duplicate of an ignored event is ignored again.
    case UnknownEvent():
      return current;

    default:
      return current;
  }
}
