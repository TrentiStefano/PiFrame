// Opening a session (#233, spec #226): a quiet loading state until the first snapshot, cached messages at once on a
// reopen, no open-time request before the messages are drawn, and the repository and third panes mounted after them.
import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame/app/app_shell.dart';
import 'package:pi_frame/app/desktop_chrome.dart';
import 'package:pi_frame/data/daemon/daemon_providers.dart';
import 'package:pi_frame/data/daemon/pcp_client.dart';
import 'package:pi_frame/data/metrics/launch_timings.dart';
import 'package:pi_frame/data/metrics/launch_timings_environment.dart';
import 'package:pi_frame/data/theme/theme_providers.dart';
import 'package:pi_frame/features/transcript/empty_chat_view.dart';
import 'package:pi_frame/features/transcript/session_opening.dart';
import 'package:pi_frame/features/workspace/repository_workspace.dart';
import 'package:pi_frame_protocol/pi_frame_protocol.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

const _first = 'sess_open_a';
const _second = 'sess_open_b';

/// A daemon whose snapshots the test sends by hand. It answers every command at once and records, per command,
/// whether the chat already showed the session's messages when the command was sent.
class _OpenClient extends PcpClient {
  _OpenClient() : super(port: 0, token: 'test');

  final _snapshots = <String, StreamController<PcpSnapshot>>{};
  final sent = <({String type, bool messagesDrawn})>[];

  StreamController<PcpSnapshot> _stream(String sessionId) =>
      _snapshots.putIfAbsent(sessionId, StreamController<PcpSnapshot>.broadcast);

  @override
  Stream<PcpSnapshot> snapshots(String sessionId) => _stream(sessionId).stream;

  @override
  Stream<PcpEvent> events(String sessionId) => const Stream.empty();

  @override
  void attach(String sessionId, {int? lastSeq}) {}

  @override
  Future<Map<String, dynamic>> sendCommand(PcpCommand command) async {
    // A daemon-wide request names no session: it counts as early until the opening session's messages show.
    final session = command.sessionId == '@daemon' ? _first : command.sessionId;
    sent.add((type: command.type, messagesDrawn: find.text('Hello from $session').evaluate().isNotEmpty));
    return const {};
  }

  void sendSnapshot(String sessionId) => _stream(sessionId).add(
    PcpSnapshot(
      protocol: 1,
      id: 'snapshot_$sessionId',
      ts: 1,
      sessionId: sessionId,
      seq: 1,
      payload: {
        'session': {'name': 'Session $sessionId', 'cwd': '/repo/app'},
        'transcript': {
          'entries': [
            {
              'type': 'message',
              'id': 'u_$sessionId',
              'timestamp': '2026-01-01T00:00:00Z',
              'message': {'role': 'user', 'content': 'Hello from $sessionId'},
            },
          ],
        },
      },
    ),
  );

  @override
  void dispose() {
    for (final stream in _snapshots.values) {
      unawaited(stream.close());
    }
    super.dispose();
  }
}

Future<(ProviderContainer, _OpenClient)> _pumpShell(WidgetTester tester, {bool reduceMotion = false}) async {
  tester.view.physicalSize = const Size(390 * 3, 844 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final json = File('assets/themes/piframe-dark.json').readAsStringSync();
  final repo = ThemeRepository()
    ..registerThemeJson(json)
    ..setActiveTheme('piframe-dark');
  final client = _OpenClient();
  final container = ProviderContainer(
    overrides: [
      themeRepositoryProvider.overrideWithValue(repo),
      desktopWindowLifecycleProvider.overrideWithValue(false),
      desktopChromeProvider.overrideWithValue(false),
      daemonEndpointProvider.overrideWith((ref) async => null),
      pcpClientProvider.overrideWithValue(client),
      connectionStateProvider.overrideWith((ref) => Stream.value(DaemonConnectionState.connected)),
      launchTimingsEnvironmentProvider.overrideWithValue(
        LaunchTimingsEnvironment(now: () => 0, pageMarks: () => const {}, displayMode: () => 'standalone'),
      ),
      sessionListProvider.overrideWith(
        (ref) async => const [
          {'id': _first, 'name': 'First session', 'cwd': '/repo/app', 'lastActivityAt': 2000},
          {'id': _second, 'name': 'Second session', 'cwd': '/repo/app', 'lastActivityAt': 1000},
        ],
      ),
      activeSessionIdProvider.overrideWith((ref) => _first),
      for (final id in [_first, _second])
        repositoryStateProvider(id).overrideWith((ref) => RepositoryController(id, () => null)),
    ],
  );
  addTearDown(() {
    container.dispose();
    client.dispose();
  });
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MediaQuery(
        data: MediaQueryData(size: const Size(390, 844), disableAnimations: reduceMotion),
        child: const MaterialApp(debugShowCheckedModeBanner: false, home: AppShell()),
      ),
    ),
  );
  // The loading state pulses for as long as the snapshot is on its way, so settling would never end.
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
  return (container, client);
}

double _pulseOpacity(WidgetTester tester) =>
    tester.widget<FadeTransition>(find.byKey(const ValueKey('session-opening-pulse'))).opacity.value;

/// Pumps until the loading state is gone and every deferred step has run.
Future<void> _settleOpen(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  testWidgets('before the snapshot the chat shows the loading state, not the empty chat; the snapshot replaces it', (
    tester,
  ) async {
    final (_, client) = await _pumpShell(tester);
    expect(find.byType(SessionOpening), findsOneWidget);
    expect(find.byKey(const ValueKey('session-opening-title')), findsOneWidget);
    expect(find.text('First session'), findsWidgets);
    expect(find.byType(EmptyChatView), findsNothing);

    final first = _pulseOpacity(tester);
    await tester.pump(const Duration(milliseconds: 300));
    expect(_pulseOpacity(tester), isNot(first), reason: 'the rows pulse');

    client.sendSnapshot(_first);
    await _settleOpen(tester);
    expect(find.byType(SessionOpening), findsNothing);
    expect(find.byType(EmptyChatView), findsNothing);
    expect(find.text('Hello from $_first'), findsOneWidget);
  });

  testWidgets('with reduced motion the loading state holds still', (tester) async {
    await _pumpShell(tester, reduceMotion: true);
    expect(find.byType(SessionOpening), findsOneWidget);
    final first = _pulseOpacity(tester);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    expect(_pulseOpacity(tester), first);
  });

  testWidgets('a session opened earlier in this launch shows its messages at once', (tester) async {
    final (container, client) = await _pumpShell(tester);
    client.sendSnapshot(_first);
    await _settleOpen(tester);

    container.read(activeSessionIdProvider.notifier).state = _second;
    await tester.pump();
    expect(find.byType(SessionOpening), findsOneWidget);
    client.sendSnapshot(_second);
    await _settleOpen(tester);
    expect(find.text('Hello from $_second'), findsOneWidget);

    container.read(activeSessionIdProvider.notifier).state = _first;
    await tester.pump();
    expect(find.byType(SessionOpening), findsNothing, reason: 'no loading state on a reopen');
    expect(find.text('Hello from $_first'), findsOneWidget, reason: 'the first frame shows the cached messages');
  });

  testWidgets('no open-time request is sent before the chat draws its first messages', (tester) async {
    final (_, client) = await _pumpShell(tester);
    expect(client.sent, isEmpty, reason: 'nothing is asked while the snapshot is on its way');

    client.sendSnapshot(_first);
    await _settleOpen(tester);
    expect(
      client.sent.map((command) => command.type),
      containsAll(['agent.getCommands', 'agent.getModels', 'session.getStats', 'session.getPins']),
    );
    // The launch report is not a session request: it goes out once the frames it measures are drawn.
    final early = client.sent
        .where((command) => !command.messagesDrawn && command.type != 'client.reportTimings')
        .map((command) => command.type)
        .toList();
    expect(early, isEmpty, reason: 'every request waits for the messages');
  });

  testWidgets('the repository and third panes mount after the first messages and then keep their state', (
    tester,
  ) async {
    final (_, client) = await _pumpShell(tester);
    expect(find.byType(RepositoryPane, skipOffstage: false), findsNothing);
    expect(find.byType(GitChangesPane, skipOffstage: false), findsNothing);

    client.sendSnapshot(_first);
    await _settleOpen(tester);
    expect(find.byType(RepositoryPane, skipOffstage: false), findsOneWidget);
    expect(find.byType(GitChangesPane, skipOffstage: false), findsOneWidget);
    final repository = tester.state(find.byType(RepositoryPane, skipOffstage: false));
    final git = tester.state(find.byType(GitChangesPane, skipOffstage: false));

    await tester.tap(find.widgetWithText(TextButton, 'File'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Chat'));
    await tester.pumpAndSettle();
    expect(tester.state(find.byType(RepositoryPane, skipOffstage: false)), same(repository));
    expect(tester.state(find.byType(GitChangesPane, skipOffstage: false)), same(git));
  });
}
