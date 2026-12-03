import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame/data/daemon/daemon_providers.dart';
import 'package:pi_frame/domain/session/agent_status.dart';
import 'package:pi_frame/domain/session/session_state.dart';
import 'package:pi_frame/features/sessions_sidebar/pinned_sessions_provider.dart';
import 'package:pi_frame/features/sessions_sidebar/removed_repos_provider.dart';
import 'package:pi_frame/features/sessions_sidebar/sessions_sidebar.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

class _TestPinnedNotifier extends PinnedSessionsNotifier {
  _TestPinnedNotifier(super.initial);
}

class _TestRemovedNotifier extends RemovedReposNotifier {
  _TestRemovedNotifier(Set<String> initial) : super() {
    state = initial;
  }
}

// #171: the border marked working sessions, so a pinned session at work kept
// a border while the open session had none (its fill matched the rail).
void main() {
  for (final (label, tokens, theme) in [
    ('light', FrameTokens.light, ThemeData.light()),
    ('dark', FrameTokens.dark, ThemeData.dark()),
  ]) {
    testWidgets('only the open session has a border, working ones do not ($label)', (tester) async {
      final sessions = [
        {'id': 'open', 'name': 'Open Session', 'cwd': 'C:/projects/alpha'},
        {'id': 'busy', 'name': 'Busy Session', 'cwd': 'C:/projects/alpha', 'status': 'working'},
        {'id': 'pinned', 'name': 'Pinned Busy', 'cwd': 'C:/projects/beta'},
      ];
      SessionStateNotifier working(String id) =>
          SessionStateNotifier(id, null)
            ..state = SessionState(sessionId: id, cwd: 'C:/projects', agentStatus: AgentStatus.working, entries: []);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            daemonEndpointProvider.overrideWith((ref) async => null),
            sessionListProvider.overrideWith((ref) => Future.value(sessions)),
            pinnedSessionsProvider.overrideWith((ref) => _TestPinnedNotifier({'pinned'})),
            removedReposProvider.overrideWith((ref) => _TestRemovedNotifier({})),
            activeSessionIdProvider.overrideWith((ref) => 'open'),
            sessionStateFamily('busy').overrideWith((ref) => working('busy')),
            sessionStateFamily('pinned').overrideWith((ref) => working('pinned')),
          ],
          child: MaterialApp(
            theme: theme.copyWith(extensions: [tokens]),
            home: const Scaffold(body: SessionsSidebar()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      List<Border> bordersOf(String tileKey) => tester
          .widgetList<DecoratedBox>(
            find.descendant(of: find.byKey(ValueKey(tileKey)), matching: find.byType(DecoratedBox)),
          )
          .map((box) => box.decoration)
          .whereType<BoxDecoration>()
          .map((dec) => dec.border)
          .whereType<Border>()
          .where((border) => border.top.color.a > 0)
          .toList();

      final open = bordersOf('session-tile-C:/projects/alpha-open');
      expect(open, hasLength(1), reason: 'the open session is outlined');
      expect(open.single.top.color, tokens.accent);

      expect(
        bordersOf('session-tile-C:/projects/alpha-busy'),
        isEmpty,
        reason: 'a working session shows a spinner only',
      );
      expect(
        bordersOf('session-tile-C:/projects/beta-pinned'),
        isEmpty,
        reason: 'a pinned working session shows a spinner only',
      );
      expect(find.byKey(const ValueKey('session-working-spinner')), findsNWidgets(2));
    });
  }
}
