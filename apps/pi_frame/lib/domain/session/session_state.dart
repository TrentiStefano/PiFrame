import 'surface_edit.dart';
import 'agent_status.dart';

class ToolExecutionState {
  final String toolCallId;
  final String toolName;
  final Map<String, dynamic> args;
  final String output;
  final bool isRunning;
  final bool isError;
  final int? durationMs;
  final int? startedAt;

  /// Which revision of its generated surface this successful call published.
  final int? surfaceRevision;

  const ToolExecutionState({
    required this.toolCallId,
    required this.toolName,
    this.args = const {},
    this.output = '',
    this.isRunning = false,
    this.isError = false,
    this.durationMs,
    this.startedAt,
    this.surfaceRevision,
  });

  int? elapsedMsAt(int timestamp) {
    if (!isRunning || startedAt == null) return durationMs;
    final elapsed = timestamp - startedAt!;
    return elapsed < 0 ? 0 : elapsed;
  }

  ToolExecutionState copyWith({
    Map<String, dynamic>? args,
    String? output,
    bool? isRunning,
    bool? isError,
    int? durationMs,
    int? startedAt,
    int? surfaceRevision,
  }) {
    return ToolExecutionState(
      toolCallId: toolCallId,
      toolName: toolName,
      args: args ?? this.args,
      output: output ?? this.output,
      isRunning: isRunning ?? this.isRunning,
      isError: isError ?? this.isError,
      durationMs: durationMs ?? this.durationMs,
      startedAt: startedAt ?? this.startedAt,
      surfaceRevision: surfaceRevision ?? this.surfaceRevision,
    );
  }
}

class SessionEntry {
  final String id;
  final String role; // 'user', 'assistant', 'system', 'bashExecution', 'custom', 'branchSummary', 'compactionSummary'
  final String text;
  final String? thinking;
  final List<ToolExecutionState> toolCalls;
  final int timestamp;
  final Map<String, dynamic>? metadata;

  const SessionEntry({
    required this.id,
    required this.role,
    required this.text,
    this.thinking,
    this.toolCalls = const [],
    required this.timestamp,
    this.metadata,
  });

  SessionEntry copyWith({
    String? id,
    String? role,
    String? text,
    String? thinking,
    List<ToolExecutionState>? toolCalls,
    int? timestamp,
    Map<String, dynamic>? metadata,
  }) {
    return SessionEntry(
      id: id ?? this.id,
      role: role ?? this.role,
      text: text ?? this.text,
      thinking: thinking ?? this.thinking,
      toolCalls: toolCalls ?? this.toolCalls,
      timestamp: timestamp ?? this.timestamp,
      metadata: metadata ?? this.metadata,
    );
  }

  /// Whether [id] is the message's entry id in Pi's session file, which a reload gives it too. A prompt the user
  /// just sent has a local id, and a live message keeps a provisional one until the daemon identifies it
  /// (`message.identified`, PCP spec 5.3). Read it on user prompts and assistant answers.
  bool get hasStableId => metadata?[provisionalIdKey] != true && !id.startsWith(optimisticPromptIdPrefix);

  bool get isJunkOrInternal {
    if (role == 'system' || role == 'toolResult' || role == 'tool') return true;
    if (role == 'custom' && metadata?['display'] == false) return true;
    if (role == 'assistant' && isInternalOrJunkMessageText(text)) return true;
    return false;
  }

  /// Number of leading [toolCalls] that ran before [text] was written.
  ///
  /// A text-less assistant message (tool calls only) is merged into the next
  /// assistant message that has text, so the tool calls of the earlier message
  /// precede the text. The remaining tool calls belong to the message that
  /// carries the text and come after it.
  int get toolCallsBeforeText {
    final raw = metadata?[toolsBeforeTextKey];
    if (raw is! int || raw <= 0) return 0;
    return raw > toolCalls.length ? toolCalls.length : raw;
  }

  /// Tool calls that ran after [text]; an assistant text is final only if
  /// this is empty.
  List<ToolExecutionState> get toolCallsAfterText => toolCalls.sublist(toolCallsBeforeText);
}

/// Returns the turn-ending metadata (`stopReason`, `errorMessage`) of an
/// assistant [message] that ended in error or was aborted, or null.
Map<String, dynamic>? terminalStopMetadata(Map<String, dynamic> message) {
  final stopReason = message['stopReason']?.toString();
  if (stopReason != 'error' && stopReason != 'aborted') return null;
  final errorMessage = message['errorMessage']?.toString();
  return {'stopReason': stopReason, 'errorMessage': ?errorMessage};
}

/// Records the [terminal] stop of an empty assistant message on [entries].
/// Returns null when there is nothing to record.
///
/// With a previous assistant entry the stop is kept on it. A provider error
/// that ends the turn before any reply marks the user message as failed, so the
/// transcript shows the error and a retry instead of a silent missing reply.
List<SessionEntry>? applyTerminalStop(List<SessionEntry> entries, Map<String, dynamic> terminal) {
  if (entries.isEmpty) return null;
  final last = entries.last;
  if (last.role == 'assistant') {
    return List<SessionEntry>.from(entries)
      ..[entries.length - 1] = last.copyWith(metadata: {...?last.metadata, ...terminal});
  }
  final error = terminal['errorMessage']?.toString() ?? '';
  if (last.role != 'user' || terminal['stopReason'] != 'error' || error.isEmpty) {
    return null;
  }
  return List<SessionEntry>.from(entries)
    ..[entries.length - 1] = last.copyWith(metadata: {...?last.metadata, 'sendError': error});
}

/// Metadata key that records how many leading tool calls precede the text.
const toolsBeforeTextKey = 'toolsBeforeText';

/// Message and metadata key of a live message whose id is still provisional (PCP spec 5.3).
const provisionalIdKey = 'provisional';

/// Prefix of the local id a prompt has from the moment it is sent until Pi echoes it.
const optimisticPromptIdPrefix = 'usr_';

/// [entries] with the entry whose id is [provisionalId] renamed to [entryId] and no longer provisional, or null
/// when no entry has that id.
List<SessionEntry>? identifyEntry(List<SessionEntry> entries, String provisionalId, String entryId) {
  final index = entries.indexWhere((entry) => entry.id == provisionalId);
  if (index < 0) return null;
  final entry = entries[index];
  final metadata = entry.metadata == null ? null : (Map<String, dynamic>.of(entry.metadata!)..remove(provisionalIdKey));
  return List<SessionEntry>.of(entries)
    ..[index] = SessionEntry(
      id: entryId,
      role: entry.role,
      text: entry.text,
      thinking: entry.thinking,
      toolCalls: entry.toolCalls,
      timestamp: entry.timestamp,
      metadata: metadata,
    );
}

/// Merges an assistant [entry] that has text into the preceding text-less
/// assistant entry [prev] (tool calls and/or thinking only), so the classic
/// transcript shows them as one bubble.
///
/// The merged entry records in [toolsBeforeTextKey] that the tool calls of
/// [prev] ran before the text, so step grouping can keep the chronological
/// order and still recognise the text as the final answer.
SessionEntry mergeTextIntoTextlessAssistant(SessionEntry prev, SessionEntry entry) {
  final mergedTools = List<ToolExecutionState>.from(prev.toolCalls);
  for (final t in entry.toolCalls) {
    if (!mergedTools.any((e) => e.toolCallId == t.toolCallId)) {
      mergedTools.add(t);
    }
  }
  final prevThinking = prev.thinking?.trim();
  final entryThinking = entry.thinking?.trim();
  final combinedThinking = prevThinking != null && entryThinking != null && prevThinking != entryThinking
      ? '$prevThinking\n\n$entryThinking'
      : (prevThinking ?? entryThinking);
  return SessionEntry(
    id: prev.id,
    role: 'assistant',
    text: entry.text,
    thinking: combinedThinking,
    toolCalls: mergedTools,
    timestamp: prev.timestamp,
    // The merged entry keeps [prev]'s id, so it is provisional exactly when [prev] is.
    metadata: {...?prev.metadata, ...?entry.metadata, toolsBeforeTextKey: prev.toolCalls.length}
      ..remove(provisionalIdKey)
      ..addAll({if (prev.metadata?[provisionalIdKey] == true) provisionalIdKey: true}),
  );
}

/// Pi sends a skill command (`/skill:name args`) to the model as the skill file
/// wrapped in a `<skill name=... location=...>` block, then the arguments. Same
/// format as Pi's own `parseSkillBlock`.
final RegExp _expandedSkill = RegExp(
  r'^<skill name="([^"]+)" location="([^"]+)">\n[\s\S]*?\n</skill>(?:\n\n([\s\S]+))?$',
);

/// The skill command a user message was expanded from, or [text] itself when it
/// is not an expanded skill, so the transcript shows what the user typed.
String userMessageDisplayText(String text) {
  final match = _expandedSkill.firstMatch(text);
  if (match == null) return text;
  final args = match.group(3)?.trim() ?? '';
  return args.isEmpty ? '/skill:${match.group(1)}' : '/skill:${match.group(1)} $args';
}

bool isInternalOrJunkMessageText(String text) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) return false;
  // 1. Pure (exit 0, no output)
  if (trimmed == '(exit 0, no output)') {
    return true;
  }
  // 3. Git CRLF replacement warnings
  final lines = trimmed.split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty).toList();
  if (lines.isNotEmpty && lines.every((l) => l.startsWith('warning:') && l.contains('LF will be replaced by CRLF'))) {
    return true;
  }
  return false;
}

enum HistoryLoad { pending, ready, failed }

class SessionState {
  final HistoryLoad historyLoad;
  final String sessionId;
  final String? sessionName;
  final String cwd;
  final bool readOnly;
  final String? readOnlyReason;
  final AgentStatus agentStatus;
  final int? runStartedAt;
  final List<SessionEntry> entries;
  final Map<int, String> streamingTextBlocks;

  /// Untrusted ui_render fragments by call ID, discarded when the message completes.
  final Map<String, String> pendingSurfaces;

  /// The revisions readers saved on the active branch, oldest first. No message of the transcript holds them.
  final List<SurfaceEditRef> surfaceEdits;
  final Map<int, String> streamingThinkingBlocks;
  final Map<String, ToolExecutionState> activeToolCalls;
  final Map<String, String> toolOutputs;
  final List<String> steeringQueue;
  final List<String> followUpQueue;
  final List<Map<String, dynamic>> pendingUiRequests;
  final String? currentModel;
  final String? currentModelProvider;
  final String? currentModelId;
  final String? currentThinkingLevel;
  final Map<String, dynamic>? usage;
  final Map<String, dynamic>? sessionStats;
  final Map<String, String> extensionStatuses;
  final int? contextWindowOverride;
  final double compactionReservePercent;
  final bool autoCompaction;
  final int lastAppliedSeq;
  final bool hasMoreHistory;
  final ({String? beforeId, int olderMessageCount})? historyPage;

  /// Whether Pi takes only steer and follow-up messages now. A stopped worker has no run left to stop or
  /// steer, even if the stream flag was not cleared. Compaction runs inside the agent run: the daemon rejects a
  /// plain prompt then.
  bool get isRunActive =>
      agentStatus != AgentStatus.workerError && (isStreaming || agentStatus == AgentStatus.compacting);

  const SessionState({
    this.historyLoad = HistoryLoad.ready,
    required this.sessionId,
    this.sessionName,
    required this.cwd,
    this.readOnly = false,
    this.readOnlyReason,
    this.agentStatus = AgentStatus.settled,
    this.runStartedAt,
    this.entries = const [],
    this.streamingTextBlocks = const {},
    this.pendingSurfaces = const {},
    this.surfaceEdits = const [],
    this.streamingThinkingBlocks = const {},
    this.activeToolCalls = const {},
    this.toolOutputs = const {},
    this.steeringQueue = const [],
    this.followUpQueue = const [],
    this.pendingUiRequests = const [],
    this.currentModel,
    this.currentModelProvider,
    this.currentModelId,
    this.currentThinkingLevel,
    this.usage,
    this.sessionStats,
    this.extensionStatuses = const {},
    this.contextWindowOverride,
    this.compactionReservePercent = 2.5,
    this.autoCompaction = true,
    this.lastAppliedSeq = 0,
    this.hasMoreHistory = false,
    this.historyPage,
  });

  String get currentStreamingText => streamingTextBlocks.values.join();

  String get currentStreamingThinking => streamingThinkingBlocks.values.join();

  bool matchesModel(Map<String, dynamic> model) {
    final provider = currentModelProvider;
    if (provider != null && provider.isNotEmpty && model['provider']?.toString() != provider) {
      return false;
    }
    if (currentModelId != null) {
      return model['id']?.toString() == currentModelId;
    }
    return model['id']?.toString() == currentModel || model['name']?.toString() == currentModel;
  }

  bool get isStreaming =>
      streamingTextBlocks.isNotEmpty ||
      pendingSurfaces.isNotEmpty ||
      streamingThinkingBlocks.isNotEmpty ||
      activeToolCalls.values.any((t) => t.isRunning) ||
      agentStatus == AgentStatus.working;

  SessionState copyWith({
    HistoryLoad? historyLoad,
    String? sessionName,
    String? cwd,
    bool? readOnly,
    String? readOnlyReason,
    AgentStatus? agentStatus,
    int? runStartedAt,
    bool clearRunStartedAt = false,
    List<SessionEntry>? entries,
    Map<int, String>? streamingTextBlocks,
    Map<String, String>? pendingSurfaces,
    List<SurfaceEditRef>? surfaceEdits,
    Map<int, String>? streamingThinkingBlocks,
    Map<String, ToolExecutionState>? activeToolCalls,
    Map<String, String>? toolOutputs,
    List<String>? steeringQueue,
    List<String>? followUpQueue,
    List<Map<String, dynamic>>? pendingUiRequests,
    String? currentModel,
    String? currentModelProvider,
    String? currentModelId,
    String? currentThinkingLevel,
    Map<String, dynamic>? usage,
    Map<String, dynamic>? sessionStats,
    Map<String, String>? extensionStatuses,
    int? contextWindowOverride,
    bool clearContextWindowOverride = false,
    double? compactionReservePercent,
    bool? autoCompaction,
    int? lastAppliedSeq,
    bool? hasMoreHistory,
    ({String? beforeId, int olderMessageCount})? historyPage,
  }) {
    return SessionState(
      historyLoad: historyLoad ?? this.historyLoad,
      sessionId: sessionId,
      sessionName: sessionName ?? this.sessionName,
      cwd: cwd ?? this.cwd,
      readOnly: readOnly ?? this.readOnly,
      readOnlyReason: readOnlyReason ?? this.readOnlyReason,
      agentStatus: agentStatus ?? this.agentStatus,
      runStartedAt: clearRunStartedAt ? null : (runStartedAt ?? this.runStartedAt),
      entries: entries ?? this.entries,
      streamingTextBlocks: streamingTextBlocks ?? this.streamingTextBlocks,
      pendingSurfaces: pendingSurfaces ?? this.pendingSurfaces,
      surfaceEdits: surfaceEdits ?? this.surfaceEdits,
      streamingThinkingBlocks: streamingThinkingBlocks ?? this.streamingThinkingBlocks,
      activeToolCalls: activeToolCalls ?? this.activeToolCalls,
      toolOutputs: toolOutputs ?? this.toolOutputs,
      steeringQueue: steeringQueue ?? this.steeringQueue,
      followUpQueue: followUpQueue ?? this.followUpQueue,
      pendingUiRequests: pendingUiRequests ?? this.pendingUiRequests,
      currentModel: currentModel ?? this.currentModel,
      currentModelProvider: currentModelProvider ?? this.currentModelProvider,
      currentModelId: currentModelId ?? this.currentModelId,
      currentThinkingLevel: currentThinkingLevel ?? this.currentThinkingLevel,
      usage: usage ?? this.usage,
      sessionStats: sessionStats ?? this.sessionStats,
      extensionStatuses: extensionStatuses ?? this.extensionStatuses,
      contextWindowOverride: clearContextWindowOverride ? null : contextWindowOverride ?? this.contextWindowOverride,
      compactionReservePercent: compactionReservePercent ?? this.compactionReservePercent,
      autoCompaction: autoCompaction ?? this.autoCompaction,
      lastAppliedSeq: lastAppliedSeq ?? this.lastAppliedSeq,
      hasMoreHistory: hasMoreHistory ?? this.hasMoreHistory,
      historyPage: historyPage ?? this.historyPage,
    );
  }
}
