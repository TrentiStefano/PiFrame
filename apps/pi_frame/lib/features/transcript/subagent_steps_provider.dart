import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/daemon/daemon_providers.dart';
import '../../domain/session/session_state.dart';
import '../../domain/session/snapshot_reducer.dart';
import 'subagents_provider.dart';

/// One agent's child session, as seen from the session that launched it.
typedef SubagentStepsKey = ({String sessionId, String childSessionId});

/// How often an expanded, running agent's steps are read again.
const subagentStepsRefreshInterval = Duration(seconds: 2);

/// How long one read of an agent's steps may take before it is dropped.
const _subagentStepsTimeout = Duration(seconds: 15);

/// The entries of an agent's child session, re-read from the daemon while the
/// agent runs. `null` until the first answer; it stays `null` if the daemon
/// cannot serve them, so the caller falls back to the agent's output text.
class SubagentStepsNotifier extends StateNotifier<List<SessionEntry>?> {
  final Ref ref;
  final SubagentStepsKey key;
  Timer? _timer;
  bool _fetching = false;
  ProviderSubscription<bool>? _running;

  SubagentStepsNotifier(this.ref, this.key) : super(null) {
    _running = ref.listen<bool>(
      subagentsFamily(key.sessionId)
          .select((agents) => agents.any((agent) => agent.childSessionId == key.childSessionId && agent.isRunning)),
      (_, running) => _follow(running),
      fireImmediately: true,
    );
  }

  void _follow(bool running) {
    if (running) {
      _timer ??= Timer.periodic(subagentStepsRefreshInterval, (_) => unawaited(_fetch()));
    } else {
      _timer?.cancel();
      _timer = null;
    }
    // Read once now, and once more when the agent settles for its last steps.
    unawaited(_fetch());
  }

  Future<void> _fetch() async {
    if (_fetching) return;
    final client = ref.read(pcpClientProvider);
    if (client == null) return;
    _fetching = true;
    try {
      final raw = await client.getSubagentEntries(key.sessionId, key.childSessionId).timeout(_subagentStepsTimeout);
      if (mounted) state = parseSessionEntries(raw);
    } catch (_) {
      // Keep the last steps; the next tick tries again.
    } finally {
      _fetching = false;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _running?.close();
    super.dispose();
  }
}

/// Steps of an agent while its row is expanded; dropped when it collapses.
final subagentStepsFamily = StateNotifierProvider.autoDispose
    .family<SubagentStepsNotifier, List<SessionEntry>?, SubagentStepsKey>(SubagentStepsNotifier.new);
