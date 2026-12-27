import 'dart:async';
import 'dart:collection';

import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pi_frame_protocol/pi_frame_protocol.dart';

import '../../domain/session/agent_status.dart';
import '../../domain/session/session_labels.dart';
import '../../domain/session/session_state.dart';
import '../../domain/session/session_reducer.dart';
import '../../domain/session/snapshot_reducer.dart';
import 'pcp_client.dart';
import 'daemon_locator.dart';

/// How long a session's model and thinking defaults may take. Reading them starts the session's Pi worker,
/// which the daemon log shows taking up to about 35 seconds; a 4-second limit left new sessions without a
/// model label (#105).
const sessionDefaultsTimeout = Duration(seconds: 60);

final daemonEndpointProvider = FutureProvider<DaemonEndpoint?>((ref) async {
  return DaemonLocator.locateOrProbe();
});

final pcpClientProvider = Provider<PcpClient?>((ref) {
  final endpointAsync = ref.watch(daemonEndpointProvider);
  return endpointAsync.when(
    data: (endpoint) {
      if (endpoint == null) return null;
      final client = PcpClient(
        host: endpoint.host,
        port: endpoint.port,
        token: endpoint.token,
        isSecure: endpoint.isSecure,
        rediscover: () async {
          final found = await DaemonLocator.locateOrProbe();
          return found == null ? null : (port: found.port, token: found.token);
        },
      );
      client.connect();
      ref.onDispose(() => client.dispose());
      return client;
    },
    loading: () => null,
    error: (_, _) => null,
  );
});

final connectionStateProvider = StreamProvider<DaemonConnectionState>((ref) {
  final client = ref.watch(pcpClientProvider);
  if (client == null) {
    final locating = ref.exists(daemonEndpointProvider) && ref.watch(daemonEndpointProvider).isLoading;
    return Stream.value(locating ? DaemonConnectionState.connecting : DaemonConnectionState.disconnected);
  }

  return Stream.multi((controller) {
    final subscription = client.connectionStateStream.listen(
      controller.add,
      onError: controller.addError,
      onDone: controller.close,
    );
    controller.add(client.state);
    controller.onCancel = subscription.cancel;
  });
});

// Keep activity metadata and its page in one snapshot, including live pins
// outside the visible page. Older daemons only report activity on each row.
class _SessionListing extends UnmodifiableListView<Map<String, dynamic>> {
  _SessionListing(super.rows, this.activeIds);
  final Set<String> activeIds;
}

final liveSessionIdsProvider = Provider<Set<String>>((ref) {
  final rows = ref.watch(sessionListProvider).valueOrNull;
  if (rows is _SessionListing) return rows.activeIds;
  return {
    for (final row in rows ?? const <Map<String, dynamic>>[])
      if (row['isActive'] == true && row['id'] is String) row['id'] as String,
  };
});

final sessionListProvider = FutureProvider<List<Map<String, dynamic>>>((ref) async {
  final client = ref.watch(pcpClientProvider);
  final connection = ref.watch(connectionStateProvider);
  if (client == null) return [];
  if (connection.value != DaemonConnectionState.connected) {
    // Keep the last successful list while this client re-establishes the connection.
    return ref.state.valueOrNull ?? [];
  }

  final subscription = client.events('@daemon').listen((event) {
    if (event.type == 'session.indexChanged' && event.payload['refreshing'] != true) {
      ref.invalidateSelf();
    }
  });
  var disposed = false;
  ref.onDispose(() {
    disposed = true;
    unawaited(subscription.cancel());
  });

  // Retry only transient reads. A connection change or manual refresh owns
  // its own request and cancels this generation's retry.
  for (var attempt = 0; ; attempt++) {
    try {
      final res = await client.listSessions();
      final data = res['data'] as Map<String, dynamic>? ?? res;
      final rows =
          (data['sessions'] as List? ?? res['sessions'] as List?)?.cast<Map<String, dynamic>>() ??
          <Map<String, dynamic>>[];
      final ids = data['activeSessionIds'];
      return ids is List ? _SessionListing(rows, ids.whereType<String>().toSet()) : rows;
    } on TimeoutException {
      if (disposed || attempt >= 1) rethrow;
    }
  }
});

final sessionDisplayNamesProvider = Provider<Map<String, String>>((ref) {
  return sessionDisplayNames(ref.watch(sessionListProvider).value ?? const []);
});

final sessionDisplayNameProvider = Provider.family<String, String>((ref, id) {
  final sessions = ref.watch(sessionListProvider).value ?? const [];
  final metadata = ref.watch(sessionStateFamily(id).select((state) => (state.sessionName, state.cwd)));
  final listed = sessions.where((session) => session['id'] == id).firstOrNull;
  if (metadata.$1 == null && metadata.$2.isEmpty) {
    return ref.watch(sessionDisplayNamesProvider)[id] ?? (listed?['name'] ?? id).toString();
  }
  final current = <String, dynamic>{
    ...?listed,
    'id': id,
    'name': metadata.$1 ?? listed?['name'] ?? id,
    'cwd': metadata.$2.isNotEmpty ? metadata.$2 : listed?['cwd'] ?? '',
  };
  return sessionDisplayNames([
    for (final session in sessions)
      if (session['id'] != id) session,
    current,
  ])[id]!;
});

final activeSessionIdProvider = StateProvider<String?>((ref) => null);
final showSettingsProvider = StateProvider<bool>((ref) => false);
final settingsTabIndexProvider = StateProvider<int>((ref) => 0);

/// Runs an action once the next frame is drawn. Tests that build providers without widgets, where no frame is ever
/// drawn, override it to run the action at once.
typedef AfterFrame = void Function(void Function() action);

final afterFrameProvider = Provider<AfterFrame>((ref) => _afterNextFrame);

void _afterNextFrame(void Function() action) {
  SchedulerBinding.instance
    ..addPostFrameCallback((_) => action())
    ..ensureVisualUpdate();
}

final sessionStateFamily = StateNotifierProvider.family<SessionStateNotifier, SessionState, String>((ref, sessionId) {
  final client = ref.watch(pcpClientProvider);
  return SessionStateNotifier(sessionId, client, afterFrame: ref.watch(afterFrameProvider));
});

class SessionStateNotifier extends StateNotifier<SessionState> {
  final String sessionId;
  final PcpClient? client;
  StreamSubscription<PcpEvent>? _sub;
  StreamSubscription<PcpSnapshot>? _snapSub;

  StreamSubscription<String>? _failureSub;

  final AfterFrame _afterNextFrameOf;

  SessionStateNotifier(this.sessionId, this.client, {AfterFrame afterFrame = _afterNextFrame})
    : _afterNextFrameOf = afterFrame,
      super(
        SessionState(
          sessionId: sessionId,
          cwd: '',
          historyLoad: client == null ? HistoryLoad.ready : HistoryLoad.pending,
        ),
      ) {
    _init();
  }

  /// Completes after the frame that drew this session's first snapshot (#233). Requests made when a session opens
  /// (commands, models, defaults, stats) wait for it, so none competes with the first messages. Without a client
  /// there is nothing to wait for.
  Future<void> get firstSnapshotDrawn => _drawn.future;
  final Completer<void> _drawn = Completer<void>();

  void _afterFrame(void Function() action) => _afterNextFrameOf(() {
    if (mounted) action();
  });

  void _init() {
    if (client == null) {
      _drawn.complete();
      return;
    }

    _failureSub = client!.attachFailures.listen((id) {
      if (id == sessionId && state.historyLoad == HistoryLoad.pending) {
        state = state.copyWith(historyLoad: HistoryLoad.failed);
      }
    });
    _snapSub = client!.snapshots(sessionId).listen((snapshot) {
      _historySnapshotGeneration++;
      final nextState = applySessionSnapshot(sessionId, snapshot.seq, snapshot.payload);
      state = nextState.copyWith(entries: withFailedPrompts(nextState.entries, state.entries));
      _afterFrame(() {
        if (!_drawn.isCompleted) _drawn.complete();
        unawaited(refreshSessionStats());
        unawaited(refreshDefaults());
      });
    });

    _sub = client!.events(sessionId).listen((event) {
      state = reduceSessionState(state, event);
      if (event.type == 'usage.updated' ||
          event.type == 'run.settled' ||
          event.type == 'compaction.ended' ||
          event.type == 'message.completed' ||
          event.type == 'turn.ended' ||
          event.type == 'tool.completed') {
        unawaited(refreshSessionStats());
      }
    });
    client!.attach(sessionId);
  }

  void retryHistory() {
    if (client == null || state.historyLoad != HistoryLoad.failed) return;
    state = state.copyWith(historyLoad: HistoryLoad.pending);
    client!.attach(sessionId);
  }

  bool _historyLoading = false;
  int _historySnapshotGeneration = 0;

  Future<int> loadOlderHistory({int limit = 20}) async {
    if (client == null || _historyLoading || !state.hasMoreHistory) return 0;
    _historyLoading = true;
    final snapshotGeneration = _historySnapshotGeneration;
    try {
      final currentPage = state.historyPage;
      final beforeId = currentPage?.beforeId ?? state.entries.firstOrNull?.id;
      final res = await client!
          .getHistory(sessionId, beforeId: beforeId, limit: limit, byMessage: currentPage != null)
          .timeout(const Duration(seconds: 10));
      if (!mounted || snapshotGeneration != _historySnapshotGeneration) return 0;
      final data = res['data'] as Map<String, dynamic>? ?? res;
      final rawEntries = data['entries'] as List?;
      if (rawEntries == null) return 0;
      final olderEntries = parseSessionEntries(rawEntries.whereType<Map<String, dynamic>>());
      final remaining = (data['olderMessageCount'] as num?)?.toInt();
      final existingIds = state.entries.map((entry) => entry.id).toSet();
      final dedupedOlder = olderEntries.where((entry) => existingIds.add(entry.id)).toList();
      state = state.copyWith(
        entries: [...dedupedOlder, ...state.entries],
        hasMoreHistory: data['hasMore'] == true,
        historyPage: remaining == null ? null : (beforeId: data['beforeId'] as String?, olderMessageCount: remaining),
      );
      return dedupedOlder.length;
    } catch (_) {
      // Preserve the cursor so the same page can be retried.
      return 0;
    } finally {
      _historyLoading = false;
    }
  }

  bool _defaultsLoading = false;
  Timer? _defaultsTimer;

  /// Fails [request] after [sessionDefaultsTimeout]; the timer stops when the notifier is disposed.
  Future<T> _withDefaultsTimeout<T>(Future<T> request) async {
    final expired = Completer<T>();
    _defaultsTimer?.cancel();
    _defaultsTimer = Timer(sessionDefaultsTimeout, () {
      expired.completeError(TimeoutException('Session defaults', sessionDefaultsTimeout));
    });
    try {
      return await Future.any([request, expired.future]);
    } finally {
      _defaultsTimer?.cancel();
    }
  }

  Future<void> refreshDefaults() async {
    if (client == null || state.readOnly || _defaultsLoading) return;
    final needsModel = state.currentModel == null || state.currentModel!.isEmpty;
    final needsModelIdentity = state.currentModelProvider == null || state.currentModelId == null;
    final needsThinking = state.currentThinkingLevel == null || state.currentThinkingLevel!.isEmpty;
    if (!needsModel && !needsModelIdentity && !needsThinking) return;

    _defaultsLoading = true;
    try {
      String? resolvedModel;
      String? resolvedModelProvider;
      String? resolvedModelId;
      String? resolvedThinking;

      if (needsModel || needsModelIdentity) {
        final res = await _withDefaultsTimeout(client!.getAvailableModels(sessionId));
        final data = res['data'] as Map<String, dynamic>? ?? res;
        final currentModelRaw = data['currentModel'] ?? data['model'];
        if (currentModelRaw is Map) {
          resolvedModel = (currentModelRaw['name'] ?? currentModelRaw['id'])?.toString();
          resolvedModelProvider = currentModelRaw['provider']?.toString();
          resolvedModelId = currentModelRaw['id']?.toString();
        } else if (currentModelRaw is String && currentModelRaw.isNotEmpty) {
          resolvedModel = currentModelRaw;
        }

        final models = (data['models'] as List<dynamic>?)?.cast<Map<String, dynamic>>() ?? [];
        if (needsModelIdentity && currentModelRaw != null) {
          final rawId = currentModelRaw is Map ? currentModelRaw['id']?.toString() : currentModelRaw.toString();
          final rawName = currentModelRaw is Map ? currentModelRaw['name']?.toString() : currentModelRaw.toString();
          final byId = rawId == null
              ? <Map<String, dynamic>>[]
              : models.where((model) => model['id']?.toString() == rawId).toList();
          final matches = byId.isNotEmpty
              ? byId
              : models.where((model) => model['name']?.toString() == rawName).toList();
          if (matches.length == 1) {
            resolvedModelProvider = matches.single['provider']?.toString();
            resolvedModelId = matches.single['id']?.toString();
          }
        }

        if (needsModel && (resolvedModel == null || resolvedModel.isEmpty)) {
          final defaultModel = models.firstWhere(
            (m) => m['isDefault'] == true || m['default'] == true,
            orElse: () => models.isNotEmpty ? models.first : const {},
          );
          if (defaultModel.isNotEmpty) {
            resolvedModel = (defaultModel['name'] ?? defaultModel['id'])?.toString();
            resolvedModelProvider = defaultModel['provider']?.toString();
            resolvedModelId = defaultModel['id']?.toString();
          }
        }

        if (needsThinking && data['currentThinkingLevel'] != null) {
          resolvedThinking = data['currentThinkingLevel'].toString();
        }
      }

      if (needsThinking && (resolvedThinking == null || resolvedThinking.isEmpty)) {
        final tRes = await _withDefaultsTimeout(client!.getAvailableThinkingLevels(sessionId));
        final tData = tRes['data'] as Map<String, dynamic>? ?? tRes;
        final levelRaw = tData['currentLevel'] ?? tData['thinkingLevel'] ?? tData['defaultLevel'];
        if (levelRaw != null) {
          resolvedThinking = levelRaw.toString();
        } else {
          final levels = (tData['levels'] as List<dynamic>?)?.map((e) => e.toString()).toList() ?? [];
          if (levels.contains('medium')) {
            resolvedThinking = 'medium';
          } else if (levels.isNotEmpty) {
            resolvedThinking = levels.first;
          } else {
            resolvedThinking = 'medium';
          }
        }
      }

      if (mounted && (resolvedModel != null || resolvedThinking != null)) {
        state = state.copyWith(
          currentModel: resolvedModel ?? state.currentModel,
          currentModelProvider: resolvedModelProvider ?? state.currentModelProvider,
          currentModelId: resolvedModelId ?? state.currentModelId,
          currentThinkingLevel: resolvedThinking ?? state.currentThinkingLevel,
        );
      }
    } catch (_) {
      // Daemon may not support getAvailableModels or offline
    } finally {
      _defaultsLoading = false;
    }
  }

  bool _statsLoading = false;
  bool _hasPendingStatsRefresh = false;

  Future<void> refreshSessionStats() async {
    if (client == null || state.readOnly) {
      return;
    }
    if (_statsLoading) {
      _hasPendingStatsRefresh = true;
      return;
    }
    _statsLoading = true;
    try {
      final result = await client!.getSessionStats(sessionId);
      final data = result['data'] as Map<String, dynamic>? ?? result;
      if (mounted) {
        final updatedData = Map<String, dynamic>.from(data);
        if (state.contextWindowOverride != null && state.contextWindowOverride! > 0) {
          final cu = updatedData['contextUsage'] as Map?;
          final tokens = (cu?['tokens'] as num?)?.toDouble();
          final win = state.contextWindowOverride!;
          final pct = tokens == null ? null : (tokens / win) * 100.0;
          updatedData['contextUsage'] = {
            if (cu != null) ...Map<String, dynamic>.from(cu),
            'contextWindow': win,
            'percent': pct,
            'tokens': tokens?.toInt(),
          };
        }
        state = state.copyWith(sessionStats: updatedData);
      }
    } catch (_) {
      // Older Pi/agentd builds may not expose session statistics.
    } finally {
      _statsLoading = false;
      if (_hasPendingStatsRefresh) {
        _hasPendingStatsRefresh = false;
        unawaited(refreshSessionStats());
      }
    }
  }

  String _newPromptEntryId() {
    final now = DateTime.now().millisecondsSinceEpoch;
    var id = '$optimisticPromptIdPrefix$now';
    while (state.entries.any((entry) => entry.id == id)) {
      id = '${id}_';
    }
    return id;
  }

  void _markPromptFailed(String text, String message, {String? entryId}) {
    final index = entryId == null ? -1 : state.entries.indexWhere((entry) => entry.id == entryId);
    final targetIndex = index >= 0
        ? index
        : state.entries.lastIndexWhere((entry) => entry.role == 'user' && entry.text == text);
    if (!mounted || targetIndex < 0) return;
    final entries = List<SessionEntry>.from(state.entries);
    final entry = entries[targetIndex];
    entries[targetIndex] = SessionEntry(
      id: entry.id,
      role: entry.role,
      text: entry.text,
      thinking: entry.thinking,
      toolCalls: entry.toolCalls,
      timestamp: entry.timestamp,
      metadata: {...?entry.metadata, 'sendError': message},
    );
    state = state.copyWith(entries: entries);
  }

  SessionEntry? removeFailedPrompt(String entryId) {
    final index = state.entries.indexWhere((entry) => entry.id == entryId);
    if (index < 0 || state.entries[index].metadata?['sendError'] is! String) {
      return null;
    }
    final entry = state.entries[index];
    final entries = List<SessionEntry>.from(state.entries)..removeAt(index);
    state = state.copyWith(entries: entries);
    return entry;
  }

  Future<void> retryFailedPrompt(String entryId) async {
    final index = state.entries.indexWhere((entry) => entry.id == entryId);
    if (index < 0 || state.entries[index].metadata?['sendError'] is! String) {
      return;
    }
    final previousStatus = state.agentStatus;
    final entry = state.entries[index];
    final retryId = _newPromptEntryId();
    final entries = List<SessionEntry>.from(state.entries);
    entries[index] = SessionEntry(
      id: retryId,
      role: entry.role,
      text: entry.text,
      thinking: entry.thinking,
      toolCalls: entry.toolCalls,
      timestamp: DateTime.now().millisecondsSinceEpoch,
      metadata: {...?entry.metadata, 'sendError': null},
    );
    state = state.copyWith(entries: entries, agentStatus: AgentStatus.working);
    try {
      final promptClient = client;
      if (promptClient == null) throw StateError('Daemon not connected');
      await promptClient.sendPrompt(sessionId, entry.text);
    } catch (error) {
      _markPromptFailed(
        entry.text,
        error.toString().replaceFirst(RegExp(r'^(Bad state|Exception):\s*'), ''),
        entryId: retryId,
      );
      if (mounted) state = state.copyWith(agentStatus: previousStatus);
    }
  }

  Future<void> sendPrompt(String text, {String? streamingBehavior}) =>
      _sendPrompt(text, streamingBehavior: streamingBehavior);

  /// Sends a confirmed form submission down the same path. A rejected one leaves no failed message behind:
  /// a retry from the transcript would send its text without the values, and the form still has the edits.
  Future<void> submitSurface(String text, Map<String, Object> surface, {String? streamingBehavior}) =>
      _sendPrompt(text, streamingBehavior: streamingBehavior, surface: surface);

  /// Sends a message with view references. A refused or unanswered one leaves no failed message behind: the
  /// composer keeps the text and the references. [retry] marks a repeat of an unanswered send, which may have
  /// arrived meanwhile.
  Future<void> sendReferences(
    String text, {
    required String submissionId,
    required bool retry,
    String? streamingBehavior,
  }) => _sendPrompt(text, streamingBehavior: streamingBehavior, references: (id: submissionId, retry: retry));

  Future<void> _sendPrompt(
    String text, {
    String? streamingBehavior,
    Map<String, Object>? surface,
    ({String id, bool retry})? references,
  }) async {
    final promptClient = client;

    if (streamingBehavior != null && promptClient == null) {
      throw StateError('Daemon not connected');
    }

    final prevStatus = state.agentStatus;
    final arrived = (references?.retry ?? false) && state.entries.any((e) => e.role == 'user' && e.text == text);
    final optimisticId = streamingBehavior == null && !arrived ? _newPromptEntryId() : null;
    if (optimisticId != null) {
      final userEntry = SessionEntry(
        id: optimisticId,
        role: 'user',
        text: text,
        timestamp: DateTime.now().millisecondsSinceEpoch,
      );
      state = state.copyWith(entries: [...state.entries, userEntry], agentStatus: AgentStatus.working);
    }
    try {
      if (promptClient == null) throw StateError('Daemon not connected');
      if (references != null) {
        await promptClient.sendReferences(
          sessionId,
          text,
          submissionId: references.id,
          streamingBehavior: streamingBehavior,
        );
      } else if (surface == null) {
        await promptClient.sendPrompt(sessionId, text, streamingBehavior: streamingBehavior);
      } else {
        await promptClient.submitSurface(sessionId, text, surface, streamingBehavior: streamingBehavior);
      }
    } catch (error) {
      if (mounted && optimisticId != null && (surface != null || references != null)) {
        state = state.copyWith(
          entries: [...state.entries.where((entry) => entry.id != optimisticId)],
          agentStatus: prevStatus,
        );
      } else if (mounted && optimisticId != null) {
        _markPromptFailed(
          text,
          error.toString().replaceFirst(RegExp(r'^(Bad state|Exception):\s*'), ''),
          entryId: optimisticId,
        );
        state = state.copyWith(agentStatus: prevStatus);
      }
      rethrow;
    }
  }

  /// Runs a Pi slash command. A command is not a message: no chat entry is added.
  /// Pi runs extension commands at once even mid-run; 'steer' only stops the daemon from
  /// rejecting the request while the agent streams.
  Future<void> runCommand(String command) async {
    final promptClient = client;
    if (promptClient == null) throw StateError('Daemon not connected');
    await promptClient.sendPrompt(sessionId, command, streamingBehavior: 'steer');
  }

  Future<Map<String, dynamic>?> interrupt() async {
    if (client == null) return null;
    final res = await client!.interruptAgent(sessionId);
    if (mounted) {
      state = state.copyWith(
        steeringQueue: const [],
        followUpQueue: const [],
        agentStatus: AgentStatus.settled,
        pendingSurfaces: const {},
        streamingTextBlocks: const {},
        streamingThinkingBlocks: const {},
        activeToolCalls: const {},
      );
    }
    return res;
  }

  Future<void> rename(String newName) async {
    if (client != null) {
      await client!.renameSession(sessionId, newName);
    }
    if (mounted) {
      state = state.copyWith(sessionName: newName);
    }
  }

  Future<void> clearQueue() async {
    if (client == null) return;
    await client!.clearQueue(sessionId);
    if (mounted) {
      state = state.copyWith(steeringQueue: const [], followUpQueue: const []);
    }
  }

  /// Takes a queued steer message out of the daemon queue while the user edits it, so the agent cannot
  /// deliver the old text in the meantime. Returns the held text, or null when [index] is not queued.
  /// Put it back with [restoreSteerMessage].
  Future<String?> holdSteerMessage(int index) async {
    if (client == null) return null;
    final currentSteering = List<String>.from(state.steeringQueue);
    if (index < 0 || index >= currentSteering.length) return null;

    final held = currentSteering.removeAt(index);
    await _replaceSteeringQueue(currentSteering);
    return held;
  }

  /// Puts [text] back into the steering queue at [index], where [holdSteerMessage] took it from.
  Future<void> restoreSteerMessage(int index, String text) async {
    if (client == null) return;
    final currentSteering = List<String>.from(state.steeringQueue);
    currentSteering.insert(index.clamp(0, currentSteering.length), text);
    await _replaceSteeringQueue(currentSteering);
  }

  Future<void> removeSteerMessage(int index) async {
    await holdSteerMessage(index);
  }

  /// The daemon has no per-message edit: clear the queue and send the steer messages again, in order,
  /// followed by the follow-up messages.
  Future<void> _replaceSteeringQueue(List<String> steering) async {
    final currentFollowUp = List<String>.from(state.followUpQueue);

    await client!.clearQueue(sessionId);
    for (final msg in steering) {
      await client!.sendPrompt(sessionId, msg, streamingBehavior: 'steer');
    }
    for (final msg in currentFollowUp) {
      await client!.sendPrompt(sessionId, msg, streamingBehavior: 'followUp');
    }
    if (mounted) state = state.copyWith(steeringQueue: steering);
  }

  Future<Map<String, dynamic>?> compact() async {
    if (client == null) return null;
    return client!.compactContext(sessionId);
  }

  Future<void> setModel(String provider, String modelId) async {
    if (client == null) return;
    final result = await client!.setModel(sessionId, provider, modelId);
    final data = result['data'] as Map<String, dynamic>? ?? result;
    final model = data['model'] as Map<String, dynamic>? ?? data;
    state = state.copyWith(
      currentModel: (model['name'] ?? model['id'] ?? modelId).toString(),
      currentModelProvider: (model['provider'] ?? provider).toString(),
      currentModelId: (model['id'] ?? modelId).toString(),
    );
    client!.attach(sessionId, lastSeq: null);
  }

  Future<void> setThinkingLevel(String level) async {
    if (client == null) return;
    await client!.setThinkingLevel(sessionId, level);
    state = state.copyWith(currentThinkingLevel: level);
  }

  Future<void> recoverSession() async {
    if (client == null) return;
    await client!.recoverSession(sessionId);
  }

  Future<void> piAuthLogin() async {
    if (client == null) throw StateError('Daemon not connected');
    await client!.piAuthLogin(sessionId);
  }

  Future<void> piAuthLogout() async {
    if (client == null) throw StateError('Daemon not connected');
    await client!.piAuthLogout(sessionId);
  }

  /// Pi's commands for this session; the composer keeps [sessionCommandsProvider] up to date with them.
  Future<List<Map<String, dynamic>>> getCommands() async {
    if (client == null) return [];
    try {
      final res = await client!.getCommands(sessionId);
      final data = res['data'] as Map<String, dynamic>?;
      final cmds = (data?['commands'] ?? res['commands']) as List<dynamic>?;
      return cmds?.cast<Map<String, dynamic>>() ?? [];
    } catch (_) {
      return [];
    }
  }

  Future<List<Map<String, dynamic>>> getAvailableModels() async {
    try {
      return (await getAvailableModelsWithWarning()).models;
    } catch (_) {
      return [];
    }
  }

  Future<({List<Map<String, dynamic>> models, String? warning})> getAvailableModelsWithWarning() async {
    if (client == null) {
      return (models: <Map<String, dynamic>>[], warning: null);
    }
    final res = await client!.getAvailableModels(sessionId);
    final data = res['data'] as Map<String, dynamic>? ?? res;
    final models = (data['models'] as List<dynamic>?)?.cast<Map<String, dynamic>>() ?? [];
    final warning = data['warning']?.toString();
    return (models: models, warning: warning?.isNotEmpty == true ? warning : null);
  }

  Future<List<String>> getAvailableThinkingLevels() async {
    if (client == null) return [];
    try {
      final res = await client!.getAvailableThinkingLevels(sessionId);
      final data = res['data'] as Map<String, dynamic>?;
      final levels = (data?['levels'] ?? res['levels']) as List<dynamic>?;
      return levels?.map((e) => e.toString()).toList() ?? [];
    } catch (_) {
      return [];
    }
  }

  Future<void> setContextWindow(int? size) async {
    if (client == null) throw StateError('Daemon not connected');
    if (size != null && size <= 0) {
      throw ArgumentError.value(size, 'size', 'Must be positive or null');
    }
    final result = await client!.setContextWindowOverride(sessionId, size);
    final data = result['data'] as Map<String, dynamic>? ?? result;
    final hasOverride = data.containsKey('contextWindowOverride');
    final acceptedLimit = hasOverride ? (data['contextWindowOverride'] as num?)?.toInt() : size;
    final reserve = (data['compactionReservePercent'] as num?)?.toDouble();
    state = state.copyWith(
      contextWindowOverride: acceptedLimit,
      clearContextWindowOverride: acceptedLimit == null,
      compactionReservePercent: reserve,
    );
  }

  Future<void> setCompactionReservePercent(double percent) async {
    if (!percent.isFinite || percent <= 0 || percent >= 100) {
      throw ArgumentError.value(percent, 'percent', 'Must be greater than 0 and less than 100');
    }
    if (client == null) throw StateError('Daemon not connected');
    final result = await client!.setCompactionReservePercent(sessionId, percent);
    final data = result['data'] as Map<String, dynamic>? ?? result;
    final reserve = (data['compactionReservePercent'] as num?)?.toDouble() ?? percent;
    final hasOverride = data.containsKey('contextWindowOverride');
    final acceptedLimit = hasOverride ? (data['contextWindowOverride'] as num?)?.toInt() : state.contextWindowOverride;
    state = state.copyWith(
      contextWindowOverride: acceptedLimit,
      clearContextWindowOverride: hasOverride && acceptedLimit == null,
      compactionReservePercent: reserve,
    );
  }

  @override
  void dispose() {
    _defaultsTimer?.cancel();
    unawaited(_sub?.cancel());
    unawaited(_failureSub?.cancel());
    unawaited(_snapSub?.cancel());
    super.dispose();
  }
}

/// The last command list Pi gave for a session (`agent.getCommands`), as the
/// composer loaded it. Prompt templates carry their body in `content`.
final sessionCommandsProvider = StateProvider.family<List<Map<String, dynamic>>, String>((ref, sessionId) => const []);

/// Each prompt template of a session, by name, with its body: what Pi stores
/// when the user runs the template.
final sessionPromptTemplatesProvider = Provider.family<Map<String, String>, String>((ref, sessionId) {
  return {
    for (final command in ref.watch(sessionCommandsProvider(sessionId)))
      if (command['source'] == 'prompt' && command['name'] is String && command['content'] is String)
        command['name'] as String: command['content'] as String,
  };
});
