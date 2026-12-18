import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame/app/app_shell.dart';
import 'package:pi_frame/app/desktop_chrome.dart';
import 'package:pi_frame/app/focus_regions.dart';
import 'package:pi_frame/features/composer/composer.dart';
import 'package:pi_frame/data/daemon/daemon_providers.dart';
import 'package:pi_frame/data/daemon/pcp_client.dart';
import 'package:pi_frame/data/layout/layout_store.dart';
import 'package:pi_frame/domain/session/session_state.dart';
import 'package:pi_frame/features/transcript/chat_search_provider.dart';
import 'package:pi_frame/features/transcript/transcript_selection.dart';
import 'package:pi_frame/features/workspace/repository_workspace.dart';

ProviderContainer _container({
  List<String> sessionIds = const ['session_1'],
  bool withClient = false,
  List<Map<String, dynamic>>? sessions,
}) => ProviderContainer(
  overrides: [
    desktopWindowLifecycleProvider.overrideWithValue(false),
    desktopChromeProvider.overrideWithValue(false),
    activeSessionIdProvider.overrideWith((ref) => sessionIds.first),
    connectionStateProvider.overrideWith((ref) => Stream.value(DaemonConnectionState.connected)),
    if (withClient) pcpClientProvider.overrideWithValue(PcpClient(port: 1, token: 'test')),
    sessionListProvider.overrideWith((ref) async => sessions ?? const []),
    for (final id in sessionIds) ...[
      sessionStateFamily(id)
          .overrideWith((ref) => SessionStateNotifier(id, null)..state = SessionState(sessionId: id, cwd: 'C:/repo')),
      repositoryStateProvider(id).overrideWith((ref) => RepositoryController(id, () => null)),
    ],
  ],
);

void main() {
  late Directory tempDir;
  late File layoutFile;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('pi_frame_shortcuts_test_');
    layoutFile = File('${tempDir.path}/layout.json');
    LayoutStore.instance.setStorageFileForTesting(layoutFile);
  });

  tearDown(() {
    LayoutStore.instance.setStorageFileForTesting(null);
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  Future<void> pumpShell(WidgetTester tester, ProviderContainer container, {double width = 1920}) async {
    tester.view.physicalSize = Size(width, 1080);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: AppShell()),
      ),
    );
    // Bounded pumps: a disconnected client keeps an indicator animating forever.
    await tester.pump(const Duration(milliseconds: 500));
  }

  /// Presses [key] with [modifier] held, as one chord.
  Future<void> press(
    WidgetTester tester,
    LogicalKeyboardKey key, {
    LogicalKeyboardKey modifier = LogicalKeyboardKey.controlLeft,
    bool shift = false,
  }) async {
    await tester.sendKeyDownEvent(modifier);
    if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(key);
    if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(modifier);
    await tester.pump(const Duration(milliseconds: 500));
  }

  testWidgets('Ctrl+N opens the new session chooser', (tester) async {
    final container = _container(withClient: true);
    addTearDown(container.dispose);
    await pumpShell(tester, container);
    expect(find.byType(AlertDialog), findsNothing);

    await press(tester, LogicalKeyboardKey.keyN);

    // The chooser is the new-session FrameDialog (a Dialog), not an AlertDialog.
    expect(find.byType(Dialog), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Cmd+N also opens the new session chooser', (tester) async {
    final container = _container(withClient: true);
    addTearDown(container.dispose);
    await pumpShell(tester, container);

    await press(tester, LogicalKeyboardKey.keyN, modifier: LogicalKeyboardKey.metaLeft);

    expect(find.byType(Dialog), findsOneWidget);
  });

  testWidgets('Ctrl+F opens the chat search bar when focus is in the chat pane', (tester) async {
    final container = _container();
    addTearDown(container.dispose);
    await pumpShell(tester, container);

    await press(tester, LogicalKeyboardKey.digit3);
    await press(tester, LogicalKeyboardKey.keyF);

    expect(container.read(chatSearchProvider).isOpenFor('session_1'), isTrue);
    expect(find.byKey(const ValueKey('chat-search-bar')), findsOneWidget);
  });

  testWidgets('Ctrl+F leaves other panes to their own keys', (tester) async {
    final container = _container();
    addTearDown(container.dispose);
    await pumpShell(tester, container);

    await press(tester, LogicalKeyboardKey.digit1);
    await press(tester, LogicalKeyboardKey.keyF);

    expect(container.read(chatSearchProvider).open, isFalse);
  });

  /// The region of the focus-region marker that holds the keyboard focus, or null.
  FocusRegion? focusedRegion() {
    final context = FocusManager.instance.primaryFocus?.context;
    return context?.findAncestorWidgetOfExactType<FocusRegionMarker>()?.region;
  }

  /// Moves the mouse pointer to [at] without pressing, as a desktop user does.
  Future<void> hoverAt(WidgetTester tester, Offset at) async {
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(at);
    await tester.pump(const Duration(milliseconds: 500));
  }

  testWidgets('Ctrl+F opens chat search after a press on transcript text that takes no focus', (tester) async {
    final container = _container();
    addTearDown(container.dispose);
    await pumpShell(tester, container);
    await press(tester, LogicalKeyboardKey.digit1);
    expect(focusedRegion(), FocusRegion.sessions);

    await tester.tapAt(tester.getCenter(find.byKey(const ValueKey('transcript_session_1'))));
    await tester.pump(const Duration(milliseconds: 500));
    await press(tester, LogicalKeyboardKey.keyF);

    expect(container.read(chatSearchProvider).isOpenFor('session_1'), isTrue);
  });

  testWidgets('Ctrl+F opens chat search while the pointer rests over the chat pane', (tester) async {
    final container = _container();
    addTearDown(container.dispose);
    await pumpShell(tester, container);
    await press(tester, LogicalKeyboardKey.digit1);

    await hoverAt(tester, tester.getCenter(find.byType(Composer)));
    await press(tester, LogicalKeyboardKey.keyF);

    expect(container.read(chatSearchProvider).isOpenFor('session_1'), isTrue);
  });

  testWidgets('Ctrl+F does not open chat search for a press on the sessions rail', (tester) async {
    final container = _container();
    addTearDown(container.dispose);
    await pumpShell(tester, container);

    await press(tester, LogicalKeyboardKey.digit1);
    await tester.tapAt(tester.getCenter(find.byKey(const ValueKey('sessions-sidebar-pane'))));
    await tester.pump(const Duration(milliseconds: 500));
    await press(tester, LogicalKeyboardKey.keyF);

    expect(container.read(chatSearchProvider).open, isFalse);
  });

  testWidgets('Ctrl+F keeps the repository pane find while the pointer is over the chat pane', (tester) async {
    final container = _container();
    addTearDown(container.dispose);
    await pumpShell(tester, container);
    await press(tester, LogicalKeyboardKey.digit2);
    expect(focusedRegion(), FocusRegion.repository);

    await hoverAt(tester, tester.getCenter(find.byType(Composer)));
    await press(tester, LogicalKeyboardKey.keyF);

    expect(container.read(chatSearchProvider).open, isFalse);
  });

  testWidgets('Ctrl+F in the single-pane layout opens chat search when the chat pane is on screen', (tester) async {
    final container = _container();
    addTearDown(container.dispose);
    await pumpShell(tester, container, width: 800);
    expect(find.byKey(const ValueKey('sessions-sidebar-pane')), findsNothing);

    await press(tester, LogicalKeyboardKey.keyF);

    expect(container.read(chatSearchProvider).isOpenFor('session_1'), isTrue);
  });

  testWidgets('Ctrl+F with the bar open moves the focus back to its field', (tester) async {
    final container = _container();
    addTearDown(container.dispose);
    await pumpShell(tester, container);
    await press(tester, LogicalKeyboardKey.digit3);
    await press(tester, LogicalKeyboardKey.keyF);
    await press(tester, LogicalKeyboardKey.digit1);
    await hoverAt(tester, tester.getCenter(find.byType(Composer)));
    expect(focusedRegion(), FocusRegion.sessions);

    await press(tester, LogicalKeyboardKey.keyF);

    expect(FocusManager.instance.primaryFocus?.debugLabel, 'chat-search-field');
  });

  testWidgets('Ctrl+F starts the query with a single-line text selected in the transcript', (tester) async {
    final container = _container();
    addTearDown(container.dispose);
    await pumpShell(tester, container);
    container.read(transcriptSelectedTextProvider.notifier).state = 'needle';

    await press(tester, LogicalKeyboardKey.digit3);
    await press(tester, LogicalKeyboardKey.keyF);

    expect(container.read(chatSearchProvider).query, 'needle');
  });

  testWidgets('Ctrl+F keeps the query when the transcript selection spans lines', (tester) async {
    final container = _container();
    addTearDown(container.dispose);
    await pumpShell(tester, container);
    await press(tester, LogicalKeyboardKey.digit3);
    await press(tester, LogicalKeyboardKey.keyF);
    container.read(chatSearchProvider.notifier).setQuery('keep');
    container.read(transcriptSelectedTextProvider.notifier).state = null;

    await press(tester, LogicalKeyboardKey.keyF);

    expect(container.read(chatSearchProvider).query, 'keep');
  });

  testWidgets('Ctrl+, opens settings', (tester) async {
    final container = _container();
    addTearDown(container.dispose);
    await pumpShell(tester, container);
    expect(container.read(showSettingsProvider), isFalse);

    await press(tester, LogicalKeyboardKey.comma);

    expect(container.read(showSettingsProvider), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Ctrl+B hides and shows the docked sessions rail', (tester) async {
    final container = _container();
    addTearDown(container.dispose);
    await pumpShell(tester, container);
    final rail = find.byKey(const ValueKey('sessions-sidebar-pane'));
    expect(rail, findsOneWidget);

    await press(tester, LogicalKeyboardKey.keyB);
    expect(rail, findsNothing);
    expect((jsonDecode(layoutFile.readAsStringSync()) as Map)['sidebarCollapsed'], isTrue);

    await press(tester, LogicalKeyboardKey.keyB);
    expect(rail, findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Ctrl+Shift+B keeps its side conversation meaning, not the rail', (tester) async {
    final container = _container();
    addTearDown(container.dispose);
    await pumpShell(tester, container);

    await press(tester, LogicalKeyboardKey.keyB, shift: true);

    expect(find.byKey(const ValueKey('sessions-sidebar-pane')), findsOneWidget);
  });

  testWidgets('Ctrl+Tab switches to the previously active session', (tester) async {
    final sessions = [
      {'id': 'session_1'},
      {'id': 'session_2'},
    ];
    final container = _container(sessionIds: const ['session_1', 'session_2'], sessions: sessions);
    addTearDown(container.dispose);
    await pumpShell(tester, container);

    container.read(activeSessionIdProvider.notifier).state = 'session_2';
    await tester.pump(const Duration(milliseconds: 500));
    expect(container.read(activeSessionIdProvider), 'session_2');

    await press(tester, LogicalKeyboardKey.tab);
    expect(container.read(activeSessionIdProvider), 'session_1');

    await press(tester, LogicalKeyboardKey.tab);
    expect(container.read(activeSessionIdProvider), 'session_2');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Ctrl+Tab does nothing when the previous session is gone', (tester) async {
    final container = _container(
      sessionIds: const ['session_1', 'session_2'],
      sessions: [
        {'id': 'session_2'},
      ],
    );
    addTearDown(container.dispose);
    await pumpShell(tester, container);

    container.read(activeSessionIdProvider.notifier).state = 'session_2';
    await tester.pump(const Duration(milliseconds: 500));
    await press(tester, LogicalKeyboardKey.tab);

    expect(container.read(activeSessionIdProvider), 'session_2');
  });
}
