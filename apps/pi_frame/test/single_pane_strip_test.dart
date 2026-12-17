// The single-pane layout as one strip (#235, ADR 0030): sessions list, chat,
// files and the third pane, moved by taps with the panel motion tokens.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame/app/app_shell.dart';
import 'package:pi_frame/app/desktop_chrome.dart';
import 'package:pi_frame/app/single_pane_strip.dart';
import 'package:pi_frame/data/daemon/daemon_providers.dart';
import 'package:pi_frame/data/daemon/pcp_client.dart';
import 'package:pi_frame/data/layout/layout_store.dart';
import 'package:pi_frame/data/theme/theme_providers.dart';
import 'package:pi_frame/domain/session/session_state.dart';
import 'package:pi_frame/features/workspace/repository_workspace.dart';
import 'package:pi_frame/ui/motion.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

const _sessions = [
  {'id': 'sess_a', 'name': 'Alpha session', 'cwd': '/repo/app', 'lastActivityAt': 2000},
  {'id': 'sess_b', 'name': 'Beta session', 'cwd': '/repo/app', 'lastActivityAt': 1000},
];

// The iPhone 12, 18 Pro and 18 Pro Max in points, with their safe areas.
const _phones = <String, (Size, double, double)>{
  'iPhone 12': (Size(390, 844), 47, 34),
  'iPhone 18 Pro': (Size(402, 874), 62, 34),
  'iPhone 18 Pro Max': (Size(440, 956), 62, 34),
};

const _sessionsPage = ValueKey('strip-page-sessions');
const _chatPage = ValueKey('strip-page-chat');
const _filesPage = ValueKey('strip-page-repository');
const _thirdPage = ValueKey('strip-page-git');

ProviderContainer _container({String? activeId}) {
  final json = File('assets/themes/piframe-dark.json').readAsStringSync();
  final repo = ThemeRepository()
    ..registerThemeJson(json)
    ..setActiveTheme('piframe-dark');
  return ProviderContainer(
    overrides: [
      themeRepositoryProvider.overrideWithValue(repo),
      desktopWindowLifecycleProvider.overrideWithValue(false),
      desktopChromeProvider.overrideWithValue(false),
      daemonEndpointProvider.overrideWith((ref) async => null),
      connectionStateProvider.overrideWith((ref) => Stream.value(DaemonConnectionState.connected)),
      sessionListProvider.overrideWith((ref) async => _sessions),
      if (activeId != null) activeSessionIdProvider.overrideWith((ref) => activeId),
      for (final session in _sessions) ...[
        sessionStateFamily(session['id']! as String).overrideWith(
          (ref) => SessionStateNotifier(session['id']! as String, null)
            ..state = SessionState(
              sessionId: session['id']! as String,
              sessionName: session['name']! as String,
              cwd: '/repo/app',
              entries: const [SessionEntry(id: 'u1', role: 'user', text: 'Hello', timestamp: 1000)],
            ),
        ),
        repositoryStateProvider(session['id']! as String)
            .overrideWith((ref) => RepositoryController(session['id']! as String, () => null)),
      ],
    ],
  );
}

void main() {
  late Directory tempDir;
  late File layoutFile;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('pi_frame_strip_test_');
    layoutFile = File('${tempDir.path}/layout.json');
    LayoutStore.instance.setStorageFileForTesting(layoutFile);
  });

  tearDown(() {
    LayoutStore.instance.setStorageFileForTesting(null);
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  Future<ProviderContainer> pumpShell(WidgetTester tester, {String? activeId, (Size, double, double)? phone}) async {
    final (size, top, bottom) = phone ?? _phones.values.first;
    tester.view.physicalSize = size * 3;
    tester.view.devicePixelRatio = 3;
    tester.view.padding = FakeViewPadding(top: top * 3, bottom: bottom * 3);
    addTearDown(tester.view.reset);
    final container = _container(activeId: activeId);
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

  double position(WidgetTester tester) => tester.state<SinglePaneStripState>(find.byType(SinglePaneStrip)).position;

  Finder tab(String label) => find.widgetWithText(TextButton, label);

  for (final MapEntry(key: phone, value: spec) in _phones.entries) {
    testWidgets('on the $phone the strip runs sessions, chat, files, third pane, moved by taps', (tester) async {
      await pumpShell(tester, activeId: 'sess_a', phone: spec);

      // All four pages stay mounted; only the chat shows.
      for (final page in [_sessionsPage, _chatPage, _filesPage, _thirdPage]) {
        expect(find.byKey(page, skipOffstage: false), findsOneWidget);
      }
      expect(find.byKey(_chatPage), findsOneWidget);
      expect(find.byKey(_sessionsPage), findsNothing);
      expect(position(tester), 1);

      await tester.tap(tab('File'));
      await tester.pumpAndSettle();
      expect(position(tester), 2);
      expect(find.byKey(_filesPage), findsOneWidget);
      expect(find.byKey(_chatPage), findsNothing);

      await tester.tap(tab('Git Changes'));
      await tester.pumpAndSettle();
      expect(position(tester), 3);
      expect(find.byKey(_thirdPage), findsOneWidget);

      // The menu button goes back to the sessions list page, a full page.
      await tester.tap(find.byTooltip('Open sessions'));
      await tester.pumpAndSettle();
      expect(position(tester), 0);
      expect(find.byKey(_sessionsPage), findsOneWidget);
      expect(find.byType(Drawer), findsNothing);
      expect(tester.getSize(find.byKey(_sessionsPage)).width, spec.$1.width);

      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a tapped slide starts in the next frame and takes the panel motion', (tester) async {
    await pumpShell(tester, activeId: 'sess_a');

    await tester.tap(tab('File'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    expect(position(tester), greaterThan(1));
    expect(position(tester), lessThan(2));

    await tester.pump(FrameMotion.panel);
    expect(position(tester), 2);
  });

  testWidgets('a tap mid-move redirects the slide at once', (tester) async {
    await pumpShell(tester, activeId: 'sess_a');

    await tester.tap(tab('Git Changes'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    final midway = position(tester);
    expect(midway, greaterThan(1));
    expect(midway, lessThan(3));

    // Back to the chat before the move ends: the strip turns round on the next frame.
    await tester.tap(tab('Chat'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    expect(position(tester), lessThan(midway));

    await tester.pumpAndSettle();
    expect(position(tester), 1);
    expect(find.byKey(_chatPage), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('tapping a session on the sessions list page slides to its chat', (tester) async {
    final container = await pumpShell(tester);
    expect(find.byKey(_sessionsPage), findsOneWidget);

    await tester.tap(find.text('Beta session').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    expect(position(tester), greaterThan(0));

    await tester.pumpAndSettle();
    expect(container.read(activeSessionIdProvider), 'sess_b');
    expect(position(tester), 1);
    expect(find.byKey(_chatPage), findsOneWidget);
    expect(find.byKey(_sessionsPage), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('launch lands on the last open session\'s chat', (tester) async {
    layoutFile.writeAsStringSync(jsonEncode({'lastSession': 'sess_b', 'compactPane': 'git'}));
    final container = await pumpShell(tester);

    expect(container.read(activeSessionIdProvider), 'sess_b');
    expect(position(tester), 1);
    expect(find.byKey(_chatPage), findsOneWidget);
  });

  testWidgets('launch lands on the sessions list when no session was open', (tester) async {
    final container = await pumpShell(tester);

    expect(container.read(activeSessionIdProvider), isNull);
    expect(position(tester), 0);
    expect(find.byKey(_sessionsPage), findsOneWidget);
  });

  testWidgets('launch lands on the sessions list when the last session is gone', (tester) async {
    layoutFile.writeAsStringSync(jsonEncode({'lastSession': 'sess_deleted'}));
    final container = await pumpShell(tester);

    expect(container.read(activeSessionIdProvider), isNull);
    expect(find.byKey(_sessionsPage), findsOneWidget);
  });

  testWidgets('the open session is saved as the last session', (tester) async {
    final container = await pumpShell(tester);
    await tester.tap(find.text('Alpha session').first);
    await tester.pumpAndSettle();

    expect(container.read(activeSessionIdProvider), 'sess_a');
    final saved = jsonDecode(layoutFile.readAsStringSync()) as Map<String, dynamic>;
    expect(saved['lastSession'], 'sess_a');
  });

  testWidgets('every page keeps its unsaved text across moves', (tester) async {
    await pumpShell(tester, activeId: 'sess_a');

    final composerField = find.descendant(of: find.byKey(_chatPage), matching: find.byType(TextField));
    await tester.enterText(composerField.first, 'half-written steer');
    await tester.tap(find.byTooltip('Open sessions'));
    await tester.pumpAndSettle();
    final searchField = find.descendant(of: find.byKey(_sessionsPage), matching: find.byType(TextField));
    await tester.enterText(searchField.first, 'Alp');
    await tester.pump();

    await tester.tap(find.text('Alpha session').first);
    await tester.pumpAndSettle();
    await tester.tap(tab('File'));
    await tester.pumpAndSettle();
    await tester.tap(tab('Chat'));
    await tester.pumpAndSettle();

    expect(find.text('half-written steer'), findsOneWidget);
    expect(find.text('Alp', skipOffstage: false), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('from 900 px wide the sessions list stays in the drawer', (tester) async {
    tester.view.physicalSize = const Size(1100, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final container = _container(activeId: 'sess_a');
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: AppShell()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(SinglePaneStrip), findsNothing);
    await tester.tap(find.byTooltip('Open sessions'));
    await tester.pumpAndSettle();
    expect(find.byType(Drawer), findsOneWidget);
  });
}
