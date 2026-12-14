import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pi_frame_protocol/pi_frame_protocol.dart';

import '../../domain/session/session_state.dart';
import '../daemon/daemon_providers.dart';
import '../daemon/pcp_client.dart';
import '../runtime/app_version.dart';
import 'launch_clock_stub.dart' if (dart.library.html) 'launch_clock_web.dart';
import 'launch_timings_environment.dart';
import 'nerd_stats_settings.dart';

export 'launch_clock_stub.dart' if (dart.library.html) 'launch_clock_web.dart' show startLaunchClock;

/// How long a frame summary collects frames after an interaction starts, such as a pane switch (#227).
const kFrameSummaryWindow = Duration(milliseconds: 600);

/// How long a `sessionOpen` summary waits for the session's first messages; without them it is dropped.
const kSessionOpenTimeout = Duration(seconds: 15);

/// The frame budget when the display does not report its refresh rate: one frame at 60 Hz.
const double _defaultFrameBudgetMs = 1000 / 60;

final launchTimingsEnvironmentProvider = Provider<LaunchTimingsEnvironment>(
  (ref) => platformLaunchTimingsEnvironment(),
);

/// Reports this launch's timing marks to the daemon log once, and a frame summary per interaction while Nerd stats
/// is on (`client.reportTimings`, PCP spec 4.6). Read it once from the app shell so the first frame is marked.
final launchTimingsProvider = Provider<LaunchTimings>((ref) {
  final timings = LaunchTimings(ref);
  ref.onDispose(timings.dispose);
  return timings;
});

class LaunchTimings {
  LaunchTimings(this._ref) : _env = _ref.read(launchTimingsEnvironmentProvider) {
    SchedulerBinding.instance.addPostFrameCallback((_) => _mark('firstFrame'));
    // Listeners only schedule their work: they run while Riverpod refreshes providers, and reading the session list
    // there, while it refreshes the connection state it depends on, broke the app at launch (#228).
    _ref.listen<AsyncValue<List<Map<String, dynamic>>>>(sessionListProvider, (_, _) => _later(_checkSessionList));
    _ref.listen<AsyncValue<DaemonConnectionState>>(connectionStateProvider, (_, _) => _later(_checkSessionList));
    _ref.listen<String?>(activeSessionIdProvider, (_, id) => _later(() => _watchSession(id)), fireImmediately: true);
  }

  void _later(void Function() action) => scheduleMicrotask(() {
    if (!_disposed) action();
  });

  final Ref _ref;
  final LaunchTimingsEnvironment _env;
  final Map<String, double> _marks = {};
  bool _sent = false;
  bool _disposed = false;

  /// Whether a session was active when the session list became usable; without one, nothing waits to open.
  bool? _sessionActiveAtList;
  bool _listUsablePending = false;
  ProviderSubscription<SessionState>? _sessionWatch;
  ProviderSubscription<AsyncValue<DaemonConnectionState>>? _connectionWatch;

  String? _interaction;
  double _interactionStart = 0;
  final List<FrameTiming> _frames = [];
  Timer? _interactionTimer;
  bool _collectingFrames = false;

  /// The launch marks recorded so far, by their PCP names.
  Map<String, double> get marks => Map.unmodifiable(_marks);

  /// The session list is usable once it has loaded over a live connection.
  void _checkSessionList() {
    if (_listUsablePending || _marks.containsKey('sessionListUsable')) return;
    final list = _ref.read(sessionListProvider);
    if (!list.hasValue || list.isLoading) return;
    if (_ref.read(connectionStateProvider).valueOrNull != DaemonConnectionState.connected) return;
    _sessionActiveAtList = _ref.read(activeSessionIdProvider) != null;
    _listUsablePending = true;
    _afterFrame(() => _mark('sessionListUsable'));
  }

  /// A session is open once its first messages are drawn. That ends the launch's `sessionOpened` mark (the first
  /// time) and the `sessionOpen` summary, which measures tap-to-messages while Nerd stats is on (#228).
  void _watchSession(String? id) {
    _sessionWatch?.close();
    _sessionWatch = null;
    if (id == null) return;
    beginInteraction('sessionOpen', window: kSessionOpenTimeout, onTimeout: _dropInteraction);
    // The sessions list subscribes to its visible rows, so a tapped session often has its messages already: then the
    // summary ends once they are drawn.
    final initial = _ref.read(sessionStateFamily(id));
    if (initial.entries.isNotEmpty || initial.lastAppliedSeq > 0) {
      _afterFrame(_sessionDrawn);
      return;
    }
    // The first state after the empty one is the session's snapshot.
    _sessionWatch = _ref.listen<SessionState>(sessionStateFamily(id), (previous, next) {
      if (identical(previous, next)) return;
      _later(() {
        _sessionWatch?.close();
        _sessionWatch = null;
        _afterFrame(_sessionDrawn);
      });
    });
  }

  void _sessionDrawn() {
    _mark('sessionOpened');
    if (_interaction == 'sessionOpen') _finishInteraction();
  }

  void _afterFrame(void Function() action) {
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!_disposed) action();
    });
    SchedulerBinding.instance.ensureVisualUpdate();
  }

  void _mark(String name) {
    if (_sent || _marks.containsKey(name)) return;
    _marks[name] = _env.now();
    final listDone = _marks.containsKey('sessionListUsable');
    final sessionDone = _marks.containsKey('sessionOpened') || _sessionActiveAtList == false;
    if (_marks.containsKey('firstFrame') && listDone && sessionDone) _sendLaunch();
  }

  void _sendLaunch() {
    final client = _connectedClient();
    if (client == null) {
      _connectionWatch ??= _ref.listen<AsyncValue<DaemonConnectionState>>(connectionStateProvider, (_, next) {
        if (next.valueOrNull == DaemonConnectionState.connected) _sendLaunch();
      });
      return;
    }
    _sent = true;
    _connectionWatch?.close();
    _connectionWatch = null;
    _send(client, marks: {..._env.pageMarks(), ..._marks});
  }

  /// Starts a frame summary for [interaction], such as `paneSwitch`, if Nerd stats is on. The summary covers the
  /// frames drawn in the next [window], unless it is ended sooner; a new interaction ends the current one first.
  /// A `sessionOpen` that another interaction interrupts is dropped: its duration would not be tap-to-messages.
  void beginInteraction(String interaction, {Duration window = kFrameSummaryWindow, void Function()? onTimeout}) {
    if (_disposed || !_ref.read(nerdStatsSettingsProvider).enabled) return;
    if (_interaction == 'sessionOpen') {
      _dropInteraction();
    } else {
      _finishInteraction();
    }
    _interaction = interaction;
    _interactionStart = _env.now();
    _frames.clear();
    SchedulerBinding.instance.addTimingsCallback(_collect);
    _collectingFrames = true;
    _interactionTimer = Timer(window, onTimeout ?? _finishInteraction);
  }

  void _collect(List<FrameTiming> timings) => _frames.addAll(timings);

  void _stopCollecting() {
    _interactionTimer?.cancel();
    _interactionTimer = null;
    if (_collectingFrames) SchedulerBinding.instance.removeTimingsCallback(_collect);
    _collectingFrames = false;
  }

  void _dropInteraction() {
    _stopCollecting();
    _interaction = null;
  }

  void _finishInteraction() {
    final interaction = _interaction;
    _stopCollecting();
    _interaction = null;
    if (interaction == null) return;
    final client = _connectedClient();
    if (client == null) return;
    final refreshRate = SchedulerBinding.instance.platformDispatcher.displays.firstOrNull?.refreshRate ?? 0;
    final budgetMs = refreshRate > 0 ? 1000 / refreshRate : _defaultFrameBudgetMs;
    final spans = [for (final frame in _frames) frame.totalSpan.inMicroseconds / Duration.microsecondsPerMillisecond];
    _send(
      client,
      frames: (
        interaction: interaction,
        count: spans.length,
        dropped: spans.where((ms) => ms > budgetMs).length,
        worstMs: spans.fold(0, (worst, ms) => ms > worst ? ms : worst),
        durationMs: _env.now() - _interactionStart,
      ),
    );
  }

  PcpClient? _connectedClient() {
    final client = _ref.read(pcpClientProvider);
    if (client == null) return null;
    final state = _ref.read(connectionStateProvider).valueOrNull ?? client.state;
    return state == DaemonConnectionState.connected ? client : null;
  }

  void _send(
    PcpClient client, {
    Map<String, double>? marks,
    ({String interaction, int count, int dropped, double worstMs, double durationMs})? frames,
  }) {
    final view = SchedulerBinding.instance.platformDispatcher.implicitView;
    final ratio = view?.devicePixelRatio ?? 1;
    final size = view == null ? null : view.physicalSize / ratio;
    final command = PcpCommand.clientReportTimings(
      commandId:
          'cmd_timings_${marks != null ? 'launch' : frames!.interaction}_${DateTime.now().microsecondsSinceEpoch}',
      displayMode: _env.displayMode(),
      viewport: (width: size?.width ?? 0, height: size?.height ?? 0, pixelRatio: ratio),
      version: piFrameVersion,
      marks: marks,
      frames: frames,
    );
    // A report that does not arrive is only a missing log line; it must never surface to the user.
    unawaited(client.sendCommand(command).then<void>((_) {}, onError: (Object _) {}));
  }

  void dispose() {
    _disposed = true;
    _stopCollecting();
    _sessionWatch?.close();
    _connectionWatch?.close();
  }
}
