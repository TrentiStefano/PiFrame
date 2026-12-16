import 'dart:async';
import 'dart:io';
import 'dart:ui' show FrameTiming;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame/app/app_shell.dart';
import 'package:pi_frame/app/desktop_chrome.dart';
import 'package:pi_frame/data/daemon/daemon_locator.dart';
import 'package:pi_frame/data/daemon/daemon_providers.dart';
import 'package:pi_frame/data/daemon/pcp_client.dart';
import 'package:pi_frame/data/layout/layout_store.dart';
import 'package:pi_frame/data/metrics/launch_timings.dart';
import 'package:pi_frame/data/metrics/launch_timings_environment.dart';
import 'package:pi_frame/data/metrics/nerd_stats_settings.dart';
import 'package:pi_frame/domain/session/session_state.dart';
import 'package:pi_frame/features/workspace/repository_workspace.dart';
import 'package:pi_frame/features/sessions_sidebar/pinned_sessions_provider.dart';
import 'package:pi_frame_protocol/pi_frame_protocol.dart';

// #227: the home-screen app reports its launch marks once per launch, and a frame summary per pane switch while
// Nerd stats is on, so a real iPhone can be measured from the daemon's log.

/// Records every command the app sends to the daemon.
class _RecordingClient extends PcpClient {
  _RecordingClient() : super(port: 1, token: 'test');

  final List<PcpCommand> sent = [];

  List<Map<String, dynamic>> get timingReports => [
    for (final command in sent)
      if (command.type == 'client.reportTimings') command.payload,
  ];

  @override
  Future<Map<String, dynamic>> sendCommand(PcpCommand command) async {
    sent.add(command);
    return {'data': <String, dynamic>{}};
  }
}

class _ColdClient extends _RecordingClient {
  final states = StreamController<DaemonConnectionState>();
  int calls = 0;

  @override
  Future<Map<String, dynamic>> listSessions({String? query, int? limit}) async {
    calls++;
    if (calls > 3) throw StateError('index unavailable');
    if (calls == 2) throw TimeoutException('daemon busy');
    return {
      'sessions': [
        {'id': 'saved', 'name': 'Saved chat', 'cwd': '/repo', 'isActive': false},
      ],
      'activeSessionIds': ['live'],
    };
  }
}

/// A Nerd stats setting that does not touch the disk.
class _NerdStats extends NerdStatsSettingsNotifier {
  _NerdStats(bool enabled) : super(storageFile: File('${Directory.systemTemp.path}/pf_no_such_dir/nerd.json')) {
    state = NerdStatsSettings(enabled: enabled);
  }
}

double _clock = 0;

/// The number of the frame the engine drew last, as `PlatformDispatcher.frameData` reports it.
int _frameNumber = 0;

final _environment = LaunchTimingsEnvironment(
  now: () => _clock += 10,
  pageMarks: () => const {'pageStart': 4, 'bootstrapDone': 800},
  displayMode: () => 'standalone',
  frameNumber: () => _frameNumber,
);

/// A frame timing as the engine reports it: frame [number] took [ms] from vsync to the end of rasterizing.
FrameTiming _frame(int number, int ms) => FrameTiming(
  vsyncStart: 0,
  buildStart: 0,
  buildFinish: 0,
  rasterStart: 0,
  rasterFinish: ms * Duration.microsecondsPerMillisecond,
  rasterFinishWallTime: ms * Duration.microsecondsPerMillisecond,
  frameNumber: number,
);

void main() {
  late Directory tempDir;

  setUp(() {
    _clock = 0;
    _frameNumber = 0;
    tempDir = Directory.systemTemp.createTempSync('pi_frame_launch_timings_test_');
    LayoutStore.instance.setStorageFileForTesting(File('${tempDir.path}/layout.json'));
  });

  tearDown(() {
    LayoutStore.instance.setStorageFileForTesting(null);
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  ({ProviderContainer container, SessionStateNotifier session}) setUpApp(
    _RecordingClient client, {
    bool sessionOpen = true,
    bool nerdStats = false,
  }) {
    final session = SessionStateNotifier('session_1', null)
      ..state = const SessionState(sessionId: 'session_1', cwd: 'C:/repo');
    final container = ProviderContainer(
      overrides: [
        desktopWindowLifecycleProvider.overrideWithValue(false),
        desktopChromeProvider.overrideWithValue(false),
        pcpClientProvider.overrideWithValue(client),
        launchTimingsEnvironmentProvider.overrideWithValue(_environment),
        nerdStatsSettingsProvider.overrideWith((ref) => _NerdStats(nerdStats)),
        connectionStateProvider.overrideWith((ref) => Stream.value(DaemonConnectionState.connected)),
        sessionListProvider.overrideWith(
          (ref) async => const [
            {'id': 'session_1', 'name': 'Phone session', 'cwd': 'C:/repo'},
          ],
        ),
        activeSessionIdProvider.overrideWith((ref) => sessionOpen ? 'session_1' : null),
        sessionStateFamily('session_1').overrideWith((ref) => session),
        repositoryStateProvider('session_1').overrideWith((ref) => RepositoryController('session_1', () => null)),
      ],
    );
    return (container: container, session: session);
  }

  Future<void> pumpPhone(WidgetTester tester, ProviderContainer container) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: AppShell()),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  Future<void> tearDownApp(WidgetTester tester, ProviderContainer container) async {
    await tester.pumpWidget(const SizedBox());
    container.dispose();
  }

  testWidgets('cold start distinguishes pending discovery from an unreachable daemon', (tester) async {
    final discovery = Completer<DaemonEndpoint?>();
    final container = ProviderContainer(
      overrides: [
        desktopWindowLifecycleProvider.overrideWithValue(false),
        desktopChromeProvider.overrideWithValue(false),
        daemonEndpointProvider.overrideWith((ref) => discovery.future),
        launchTimingsEnvironmentProvider.overrideWithValue(_environment),
      ],
    );
    await pumpPhone(tester, container);
    expect(find.text('Starting daemon…'), findsWidgets);
    expect(find.textContaining('Daemon unreachable'), findsNothing);
    discovery.complete(null);
    await tester.pump();
    await tester.pump();
    expect(find.text('Starting daemon…'), findsNothing);
    expect(find.textContaining('Daemon unreachable'), findsWidgets);
    await tearDownApp(tester, container);
  });

  testWidgets('cold start waits for the first successful list and recovers from a transient timeout', (tester) async {
    final client = _ColdClient();
    final container = ProviderContainer(
      overrides: [
        desktopWindowLifecycleProvider.overrideWithValue(false),
        desktopChromeProvider.overrideWithValue(false),
        pcpClientProvider.overrideWithValue(client),
        connectionStateProvider.overrideWith((ref) => client.states.stream),
        pinnedSessionsProvider.overrideWith((ref) => PinnedSessionsNotifier(['saved', 'live'])),
        launchTimingsEnvironmentProvider.overrideWithValue(_environment),
      ],
    );
    addTearDown(() {
      container.dispose();
      client.dispose();
      return client.states.close();
    });
    tester.view.physicalSize = const Size(1920, 1032);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: AppShell()),
      ),
    );
    client.states.add(DaemonConnectionState.authenticating);
    await tester.pump();
    await tester.pump();
    final starting = find.text('Starting daemon…').evaluate().isNotEmpty;
    expect(client.calls, 0);
    expect(container.exists(sessionStateFamily('saved')), isFalse, reason: 'startup should not attach idle pins');
    client.states.add(DaemonConnectionState.connected);
    await tester.pump();
    await tester.pump();
    expect(container.exists(sessionStateFamily('saved')), isFalse);
    await tester.pump();
    expect(client.calls, 1);
    expect(find.text('Saved chat'), findsWidgets);
    client.states.add(DaemonConnectionState.reconnecting);
    await tester.pump();
    await tester.pump();
    expect(find.text('Saved chat'), findsWidgets);
    expect(find.textContaining('Reconnecting to daemon'), findsWidgets);
    client.states.add(DaemonConnectionState.connected);
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    await tester.pump();
    expect(container.read(sessionListProvider).valueOrNull, [
      {'id': 'saved', 'name': 'Saved chat', 'cwd': '/repo', 'isActive': false},
    ]);
    expect(container.read(sessionListProvider).hasError, isFalse);
    expect(client.calls, 3);
    expect(container.exists(sessionStateFamily('live')), isTrue);
    expect(starting, isTrue);
    expect(find.text('Saved chat'), findsWidgets);
    expect(find.textContaining('Daemon unreachable'), findsNothing);
    expect(find.text('Starting daemon…'), findsNothing);
    container.invalidate(sessionListProvider);
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(container.read(sessionListProvider).hasError, isTrue);
    expect(find.textContaining('Error'), findsWidgets);
    expect(find.text('Saved chat'), findsWidgets);
    expect(client.calls, 4, reason: 'permanent errors must not be retried');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('launch metrics allow the session list to refresh when the daemon appears', (tester) async {
    final client = _RecordingClient();
    addTearDown(client.dispose);
    final endpointReady = StateProvider<bool>((ref) => false);
    final container = ProviderContainer(
      overrides: [
        pcpClientProvider.overrideWith((ref) => ref.watch(endpointReady) ? client : null),
        launchTimingsEnvironmentProvider.overrideWithValue(_environment),
      ],
    );
    addTearDown(container.dispose);
    container.listen(sessionListProvider, (_, _) {});
    container.read(launchTimingsProvider);
    await tester.pump();

    container.read(endpointReady.notifier).state = true;
    expect(() => container.read(sessionListProvider), returnsNormally);
    await tester.pump(Duration.zero);
    await tester.pump(Duration.zero);
    expect(tester.takeException(), isNull);
  });

  testWidgets('one launch report is sent when the restored session has drawn its first messages', (tester) async {
    final client = _RecordingClient();
    final app = setUpApp(client);
    await pumpPhone(tester, app.container);

    expect(client.timingReports, isEmpty, reason: 'the report waits for the session to open');

    app.session.state = const SessionState(sessionId: 'session_1', cwd: 'C:/repo', lastAppliedSeq: 7);
    await tester.pump();
    await tester.pump();

    expect(client.timingReports, hasLength(1));
    final report = client.timingReports.single;
    expect(report['report'], 'launch');
    expect(report['displayMode'], 'standalone');
    expect(report['viewport'], {'width': 390.0, 'height': 844.0, 'pixelRatio': 3.0});
    final marks = report['marks'] as Map<String, double>;
    expect(marks.keys, containsAll(['pageStart', 'bootstrapDone', 'firstFrame', 'sessionListUsable', 'sessionOpened']));
    expect(marks['pageStart'], 4);
    expect(marks['firstFrame']!, lessThanOrEqualTo(marks['sessionListUsable']!));
    expect(marks['sessionListUsable']!, lessThanOrEqualTo(marks['sessionOpened']!));

    // Later changes to the session never send a second launch report.
    app.session.state = const SessionState(sessionId: 'session_1', cwd: 'C:/repo', lastAppliedSeq: 9);
    await tester.pump();
    await tester.pump();
    expect(client.timingReports, hasLength(1));

    await tearDownApp(tester, app.container);
  });

  testWidgets('without an open session the launch report is sent once the session list is usable', (tester) async {
    final client = _RecordingClient();
    final app = setUpApp(client, sessionOpen: false);
    await pumpPhone(tester, app.container);
    await tester.pump();

    expect(client.timingReports, hasLength(1));
    final marks = client.timingReports.single['marks'] as Map<String, double>;
    expect(marks.keys, containsAll(['firstFrame', 'sessionListUsable']));
    expect(marks.containsKey('sessionOpened'), isFalse);

    await tearDownApp(tester, app.container);
  });

  // #228: tap-to-messages. Opening a session sends a `sessionOpen` summary that lasts until its first messages are
  // drawn, while Nerd stats is on.
  testWidgets('opening a session sends a sessionOpen summary that ends when its messages are drawn', (tester) async {
    for (final nerdStats in [false, true]) {
      final client = _RecordingClient();
      final app = setUpApp(client, sessionOpen: false, nerdStats: nerdStats);
      await pumpPhone(tester, app.container);

      app.container.read(activeSessionIdProvider.notifier).state = 'session_1';
      await tester.pump();
      await tester.pump();
      List<Map<String, dynamic>> opens() => [
        for (final report in client.timingReports)
          if (report['report'] == 'frames' && (report['frames'] as Map)['interaction'] == 'sessionOpen')
            report['frames'] as Map<String, dynamic>,
      ];
      expect(opens(), isEmpty, reason: 'the summary waits for the first messages');

      app.session.state = const SessionState(sessionId: 'session_1', cwd: 'C:/repo', lastAppliedSeq: 3);
      await tester.pump();
      await tester.pump();

      if (nerdStats) {
        expect(opens(), hasLength(1));
        expect(opens().single['durationMs'] as double, greaterThan(0));
      } else {
        expect(opens(), isEmpty);
      }
      await tearDownApp(tester, app.container);
    }
  });

  // #228: the sessions list subscribes to every visible row, so a tapped session usually has its messages already.
  // Its summary must still be sent, ending once those messages are drawn.
  testWidgets('opening a session whose messages are already loaded still sends a sessionOpen summary', (tester) async {
    final client = _RecordingClient();
    final app = setUpApp(client, sessionOpen: false, nerdStats: true);
    app.session.state = const SessionState(sessionId: 'session_1', cwd: 'C:/repo', lastAppliedSeq: 3);
    await pumpPhone(tester, app.container);

    app.container.read(activeSessionIdProvider.notifier).state = 'session_1';
    await tester.pump();
    await tester.pump();

    final opens = [
      for (final report in client.timingReports)
        if (report['report'] == 'frames' && (report['frames'] as Map)['interaction'] == 'sessionOpen')
          report['frames'] as Map<String, dynamic>,
    ];
    expect(opens, hasLength(1));
    expect(opens.single['durationMs'] as double, greaterThan(0));
    await tearDownApp(tester, app.container);
  });

  // #228: on the web the app drew Flutter's grey error screen at launch. A new client made the session list refresh
  // the connection state it depends on; the connection listener then read the session list in the middle of that
  // refresh ("Concurrent modification during iteration"). The real providers are kept here for that reason.
  test('a new daemon client does not break the session list while launch timings listen', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final clientSwitch = StateProvider<PcpClient?>((ref) => null);
    final container = ProviderContainer(
      overrides: [
        pcpClientProvider.overrideWith((ref) => ref.watch(clientSwitch)),
        launchTimingsEnvironmentProvider.overrideWithValue(_environment),
        nerdStatsSettingsProvider.overrideWith((ref) => _NerdStats(false)),
        activeSessionIdProvider.overrideWith((ref) => null),
      ],
    );
    container.listen(sessionListProvider, (_, _) {});
    container.read(launchTimingsProvider);
    await pumpEventQueue();

    container.read(clientSwitch.notifier).state = _RecordingClient();
    expect(() => container.read(sessionListProvider), returnsNormally);
    await pumpEventQueue();
    container.dispose();
  });

  testWidgets('a pane switch sends a frame summary only while Nerd stats is on', (tester) async {
    for (final nerdStats in [false, true]) {
      final client = _RecordingClient();
      final app = setUpApp(client, nerdStats: nerdStats);
      await pumpPhone(tester, app.container);

      await tester.tap(find.text('File').first);
      await tester.pump();
      await tester.pump(kFrameSummaryWindow);
      await tester.pump(kFrameTimingsFlushTimeout);

      final frames = [
        for (final report in client.timingReports)
          if (report['report'] == 'frames') report['frames'] as Map<String, dynamic>,
      ];
      if (nerdStats) {
        expect(frames, hasLength(1));
        expect(frames.single['interaction'], 'paneSwitch');
        expect(frames.single['dropped'], lessThanOrEqualTo(frames.single['count'] as int));
      } else {
        expect(frames, isEmpty);
      }

      await tearDownApp(tester, app.container);
    }
  });

  // #228: the engine hands frame timings over in batches (on the web, only on a frame drawn 100 ms after the last
  // batch), so they arrive after a short summary has ended. The summary waits for them and counts only its own frames.
  testWidgets('a frame summary counts its own frames when the engine delivers them late', (tester) async {
    final client = _RecordingClient();
    final app = setUpApp(client, nerdStats: true);
    await pumpPhone(tester, app.container);
    List<Map<String, dynamic>> frames() => [
      for (final report in client.timingReports)
        if (report['report'] == 'frames') report['frames'] as Map<String, dynamic>,
    ];

    _frameNumber = 10;
    await tester.tap(find.text('File').first);
    _frameNumber = 14;
    await tester.pump(kFrameSummaryWindow);
    expect(frames(), isEmpty, reason: 'the summary waits for the timings of frames 11 to 14');

    tester.binding.platformDispatcher.onReportTimings!([_frame(9, 90), _frame(11, 10), _frame(12, 40)]);
    await tester.pump();
    expect(frames(), isEmpty, reason: 'frame 14 has not been delivered yet');

    tester.binding.platformDispatcher.onReportTimings!([_frame(14, 5), _frame(15, 70)]);
    await tester.pump();
    expect(frames(), hasLength(1));
    final summary = frames().single;
    expect(summary['interaction'], 'paneSwitch');
    expect(summary['count'], 3, reason: 'frames 11, 12 and 14; not 9 or 15');
    expect(summary['dropped'], 1);
    expect(summary['worstMs'], 40);

    await tearDownApp(tester, app.container);
  });
}
