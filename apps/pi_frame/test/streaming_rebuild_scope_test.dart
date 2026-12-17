// A streamed reply fragment rebuilds only what shows it (#231): in the
// single-pane layout the app shell and the hidden repository and Git panes
// stay as they are, and only the pane selector's run dot and the transcript
// follow the stream.
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame/app/app_shell.dart';
import 'package:pi_frame/data/daemon/daemon_providers.dart';
import 'package:pi_frame/data/daemon/pcp_client.dart';
import 'package:pi_frame/data/theme/theme_providers.dart';
import 'package:pi_frame/domain/session/agent_status.dart';
import 'package:pi_frame/domain/session/session_state.dart';
import 'package:pi_frame/features/workspace/repository_workspace.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

const _sid = 'sess_streaming_scope';

/// Counts the builds of each widget type while it is installed.
class _BuildCounter {
  final counts = <Type, int>{};

  void install() {
    debugOnRebuildDirtyWidget = (element, _) {
      final type = element.widget.runtimeType;
      counts[type] = (counts[type] ?? 0) + 1;
    };
  }

  int of(Type type) => counts[type] ?? 0;
}

void main() {
  tearDown(() => debugOnRebuildDirtyWidget = null);

  // The iPhone 12, 18 Pro and 18 Pro Max in points, with their safe areas.
  const phones = <String, (Size, double, double)>{
    'iPhone 12': (Size(390, 844), 47, 34),
    'iPhone 18 Pro': (Size(402, 874), 62, 34),
    'iPhone 18 Pro Max': (Size(440, 956), 62, 34),
  };

  for (final MapEntry(key: phone, value: (size, top, bottom)) in phones.entries) {
    testWidgets('on the $phone a streamed fragment rebuilds neither the shell nor the hidden panes', (tester) async {
      tester.view.physicalSize = size * 3;
      tester.view.devicePixelRatio = 3;
      tester.view.padding = FakeViewPadding(top: top * 3, bottom: bottom * 3);
      addTearDown(tester.view.reset);

      final json = File('assets/themes/piframe-dark.json').readAsStringSync();
      final repo = ThemeRepository()
        ..registerThemeJson(json)
        ..setActiveTheme('piframe-dark');
      final notifier = SessionStateNotifier(_sid, null)
        ..state = const SessionState(
          sessionId: _sid,
          sessionName: 'Streaming scope',
          cwd: '/repo/mobile',
          entries: [
            SessionEntry(id: 'u1', role: 'user', text: 'First question', timestamp: 1000),
            SessionEntry(id: 'a1', role: 'assistant', text: 'First answer', timestamp: 1001),
            SessionEntry(id: 'u2', role: 'user', text: 'Second question', timestamp: 1002),
          ],
        );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            themeRepositoryProvider.overrideWithValue(repo),
            daemonEndpointProvider.overrideWith((ref) async => null),
            connectionStateProvider.overrideWith((ref) => Stream.value(DaemonConnectionState.connected)),
            activeSessionIdProvider.overrideWith((ref) => _sid),
            sessionStateFamily(_sid).overrideWith((ref) => notifier),
          ],
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: repo.activeTheme.toThemeData(),
            home: const AppShell(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      // The single-pane layout keeps the hidden panes mounted behind the chat.
      expect(find.byType(RepositoryPane, skipOffstage: false), findsOneWidget);
      expect(find.byType(GitChangesPane, skipOffstage: false), findsOneWidget);
      expect(find.byKey(const ValueKey('compact-chat-run-dot')), findsNothing);

      final counter = _BuildCounter()..install();

      // The reply starts: the first fragment lights the Chat tab's run dot.
      notifier.state = notifier.state.copyWith(agentStatus: AgentStatus.working, streamingTextBlocks: {0: 'Sec'});
      await tester.pump();
      expect(find.byKey(const ValueKey('compact-chat-run-dot')), findsOneWidget);
      expect(counter.of(AppShell), 0, reason: 'the run dot rebuilds only the Chat tab');
      // The repository pane shows the agent status (saving waits while it
      // works), so the start of the run may rebuild it once; the text may not.
      final repositoryBuilds = counter.of(RepositoryPane);
      final gitBuilds = counter.of(GitChangesPane);

      // Later fragments only grow the streamed text.
      for (final text in ['Second', 'Second ans', 'Second answer']) {
        notifier.state = notifier.state.copyWith(streamingTextBlocks: {0: text});
        await tester.pump();
      }

      expect(counter.of(AppShell), 0, reason: 'the app shell does not draw the streamed reply');
      expect(
        counter.of(RepositoryPane),
        repositoryBuilds,
        reason: 'the hidden repository pane does not draw the reply',
      );
      expect(counter.of(GitChangesPane), gitBuilds, reason: 'the hidden Git pane does not draw the reply');
      expect(find.text('Second answer', findRichText: true), findsOneWidget, reason: 'the transcript shows the stream');

      debugOnRebuildDirtyWidget = null;
      await tester.pumpWidget(const SizedBox());
    });
  }
}
