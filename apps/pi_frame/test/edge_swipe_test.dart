// Edge swipes in the home-screen app (#236, ADR 0030): a swipe from the left or right
// screen edge moves the single-pane strip one step, following the finger.
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame/app/app_shell.dart';
import 'package:pi_frame/app/desktop_chrome.dart';
import 'package:pi_frame/app/single_pane_strip.dart';
import 'package:pi_frame/data/daemon/daemon_providers.dart';
import 'package:pi_frame/data/daemon/pcp_client.dart';
import 'package:pi_frame/data/layout/layout_store.dart';
import 'package:pi_frame/data/metrics/launch_timings.dart';
import 'package:pi_frame/data/metrics/launch_timings_environment.dart';
import 'package:pi_frame/data/theme/theme_providers.dart';
import 'package:pi_frame/domain/session/session_state.dart';
import 'package:pi_frame/features/workspace/repository_workspace.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

const _sid = 'sess_swipe';
const _width = 390.0;
const _height = 844.0;
// Half way down the screen, inside the transcript.
const _y = 420.0;

LaunchTimingsEnvironment _environment(String displayMode) =>
    LaunchTimingsEnvironment(now: () => 0, pageMarks: () => const {}, displayMode: () => displayMode);

Future<ProviderContainer> _pumpShell(WidgetTester tester, {String displayMode = 'standalone'}) async {
  tester.view.physicalSize = const Size(_width * 3, _height * 3);
  tester.view.devicePixelRatio = 3;
  tester.view.padding = const FakeViewPadding(top: 47 * 3, bottom: 34 * 3);
  addTearDown(tester.view.reset);
  final json = File('assets/themes/piframe-dark.json').readAsStringSync();
  final repo = ThemeRepository()
    ..registerThemeJson(json)
    ..setActiveTheme('piframe-dark');
  final container = ProviderContainer(
    overrides: [
      themeRepositoryProvider.overrideWithValue(repo),
      desktopWindowLifecycleProvider.overrideWithValue(false),
      desktopChromeProvider.overrideWithValue(false),
      daemonEndpointProvider.overrideWith((ref) async => null),
      connectionStateProvider.overrideWith((ref) => Stream.value(DaemonConnectionState.connected)),
      launchTimingsEnvironmentProvider.overrideWithValue(_environment(displayMode)),
      sessionListProvider.overrideWith(
        (ref) async => const [
          {'id': _sid, 'name': 'Swipe session', 'cwd': '/repo/app', 'lastActivityAt': 1000},
        ],
      ),
      activeSessionIdProvider.overrideWith((ref) => _sid),
      sessionStateFamily(_sid).overrideWith(
        (ref) => SessionStateNotifier(_sid, null)
          ..state = const SessionState(
            sessionId: _sid,
            sessionName: 'Swipe session',
            cwd: '/repo/app',
            entries: [SessionEntry(id: 'u1', role: 'user', text: 'Hello', timestamp: 1000)],
          ),
      ),
      repositoryStateProvider(_sid).overrideWith((ref) => RepositoryController(_sid, () => null)),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(debugShowCheckedModeBanner: false, home: AppShell()),
    ),
  );
  await tester.pumpAndSettle();
  return container;
}

double _position(WidgetTester tester) => tester.state<SinglePaneStripState>(find.byType(SinglePaneStrip)).position;

/// A swipe from [start] by [dx], quick enough to be a deliberate move.
Future<void> _swipe(WidgetTester tester, Offset start, double dx) async {
  await tester.timedDragFrom(start, Offset(dx, 0), const Duration(milliseconds: 300));
  await tester.pumpAndSettle();
}

const _leftEdge = Offset(4, _y);
const _rightEdge = Offset(_width - 4, _y);

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('pi_frame_swipe_test_');
    LayoutStore.instance.setStorageFileForTesting(File('${tempDir.path}/layout.json'));
  });

  tearDown(() {
    LayoutStore.instance.setStorageFileForTesting(null);
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  testWidgets('right and left edge swipes move one step along the strip', (tester) async {
    await _pumpShell(tester);
    expect(_position(tester), 1);

    await _swipe(tester, _rightEdge, -260);
    expect(_position(tester), 2, reason: 'right edge: forward to the files');
    await _swipe(tester, _rightEdge, -260);
    expect(_position(tester), 3, reason: 'right edge again: the third pane');
    await _swipe(tester, _rightEdge, -260);
    expect(_position(tester), 3, reason: 'the last page has nothing after it');

    await _swipe(tester, _leftEdge, 260);
    expect(_position(tester), 2, reason: 'left edge: one step back');
    await _swipe(tester, _leftEdge, 260);
    await _swipe(tester, _leftEdge, 260);
    expect(_position(tester), 0, reason: 'back to the sessions list page');
    expect(find.byKey(const ValueKey('strip-page-sessions')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the page follows the finger', (tester) async {
    await _pumpShell(tester);

    final gesture = await tester.startGesture(_leftEdge);
    await gesture.moveBy(const Offset(20, 0));
    await gesture.moveBy(const Offset(_width / 4 - 20, 0));
    await tester.pump();
    expect(_position(tester), closeTo(0.75, 0.02));

    await gesture.moveBy(const Offset(_width / 4, 0));
    await tester.pump();
    expect(_position(tester), closeTo(0.5, 0.02));
    await gesture.up();
    await tester.pumpAndSettle();
  });

  testWidgets('a slow release before half way springs back', (tester) async {
    await _pumpShell(tester);

    await tester.timedDragFrom(_leftEdge, const Offset(_width * 0.35, 0), const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(_position(tester), 1);
    expect(find.byKey(const ValueKey('strip-page-chat')), findsOneWidget);
  });

  testWidgets('a quick flick completes the move even before half way', (tester) async {
    await _pumpShell(tester);

    await tester.flingFrom(_leftEdge, const Offset(_width * 0.2, 0), 1500);
    await tester.pumpAndSettle();
    expect(_position(tester), 0);
  });

  testWidgets('a horizontal drag away from the edges does not move the strip', (tester) async {
    await _pumpShell(tester);

    await _swipe(tester, const Offset(_width / 2, _y), 180);
    expect(_position(tester), 1);
    await _swipe(tester, const Offset(60, _y), 250);
    expect(_position(tester), 1);
  });

  testWidgets('a mouse drag from the edge does not move the strip', (tester) async {
    await _pumpShell(tester);

    await tester.dragFrom(_leftEdge, const Offset(260, 0), kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(_position(tester), 1);
  });

  testWidgets('edge swipes are off outside the home-screen app', (tester) async {
    await _pumpShell(tester, displayMode: 'browser');

    await _swipe(tester, _leftEdge, 260);
    expect(_position(tester), 1);
    await _swipe(tester, _rightEdge, -260);
    expect(_position(tester), 1);
  });

  testWidgets('edge swipes are off while a dialog is open', (tester) async {
    await _pumpShell(tester);

    showDialog<void>(
      context: tester.element(find.byType(SinglePaneStrip)),
      builder: (_) => const AlertDialog(content: Text('Covering dialog')),
    );
    await tester.pumpAndSettle();
    await _swipe(tester, _leftEdge, 260);
    expect(_position(tester), 1);
  });

  testWidgets('edge swipes are off while an anchored menu is open', (tester) async {
    await _pumpShell(tester);

    await tester.tap(find.byKey(const ValueKey('composer-attach-popup-btn')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('attach-option-repo')), findsOneWidget);
    await _swipe(tester, _leftEdge, 260);
    expect(_position(tester), 1);
  });

  testWidgets('edge swipes are off while the context panel is open, which closes by a drag to its edge', (
    tester,
  ) async {
    await _pumpShell(tester);
    ScaffoldState scaffold() => tester.state<ScaffoldState>(find.byType(Scaffold).first);

    Future<void> openPanel() async {
      await tester.tap(find.byKey(const ValueKey('shell-context-drawer-button')));
      await tester.pumpAndSettle();
      expect(scaffold().isEndDrawerOpen, isTrue);
    }

    // A drag on the panel toward the right edge closes it. It starts on the panel's heading:
    // controls such as the context window slider keep their own horizontal drags.
    await openPanel();
    final panel = tester.getRect(find.byType(Drawer));
    await _swipe(tester, Offset(panel.left + 40, 120), 300);
    expect(scaffold().isEndDrawerOpen, isFalse, reason: 'dragged toward the right edge, the panel closes');
    expect(_position(tester), 1);

    // A swipe from the left screen edge, over the dimmed chat, moves the panel, not the strip.
    await openPanel();
    await _swipe(tester, _leftEdge, 260);
    expect(_position(tester), 1, reason: 'the strip does not move under the panel');
    expect(scaffold().isEndDrawerOpen, isFalse);

    // The right edge no longer drags the panel open: in the home-screen app it moves the strip.
    await _swipe(tester, _rightEdge, -260);
    expect(scaffold().isEndDrawerOpen, isFalse);
    expect(_position(tester), 2);
  });

  testWidgets('a swipe from the focused composer closes the keyboard only when it completes', (tester) async {
    await _pumpShell(tester);
    final field = find.descendant(of: find.byKey(const ValueKey('strip-page-chat')), matching: find.byType(TextField));
    await tester.tap(field.first);
    await tester.enterText(field.first, 'draft in progress');
    await tester.pump();
    FocusNode? focus() => FocusManager.instance.primaryFocus;
    final composerFocus = focus();
    expect(composerFocus?.hasFocus, isTrue);

    // A swipe released early springs back and leaves the keyboard up.
    await tester.timedDragFrom(_leftEdge, const Offset(_width * 0.3, 0), const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(_position(tester), 1);
    expect(composerFocus?.hasFocus, isTrue);

    // A completed swipe closes it.
    await _swipe(tester, _rightEdge, -260);
    expect(_position(tester), 2);
    expect(composerFocus?.hasFocus, isFalse);

    // The draft is still there on the way back.
    await _swipe(tester, _leftEdge, 260);
    expect(find.text('draft in progress'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
