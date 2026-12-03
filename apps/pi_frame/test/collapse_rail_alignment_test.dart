import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame/app/app_shell.dart';
import 'package:pi_frame/app/desktop_chrome.dart';
import 'package:pi_frame/data/daemon/daemon_providers.dart';
import 'package:pi_frame/data/daemon/pcp_client.dart';
import 'package:pi_frame/data/layout/layout_store.dart';
import 'package:pi_frame/domain/session/session_state.dart';
import 'package:pi_frame/features/workspace/repository_workspace.dart';
import 'package:pi_frame/ui/frame_icon_action.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

// #169: the Sessions and Repository panes collapsed with a sidebar glyph but
// expanded with a caret, and the rail's expand button sat higher than the
// collapse button it replaces. Collapse and expand are now one caret pair, in
// the same FrameIconAction, at the same height.

ProviderContainer _container() => ProviderContainer(
  overrides: [
    desktopWindowLifecycleProvider.overrideWithValue(false),
    desktopChromeProvider.overrideWithValue(false),
    activeSessionIdProvider.overrideWith((ref) => 'session_1'),
    connectionStateProvider.overrideWith((ref) => Stream.value(DaemonConnectionState.connected)),
    sessionStateFamily('session_1').overrideWith(
      (ref) =>
          SessionStateNotifier('session_1', null)..state = const SessionState(sessionId: 'session_1', cwd: 'C:/repo'),
    ),
    repositoryStateProvider('session_1').overrideWith((ref) => RepositoryController('session_1', () => null)),
  ],
);

/// The FrameIconAction whose tooltip is [tooltip].
Finder _action(String tooltip) => find.byWidgetPredicate((w) => w is FrameIconAction && w.tooltip == tooltip);

IconData _glyph(WidgetTester tester, String tooltip) =>
    tester.widget<Icon>(find.descendant(of: _action(tooltip), matching: find.byType(Icon))).icon!;

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('pi_frame_rail_test_');
    LayoutStore.instance.setStorageFileForTesting(File('${tempDir.path}/layout.json'));
  });

  tearDown(() {
    LayoutStore.instance.setStorageFileForTesting(null);
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  Future<void> pumpShell(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());
    final container = _container();
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: AppShell()),
      ),
    );
    await tester.pumpAndSettle();
  }

  for (final (pane, collapse, expand) in [
    ('Sessions', 'Collapse sessions sidebar', 'Expand sessions sidebar'),
    ('Repository', 'Collapse Repository panel', 'Expand Repository panel'),
  ]) {
    testWidgets('$pane: the rail expand button matches the collapse button and sits at its height', (tester) async {
      await pumpShell(tester);

      expect(_action(collapse), findsOneWidget);
      expect(_glyph(tester, collapse), FrameIcons.caretLeft.regular);
      final collapseCentre = tester.getCenter(_action(collapse)).dy;

      await tester.tap(_action(collapse));
      await tester.pumpAndSettle();

      expect(_action(expand), findsOneWidget);
      expect(_glyph(tester, expand), FrameIcons.chevronRight.regular);
      expect(tester.getCenter(_action(expand)).dy, moreOrLessEquals(collapseCentre, epsilon: 0.5));
    });
  }
}
