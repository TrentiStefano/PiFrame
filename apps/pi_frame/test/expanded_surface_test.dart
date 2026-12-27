import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame/app/app_shell.dart';
import 'package:pi_frame/app/desktop_chrome.dart';
import 'package:pi_frame/data/daemon/daemon_providers.dart';
import 'package:pi_frame/data/daemon/pcp_client.dart';
import 'package:pi_frame/data/layout/layout_store.dart';
import 'package:pi_frame/data/platform/home_screen_app.dart';
import 'package:pi_frame/data/theme/theme_providers.dart';
import 'package:pi_frame/domain/session/session_reducer.dart';
import 'package:pi_frame/domain/session/session_state.dart';
import 'package:pi_frame/features/transcript/transcript_view.dart';
import 'package:pi_frame/features/workspace/repository_workspace.dart';
import 'package:pi_frame/main.dart';
import 'package:pi_frame_protocol/pi_frame_protocol.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

class _Files extends PcpClient {
  _Files() : super(port: 0, token: 'test');

  @override
  Future<Map<String, dynamic>> listWorkspaceFiles(String sessionId, {String? folder}) async => {
    'rootPath': '/repo',
    'files': <Map<String, dynamic>>[],
  };

  @override
  Future<Map<String, dynamic>> readWorkspaceFile(String sessionId, String path, {String? folder}) async => {
    'content': 'class Queue {}',
    'revision': 'r1',
  };
}

class _Session extends SessionStateNotifier {
  _Session(String id) : super(id, null);
  final sent = <String>[];

  @override
  Future<void> submitSurface(String message, Map<String, dynamic> data, {String? streamingBehavior}) async =>
      sent.add(message);
}

Map<String, dynamic> _plan({String text = 'Eight requests wait.', int lines = 0}) => {
  'schemaVersion': 1,
  'title': 'Queue plan',
  'alternative': text,
  'message': {
    'version': '1.0',
    'createSurface': {
      'surfaceId': 'plan',
      'catalogId': 'piframe:1',
      'components': [
        {
          'id': 'root',
          'component': 'Column',
          'children': ['owner', 'tabs', 'more', 'queues', 'load', 'send', for (var i = 0; i < lines; i++) 'line$i'],
        },
        for (var i = 0; i < lines; i++) {'id': 'line$i', 'component': 'Text', 'text': 'Request $i waits.'},
        {
          'id': 'owner',
          'component': 'TextField',
          'label': 'Owner',
          'value': 'Ada',
          'required': true,
          'maxLength': 40,
          'disabled': false,
        },
        {
          'id': 'tabs',
          'component': 'Tabs',
          'tabs': [
            {'label': 'First', 'child': 'first'},
            {'label': 'Second', 'child': 'second'},
          ],
        },
        {'id': 'first', 'component': 'Text', 'text': 'First page'},
        {'id': 'second', 'component': 'Text', 'text': 'Second page'},
        {'id': 'more', 'component': 'Disclosure', 'label': 'Details', 'child': 'detail'},
        {'id': 'detail', 'component': 'Text', 'text': 'Hidden detail'},
        {
          'id': 'queues',
          'component': 'Table',
          'columns': [
            {'label': 'Queue', 'kind': 'text', 'total': false},
          ],
          'rows': [
            {
              'id': 'mail',
              'cells': ['mail'],
            },
            {
              'id': 'sync',
              'cells': ['sync'],
            },
          ],
        },
        _loadChart(),
        {
          'id': 'send',
          'component': 'Button',
          'label': 'Send plan',
          'action': {'type': 'submit', 'intent': 'Apply the plan'},
          'disabled': false,
        },
      ],
    },
  },
};

/// The bar chart of the shared fixtures, under a short ID.
Map<String, dynamic> _loadChart() {
  final fixtures =
      jsonDecode(File('../../packages/pcp-spec/fixtures/surfaces.json').readAsStringSync()) as Map<String, dynamic>;
  final message = (fixtures['charts'] as Map)['message'] as Map;
  final components = ((message['createSurface'] as Map)['components'] as List).cast<Map<String, dynamic>>();
  return {...components.firstWhere((component) => component['component'] == 'Chart'), 'id': 'load'};
}

class _Chat {
  _Chat([this.id = 'a']) : session = _Session(id) {
    state = SessionState(sessionId: id, cwd: '/repo');
    session.state = state;
  }

  final String id;
  final _Session session;
  late SessionState state;
  var _calls = 0;

  void receive(String type, [Map<String, dynamic> payload = const {}]) {
    state = reduceSessionState(
      state,
      PcpCodec.decodeEvent({'type': type, 'ts': 1000, 'seq': state.lastAppliedSeq + 1, 'payload': payload}),
    );
    session.state = state;
  }

  void publish({String name = 'ui_render', required Map<String, dynamic> definition, int revision = 1}) {
    final call = 'call-${_calls++}';
    final args = name == 'ui_render' ? definition : {'surfaceId': 'plan', 'baseRevision': revision - 1};
    receive('run.started');
    receive('message.completed', {
      'message': {'id': 'ask-$call', 'role': 'user', 'content': 'Ask $call'},
    });
    receive('message.completed', {
      'message': {
        'id': 'assistant-$call',
        'role': 'assistant',
        'content': [
          {'type': 'toolCall', 'id': call, 'name': name, 'arguments': args},
        ],
      },
    });
    receive('tool.started', {'toolCallId': call, 'toolName': name, 'args': args});
    receive('tool.completed', {
      'toolCallId': call,
      'toolName': name,
      'isError': false,
      'result': {
        'content': [
          {'type': 'text', 'text': 'Queue plan'},
        ],
        'details': {'revision': revision, 'definition': definition},
      },
    });
    receive('run.settled');
  }
}

final _pane = find.byKey(const ValueKey('expanded-surface'));
final _expand = find.byKey(const ValueKey('surface-expand-plan'));
final _close = find.byKey(const ValueKey('expanded-surface-close'));
final _fullscreen = find.byKey(const ValueKey('expanded-surface-fullscreen'));
final _sessions = StateProvider<List<Map<String, dynamic>>>(
  (ref) => [
    {'id': 'a', 'cwd': '/repo'},
    {'id': 'b', 'cwd': '/repo'},
  ],
);

void main() {
  late Directory temp;
  late File layout;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('pi_frame_expanded_test_');
    layout = File('${temp.path}/layout.json');
    LayoutStore.instance.setStorageFileForTesting(layout);
  });
  tearDown(() {
    LayoutStore.instance.setStorageFileForTesting(null);
    temp.deleteSync(recursive: true);
  });

  Future<(ProviderContainer, _Chat)> open(
    WidgetTester tester, {
    Size size = const Size(1600, 1000),
    bool homeScreen = false,
    bool nativeChrome = false,
    Map<String, dynamic>? plan,
    PcpClient? files,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final chat = _Chat()..publish(definition: plan ?? _plan());
    final other = _Chat('b');
    final theme = ThemeRepository()
      ..registerThemeJson(File('assets/themes/piframe-dark.json').readAsStringSync())
      ..setActiveTheme('piframe-dark');
    final container = ProviderContainer(
      overrides: [
        themeRepositoryProvider.overrideWithValue(theme),
        desktopWindowLifecycleProvider.overrideWithValue(false),
        desktopChromeProvider.overrideWithValue(nativeChrome),
        homeScreenAppProvider.overrideWithValue(homeScreen),
        daemonEndpointProvider.overrideWith((ref) async => null),
        connectionStateProvider.overrideWith((ref) => Stream.value(DaemonConnectionState.connected)),
        sessionListProvider.overrideWith((ref) async => ref.watch(_sessions)),
        activeSessionIdProvider.overrideWith((ref) => 'a'),
        sessionStateFamily('a').overrideWith((ref) => chat.session),
        sessionStateFamily('b').overrideWith((ref) => other.session),
        repositoryStateProvider('a').overrideWith((ref) => RepositoryController('a', () => files)),
        repositoryStateProvider('b').overrideWith((ref) => RepositoryController('b', () => null)),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        // The space for the native window buttons comes from the app root.
        child: nativeChrome
            ? const PiFrameApp()
            : MaterialApp(theme: theme.activeTheme.toThemeData(), home: const AppShell()),
      ),
    );
    await _settle(tester);
    return (container, chat);
  }

  /// Puts the answer's control mid-screen, clear of the chat header.
  Future<void> reveal(WidgetTester tester) async {
    await Scrollable.ensureVisible(tester.element(_expand), alignment: 0.5);
    await _settle(tester);
  }

  Future<void> expand(WidgetTester tester) async {
    await reveal(tester);
    await tester.tap(_expand);
    await _settle(tester);
  }

  Finder inPane(Finder finder) => find.descendant(of: _pane, matching: finder);
  List<String> owners(WidgetTester tester) => [
    for (final field in tester.widgetList<EditableText>(
      find.descendant(of: find.byKey(const ValueKey('surface-field-owner')), matching: find.byType(EditableText)),
    ))
      field.controller.text,
  ];

  testWidgets('expands beside the chat only on request and shares every local choice', (tester) async {
    final (_, chat) = await open(tester);
    expect(_pane, findsNothing);
    final chatWidth = tester.getSize(find.byKey(const ValueKey('composer_a'))).width;

    await expand(tester);
    expect(_pane, findsOneWidget);
    expect(find.byKey(const ValueKey('composer_a')), findsOneWidget);
    expect(tester.getSize(find.byKey(const ValueKey('composer_a'))).width, greaterThanOrEqualTo(380));
    expect(tester.getTopLeft(_pane).dx, greaterThan(tester.getTopRight(find.byKey(const ValueKey('composer_a'))).dx));

    await tester.enterText(inPane(find.byKey(const ValueKey('surface-field-owner'))), 'Grace');
    await tester.tap(inPane(find.text('Second')));
    await tester.tap(inPane(find.text('Details')));
    await _settle(tester);
    await tester.ensureVisible(inPane(find.byKey(const ValueKey('surface-table-queues-select-sync'))));
    await tester.tap(inPane(find.byKey(const ValueKey('surface-table-queues-select-sync'))));
    await tester.ensureVisible(inPane(find.byKey(const ValueKey('surface-table-queues-filter-field'))));
    await tester.enterText(inPane(find.byKey(const ValueKey('surface-table-queues-filter-field'))), 'syn');
    await _settle(tester);
    await Scrollable.ensureVisible(tester.element(inPane(find.byKey(const ValueKey('surface-chart-load-legend-0')))));
    await _settle(tester);
    await tester.tap(inPane(find.byKey(const ValueKey('surface-chart-load-legend-0'))));
    await tester.ensureVisible(inPane(find.byKey(const ValueKey('surface-chart-load-values'))));
    await tester.tap(inPane(find.byKey(const ValueKey('surface-chart-load-values'))));
    await _settle(tester);
    expect(find.text('Hide values'), findsNWidgets(2));
    // The inline view of the same revision follows.
    expect(owners(tester), ['Grace', 'Grace']);
    expect(find.text('Second page'), findsNWidgets(2));
    expect(find.text('Hidden detail'), findsNWidgets(2));
    expect(find.text('1 of 2 rows'), findsNWidgets(2));
    expect(find.text('1 selected'), findsNWidgets(2));

    await tester.tap(_close);
    await _settle(tester);
    expect(_pane, findsNothing);
    expect(owners(tester), ['Grace']);
    expect(tester.getSize(find.byKey(const ValueKey('composer_a'))).width, chatWidth);
    await expand(tester);
    expect(owners(tester), ['Grace', 'Grace']);
    expect(find.text('1 selected'), findsNWidgets(2));
    expect(chat.session.sent, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('on macOS a view that covers the window stays below the window buttons', (tester) async {
    await open(tester, size: const Size(800, 700), nativeChrome: true);
    await expand(tester);
    // The native window centres them 25 px from the top (macos_integrated_titlebar_test.dart).
    expect(tester.getTopLeft(_pane).dy, greaterThan(32));
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: const TargetPlatformVariant({TargetPlatform.macOS}));

  testWidgets('the pane resizes and goes fullscreen without touching the saved layout', (tester) async {
    await open(tester);
    final saved = layout.existsSync() ? layout.readAsStringSync() : '';
    await expand(tester);
    final width = tester.getSize(_pane).width;
    await tester.drag(find.byKey(const ValueKey('surface-pane-divider')), const Offset(-80, 0));
    await _settle(tester);
    expect(tester.getSize(_pane).width, greaterThan(width + 40));

    await tester.enterText(inPane(find.byKey(const ValueKey('surface-field-owner'))), 'Grace');
    await tester.tap(_fullscreen);
    await _settle(tester);
    expect(tester.getSize(_pane).width, greaterThan(1500));
    expect(find.byKey(const ValueKey('surface-pane-divider')), findsNothing);
    expect(owners(tester), contains('Grace'));
    await tester.tap(_fullscreen);
    await _settle(tester);
    expect(tester.getSize(_pane).width, lessThan(1000));

    await tester.tap(_close);
    await _settle(tester);
    expect(layout.existsSync() ? layout.readAsStringSync() : '', saved);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a mid-width window folds the companions to strips and keeps the chat readable', (tester) async {
    await open(tester, size: const Size(1100, 900));
    final saved = layout.existsSync() ? layout.readAsStringSync() : '';
    expect(find.byTooltip('Expand Git Changes panel'), findsNothing);
    await expand(tester);
    expect(tester.getSize(find.byKey(const ValueKey('composer_a'))).width, greaterThanOrEqualTo(380));
    expect(tester.getSize(_pane).width, greaterThanOrEqualTo(300));
    expect(find.byTooltip('Expand Repository panel'), findsOneWidget);
    expect(tester.takeException(), isNull);
    // The strip brings the companion back by closing the view.
    await tester.tap(find.byTooltip('Expand Repository panel'));
    await _settle(tester);
    expect(_pane, findsNothing);
    expect(find.byTooltip('Expand Repository panel'), findsNothing);
    expect(layout.existsSync() ? layout.readAsStringSync() : '', saved);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('resizing the window keeps the view, its edits and its scroll position', (tester) async {
    await open(tester, plan: _plan(lines: 40));
    await expand(tester);
    await tester.enterText(inPane(find.byKey(const ValueKey('surface-field-owner'))), 'Grace');
    double scrolled() =>
        tester.widget<SingleChildScrollView>(find.byKey(const ValueKey('expanded-surface-scroll'))).controller!.offset;
    // A focused field would scroll itself back into view.
    FocusManager.instance.primaryFocus?.unfocus();
    await _settle(tester);
    final position = tester
        .widget<SingleChildScrollView>(find.byKey(const ValueKey('expanded-surface-scroll')))
        .controller!;
    position.jumpTo(300);
    await _settle(tester);
    final offset = scrolled();
    expect(offset, 300);

    for (final size in const [Size(390, 844), Size(1600, 1000)]) {
      tester.view.physicalSize = size;
      await _settle(tester);
      expect(scrolled(), offset);
      expect(tester.takeException(), isNull);
    }
    await tester.tap(_fullscreen);
    await _settle(tester);
    expect(scrolled(), offset);
    await tester.tap(_close);
    await _settle(tester);
    await expand(tester);
    expect(scrolled(), offset);
    expect(owners(tester), ['Grace', 'Grace']);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('closing returns the chat to where the reader was', (tester) async {
    final (_, chat) = await open(tester, size: const Size(1200, 700));
    for (var turn = 2; turn < 8; turn++) {
      chat.publish(definition: _plan(text: 'Turn $turn keeps a fairly long explanation that wraps. ' * 4));
    }
    await _settle(tester);
    // Scroll up by hand until that control sits mid-chat, far from the newest message.
    final transcript = find.byType(TranscriptView);
    await tester.drag(transcript, Offset(0, tester.getCenter(transcript).dy - tester.getCenter(_expand).dy));
    await _settle(tester);
    final target = _expand.hitTestable().first;
    final before = tester.getTopLeft(target);
    await tester.tap(target);
    await _settle(tester);
    expect(_pane, findsOneWidget);
    await tester.tap(_close);
    await _settle(tester);
    expect(tester.getTopLeft(target), before);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a narrow window expands straight to fullscreen and the back gesture returns', (tester) async {
    await open(tester, size: const Size(390, 844));
    await reveal(tester);
    final before = tester.getTopLeft(_expand);
    await expand(tester);
    expect(tester.getSize(_pane).width, greaterThan(360));
    expect(_fullscreen, findsNothing);
    expect(tester.takeException(), isNull);

    await tester.binding.handlePopRoute();
    await _settle(tester);
    expect(_pane, findsNothing);
    expect(tester.getTopLeft(_expand), before);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a left edge swipe closes the view in the home-screen app', (tester) async {
    await open(tester, size: const Size(390, 844), homeScreen: true);
    await expand(tester);
    await tester.dragFrom(const Offset(5, 400), const Offset(300, 0));
    await _settle(tester);
    expect(_pane, findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Escape closes the view and puts keyboard focus back', (tester) async {
    await open(tester);
    await tester.tap(find.descendant(of: find.byKey(const ValueKey('composer_a')), matching: find.byType(TextField)));
    await _settle(tester);
    final composer = FocusManager.instance.primaryFocus;
    await expand(tester);
    expect(FocusManager.instance.primaryFocus, isNot(composer));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await _settle(tester);
    expect(_pane, findsNothing);
    expect(FocusManager.instance.primaryFocus, composer);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('the expand control appears on hover and keyboard focus and has a name', (tester) async {
    final semantics = tester.ensureSemantics();
    await open(tester);
    double opacity() => tester.widget<Opacity>(find.byKey(const ValueKey('surface-controls'))).opacity;
    await reveal(tester);
    expect(opacity(), 0);
    expect(find.bySemanticsLabel(RegExp('Expand Queue plan')), findsOneWidget);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(find.text('Eight requests wait.')));
    await _settle(tester);
    expect(opacity(), 1);
    await mouse.moveTo(Offset.zero);
    await _settle(tester);
    Focus.of(tester.element(find.descendant(of: _expand, matching: find.byType(Icon)))).requestFocus();
    await _settle(tester);
    expect(opacity(), 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await _settle(tester);
    expect(_pane, findsOneWidget);
    semantics.dispose();
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('an update shows the latest revision expanded while the answer keeps its own', (tester) async {
    final (_, chat) = await open(tester);
    await expand(tester);
    await tester.enterText(inPane(find.byKey(const ValueKey('surface-field-owner'))), 'Grace');
    await _settle(tester);
    chat.publish(
      name: 'ui_update',
      definition: _plan(text: 'Two workers.'),
      revision: 2,
    );
    await _settle(tester);
    expect(inPane(find.text('Two workers.')), findsOneWidget);
    expect(inPane(find.text('Eight requests wait.')), findsNothing);
    expect(find.text('Eight requests wait.'), findsOneWidget);
    expect(tester.widget<EditableText>(inPane(find.byType(EditableText)).first).controller.text, 'Grace');

    // The earlier answer opens the latest revision too.
    await tester.tap(_close);
    await _settle(tester);
    await Scrollable.ensureVisible(tester.element(_expand.first), alignment: 0.5);
    await _settle(tester);
    await tester.tap(_expand.first);
    await _settle(tester);
    expect(inPane(find.text('Two workers.')), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('sending from the expanded view goes through the trusted confirmation', (tester) async {
    final (_, chat) = await open(tester);
    await expand(tester);
    await tester.ensureVisible(inPane(find.text('Send plan')));
    await tester.tap(inPane(find.text('Send plan')));
    await _settle(tester);
    expect(chat.session.sent, isEmpty);
    await tester.tap(find.byKey(const ValueKey('surface-submission-send')));
    await _settle(tester);
    expect(chat.session.sent.single, contains('Apply the plan'));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('switching or deleting the session closes the view', (tester) async {
    final (container, _) = await open(tester);
    await expand(tester);
    container.read(activeSessionIdProvider.notifier).state = 'b';
    await _settle(tester);
    expect(_pane, findsNothing);

    container.read(activeSessionIdProvider.notifier).state = 'a';
    await _settle(tester);
    await expand(tester);
    container.read(_sessions.notifier).state = [
      {'id': 'b', 'cwd': '/repo'},
    ];
    await _settle(tester);
    expect(_pane, findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('opening a referenced file shows it in the Files pane, also from a narrow expanded view', (tester) async {
    final plan = _plan();
    final components = ((plan['message'] as Map)['createSurface'] as Map)['components'] as List;
    (components.first as Map)['children'] = ['source'];
    components
      ..removeRange(1, components.length)
      ..add({'id': 'source', 'component': 'FileReference', 'label': 'Source', 'path': 'lib/queue.dart'});
    final (container, _) = await open(tester, size: const Size(390, 844), plan: plan, files: _Files());
    await expand(tester);
    await tester.tap(inPane(find.byKey(const ValueKey('surface-file-open-source'))));
    await _settle(tester);
    expect(_pane, findsNothing);
    expect(find.byKey(const ValueKey('repository-editor-title')).hitTestable(), findsOneWidget);
    expect(container.read(repositoryStateProvider('a')).selectedPath, 'lib/queue.dart');
    expect(tester.takeException(), isNull);
  });
}

/// The shell keeps activity indicators turning, so it never fully settles.
Future<void> _settle(WidgetTester tester) async {
  for (var frame = 0; frame < 10; frame++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}
