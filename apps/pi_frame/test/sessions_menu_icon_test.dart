import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame/data/daemon/daemon_providers.dart';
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

void main() {
  for (final (label, tokens, theme) in [
    ('light', FrameTokens.light, ThemeData.light()),
    ('dark', FrameTokens.dark, ThemeData.dark()),
  ]) {
    testWidgets('selected session keeps its regular menu icon, open actions and a single focus ring ($label)', (
      tester,
    ) async {
      final sessions = [
        {'id': 'open', 'name': 'Open Session', 'cwd': 'C:/projects/alpha'},
      ];

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            daemonEndpointProvider.overrideWith((ref) async => null),
            sessionListProvider.overrideWith((ref) => Future.value(sessions)),
            pinnedSessionsProvider.overrideWith((ref) => _TestPinnedNotifier({'open'})),
            removedReposProvider.overrideWith((ref) => _TestRemovedNotifier({})),
            activeSessionIdProvider.overrideWith((ref) => 'open'),
          ],
          child: MaterialApp(
            theme: theme.copyWith(extensions: [tokens]),
            home: const Scaffold(body: SessionsSidebar()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final menuFinder = find.byKey(const ValueKey('session-menu-open'));
      expect(menuFinder, findsAtLeastNWidgets(1));

      final icons = tester.widgetList<Icon>(find.descendant(of: menuFinder, matching: find.byType(Icon)));
      for (final icon in icons) {
        expect(icon.icon, FrameIcons.more.regular);
        expect(icon.color, tokens.displayText.withValues(alpha: 0.8));
      }
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer();
      addTearDown(mouse.removePointer);
      final point = tester.getCenter(menuFinder.first);
      await mouse.moveTo(point);
      await tester.pumpAndSettle();
      await mouse.down(point);
      await mouse.up();
      await tester.pumpAndSettle();
      expect(find.text('Delete session'), findsOneWidget);
      await mouse.down(const Offset(2, 2));
      await mouse.up();
      await tester.pumpAndSettle();
      expect(find.text('Delete session'), findsNothing);
      // A mouse dismissal leaves no ring (#276); once the keyboard is used the
      // refocused trigger shows exactly one (#240).
      expect(find.byKey(const ValueKey('frame-focus-ring')), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('frame-focus-ring')), findsOneWidget);
    });
  }
}
