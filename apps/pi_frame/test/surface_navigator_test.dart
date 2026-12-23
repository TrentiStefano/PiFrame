import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame/app/app_shell.dart';
import 'package:pi_frame/app/desktop_chrome.dart';
import 'package:pi_frame/data/daemon/daemon_providers.dart';
import 'package:pi_frame/data/daemon/pcp_client.dart';
import 'package:pi_frame/data/daemon/surface_index_provider.dart';
import 'package:pi_frame/data/layout/layout_store.dart';
import 'package:pi_frame/data/theme/theme_providers.dart';
import 'package:pi_frame/domain/session/session_reducer.dart';
import 'package:pi_frame/domain/session/session_state.dart';
import 'package:pi_frame/features/workspace/repository_workspace.dart';
import 'package:pi_frame_protocol/pi_frame_protocol.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

Map<String, dynamic> _definition(String surfaceId, String title, String body) => {
  'schemaVersion': 1,
  'title': title,
  'alternative': '$title summary',
  'message': {
    'version': '1.0',
    'createSurface': {
      'surfaceId': surfaceId,
      'catalogId': 'piframe:1',
      'components': [
        {
          'id': 'root',
          'component': 'Column',
          'children': ['body', 'send'],
        },
        {'id': 'body', 'component': 'Text', 'text': body},
        {
          'id': 'send',
          'component': 'Button',
          'label': 'Send',
          'action': {'type': 'submit', 'intent': 'Apply'},
          'disabled': false,
        },
      ],
    },
  },
};

/// A revision only a newer PiFrame can draw, as the daemon sends it.
final _unknown = {
  'schemaVersion': 9,
  'title': 'From the future',
  'alternative': 'A view this version cannot draw',
  'message': {
    'createSurface': {'surfaceId': 'future', 'components': <Object>[]},
  },
};

/// One published revision: the call that made it, and what the daemon lists and returns for it.
typedef _Publication = ({String call, String surfaceId, int revision, Map<String, dynamic> definition});

_Publication _publication(String call, int revision, Map<String, dynamic> definition) => (
  call: call,
  surfaceId: ((definition['message'] as Map)['createSurface'] as Map)['surfaceId'] as String,
  revision: revision,
  definition: definition,
);

/// In unloaded history, only on the daemon.
final _early = _publication('call-early', 1, _definition('early', 'Cache', 'The early cache'));
final _future = _publication('call-future', 1, _unknown);

/// In the loaded chat.
final _first = _publication('call-first', 1, _definition('plan', 'Queue plan', 'Four workers'));
final _second = _publication('call-second', 2, _definition('plan', 'Queue plan', 'Six workers'));
final _other = _publication('call-other', 1, _definition('cache', 'Cache', 'The late cache'));

class _Daemon extends PcpClient {
  _Daemon() : super(port: 0, token: 'test');

  var listed = <_Publication>[_early, _future, _first, _second, _other];
  final fetched = <String>[];

  /// Holds back the answer for a call until completed.
  final held = <String, Completer<void>>{};

  @override
  Future<Map<String, dynamic>> listSurfaces(String sessionId) async {
    final surfaces = <String, Map<String, dynamic>>{};
    for (final item in sessionId == 'a' ? listed : const <_Publication>[]) {
      final entry = surfaces.remove(item.surfaceId) ?? {'surfaceId': item.surfaceId, 'revisions': <Object>[]};
      entry['title'] = item.definition['title'];
      (entry['revisions'] as List).add({
        'revision': item.revision,
        'entryId': 'assistant-${item.call}',
        'toolCallId': item.call,
      });
      surfaces[item.surfaceId] = entry;
    }
    return {
      'data': {'surfaces': surfaces.values.toList().reversed.toList(), 'truncated': false},
    };
  }

  @override
  Future<Map<String, dynamic>> getSurface(String sessionId, {required String toolCallId, required int revision}) async {
    fetched.add(toolCallId);
    await held[toolCallId]?.future;
    final item = listed.firstWhere((item) => item.call == toolCallId);
    return {
      'data': {'toolName': 'ui_render', 'toolCallId': toolCallId, 'revision': revision, 'definition': item.definition},
    };
  }
}

SessionState _publish(SessionState state, _Publication item) {
  var next = state;
  void receive(String type, [Map<String, dynamic> payload = const {}]) {
    next = reduceSessionState(
      next,
      PcpCodec.decodeEvent({'type': type, 'ts': 1000, 'seq': next.lastAppliedSeq + 1, 'payload': payload}),
    );
  }

  final call = item.call;
  receive('run.started');
  receive('message.completed', {
    'message': {'id': 'ask-$call', 'role': 'user', 'content': 'Ask $call'},
  });
  receive('message.completed', {
    'message': {
      'id': 'assistant-$call',
      'role': 'assistant',
      'content': [
        {'type': 'toolCall', 'id': call, 'name': 'ui_render', 'arguments': item.definition},
      ],
    },
  });
  receive('tool.started', {'toolCallId': call, 'toolName': 'ui_render', 'args': item.definition});
  receive('tool.completed', {
    'toolCallId': call,
    'toolName': 'ui_render',
    'isError': false,
    'result': {
      'content': [
        {'type': 'text', 'text': item.definition['title']},
      ],
      'details': {'revision': item.revision, 'definition': item.definition},
    },
  });
  receive('run.settled');
  return next;
}

/// The chat holds the recent answers; the two earliest surfaces come with an older page.
class _Session extends SessionStateNotifier {
  _Session(String id) : super(id, null) {
    var next = SessionState(sessionId: id, cwd: '/repo');
    if (id == 'a') {
      for (final item in [_first, _second, _other]) {
        next = _publish(next, item);
      }
      next = next.copyWith(hasMoreHistory: true);
    }
    state = next;
  }

  var pages = 0;

  @override
  Future<int> loadOlderHistory({int limit = 20}) async {
    if (!state.hasMoreHistory) return 0;
    pages++;
    var older = SessionState(sessionId: sessionId, cwd: '/repo');
    older = _publish(older, _early);
    older = _publish(older, _future);
    state = state.copyWith(entries: [...older.entries, ...state.entries], hasMoreHistory: false);
    return older.entries.length;
  }
}

final _pane = find.byKey(const ValueKey('expanded-surface'));
final _title = find.byKey(const ValueKey('expanded-surface-title'));
final _list = find.byKey(const ValueKey('surface-navigator'));
final _search = find.byKey(const ValueKey('surface-navigator-search-field'));
final _previous = find.byKey(const ValueKey('surface-revision-previous'));
final _next = find.byKey(const ValueKey('surface-revision-next'));
final _latest = find.byKey(const ValueKey('surface-revision-latest'));
final _goToAnswer = find.byKey(const ValueKey('expanded-surface-answer'));
Finder _row(String identity) => find.byKey(ValueKey('surface-navigator-$identity'));
Finder _inPane(Finder finder) => find.descendant(of: _pane, matching: finder);

void main() {
  late Directory temp;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('pi_frame_navigator_test_');
    LayoutStore.instance.setStorageFileForTesting(File('${temp.path}/layout.json'));
  });
  tearDown(() {
    LayoutStore.instance.setStorageFileForTesting(null);
    temp.deleteSync(recursive: true);
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<(ProviderContainer, _Daemon, _Session)> open(
    WidgetTester tester, {
    Size size = const Size(1600, 1000),
    String expand = 'cache',
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final daemon = _Daemon();
    final session = _Session('a');
    final theme = ThemeRepository()
      ..registerThemeJson(File('assets/themes/piframe-dark.json').readAsStringSync())
      ..setActiveTheme('piframe-dark');
    final container = ProviderContainer(
      overrides: [
        themeRepositoryProvider.overrideWithValue(theme),
        desktopWindowLifecycleProvider.overrideWithValue(false),
        desktopChromeProvider.overrideWithValue(false),
        daemonEndpointProvider.overrideWith((ref) async => null),
        connectionStateProvider.overrideWith((ref) => Stream.value(DaemonConnectionState.connected)),
        sessionListProvider.overrideWith(
          (ref) async => [
            {'id': 'a', 'cwd': '/repo'},
            {'id': 'b', 'cwd': '/repo'},
          ],
        ),
        activeSessionIdProvider.overrideWith((ref) => 'a'),
        pcpClientProvider.overrideWithValue(daemon),
        sessionStateFamily('a').overrideWith((ref) => session),
        sessionStateFamily('b').overrideWith((ref) => _Session('b')),
        repositoryStateProvider('a').overrideWith((ref) => RepositoryController('a', () => null)),
        repositoryStateProvider('b').overrideWith((ref) => RepositoryController('b', () => null)),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(theme: theme.activeTheme.toThemeData(), home: const AppShell()),
      ),
    );
    await settle(tester);
    final control = find.byKey(ValueKey('surface-expand-$expand')).last;
    await Scrollable.ensureVisible(tester.element(control), alignment: 0.5);
    await settle(tester);
    await tester.tap(control);
    await settle(tester);
    return (container, daemon, session);
  }

  Future<void> browse(WidgetTester tester) async {
    await tester.tap(_title);
    await settle(tester);
  }

  Future<void> finish(WidgetTester tester) => tester.pumpWidget(const SizedBox.shrink());

  testWidgets('the header title lists every surface of the session and opens one from unloaded history', (
    tester,
  ) async {
    final (_, daemon, session) = await open(tester);
    expect(_list, findsNothing);
    await browse(tester);
    expect(_list, findsOneWidget);
    for (final id in ['cache', 'plan', 'future', 'early']) {
      expect(_row(id), findsOneWidget);
    }
    // Two surfaces share a title; their ids tell them apart.
    expect(find.descendant(of: _row('early'), matching: find.textContaining('early')), findsOneWidget);
    expect(daemon.fetched, isEmpty);

    await tester.enterText(_search, 'queue');
    await settle(tester);
    expect(_row('plan'), findsOneWidget);
    expect(_row('cache'), findsNothing);
    await tester.enterText(_search, 'nothing like it');
    await settle(tester);
    expect(find.text('No surface has that title.'), findsOneWidget);
    await tester.enterText(_search, 'cache');
    await settle(tester);

    await tester.tap(_row('early'));
    await settle(tester);
    expect(_list, findsNothing);
    expect(daemon.fetched, ['call-early']);
    expect(_inPane(find.text('The early cache')), findsOneWidget);
    expect(session.pages, 0);
    await finish(tester);
  });

  testWidgets('opens on the latest revision and marks an older one', (tester) async {
    final (_, daemon, _) = await open(tester, expand: 'plan');
    expect(_inPane(find.text('Six workers')), findsOneWidget);
    expect(find.text('Revision 2 of 2'), findsOneWidget);
    expect(_latest, findsNothing);

    await tester.tap(_previous);
    await settle(tester);
    expect(daemon.fetched, ['call-first']);
    expect(_inPane(find.text('Four workers')), findsOneWidget);
    expect(find.text('Older revision 1. The latest is 2.'), findsOneWidget);
    // The answers keep their own revisions.
    expect(find.text('Four workers'), findsNWidgets(2));
    expect(find.text('Six workers'), findsOneWidget);

    await tester.tap(_latest);
    await settle(tester);
    expect(_inPane(find.text('Six workers')), findsOneWidget);
    await tester.tap(_previous);
    await settle(tester);
    await tester.tap(_next);
    await settle(tester);
    expect(find.text('Revision 2 of 2'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('a revision that arrives late does not replace what was chosen after it', (tester) async {
    final (_, daemon, _) = await open(tester, expand: 'plan');
    final late = daemon.held['call-first'] = Completer();
    await tester.tap(_previous);
    await settle(tester);
    await browse(tester);
    await tester.tap(_row('early'));
    await settle(tester);
    expect(_inPane(find.text('The early cache')), findsOneWidget);

    late.complete();
    await settle(tester);
    expect(_inPane(find.text('The early cache')), findsOneWidget);
    expect(_inPane(find.text('Four workers')), findsNothing);
    await finish(tester);
  });

  testWidgets('the list marks the surface that is open, in every theme', (tester) async {
    await open(tester, expand: 'plan');
    await browse(tester);
    final mark = find.byKey(const ValueKey('surface-navigator-current'));
    expect(mark, findsOneWidget);
    expect(find.descendant(of: _row('plan'), matching: mark), findsOneWidget);
    await finish(tester);
  });

  testWidgets('submitting from an older revision still offers the latest', (tester) async {
    await open(tester, expand: 'plan');
    await tester.tap(_previous);
    await settle(tester);
    await tester.tap(_inPane(find.text('Send')));
    await settle(tester);
    expect(find.text('A newer version exists'), findsOneWidget);
    expect(find.byKey(const ValueKey('surface-submission-latest')), findsOneWidget);
    expect(find.byKey(const ValueKey('surface-submission-older')), findsOneWidget);
    await finish(tester);
  });

  testWidgets('a revision published while the view is open becomes the latest; an inspected one stays', (tester) async {
    final (_, daemon, session) = await open(tester, expand: 'plan');
    await tester.tap(_previous);
    await settle(tester);
    final third = _publication('call-third', 3, _definition('plan', 'Queue plan', 'Nine workers'));
    daemon.listed = [...daemon.listed, third];
    session.state = _publish(session.state, third);
    await settle(tester);
    expect(find.text('Older revision 1. The latest is 3.'), findsOneWidget);
    await tester.tap(_latest);
    await settle(tester);
    expect(_inPane(find.text('Nine workers')), findsOneWidget);
    expect(find.text('Revision 3 of 3'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('a surface that cannot be drawn is listed and shows its summary', (tester) async {
    await open(tester);
    await browse(tester);
    await tester.tap(_row('future'));
    await settle(tester);
    expect(_inPane(find.text('From the future')), findsOneWidget);
    expect(_inPane(find.text('A view this version cannot draw')), findsOneWidget);
    await finish(tester);
  });

  testWidgets('Escape closes the list before the view, and another session keeps nothing', (tester) async {
    final (container, _, _) = await open(tester);
    await browse(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(_list, findsNothing);
    expect(_pane, findsOneWidget);

    await browse(tester);
    container.read(activeSessionIdProvider.notifier).state = 'b';
    await settle(tester);
    expect(_pane, findsNothing);
    expect(_list, findsNothing);
    container.read(activeSessionIdProvider.notifier).state = 'a';
    await settle(tester);
    expect(_list, findsNothing);
    await finish(tester);
  });

  testWidgets('a surface the session no longer holds is not kept on screen', (tester) async {
    final (container, daemon, _) = await open(tester);
    await browse(tester);
    await tester.tap(_row('early'));
    await settle(tester);
    // Another branch: the daemon no longer lists it.
    daemon.listed = [_first];
    container.invalidate(surfaceIndexProvider('a'));
    await settle(tester);
    expect(_pane, findsNothing);
    await finish(tester);
  });

  testWidgets('goes to the originating answer, loading older history', (tester) async {
    final (_, _, session) = await open(tester);
    await browse(tester);
    await tester.tap(_row('early'));
    await settle(tester);
    await tester.tap(_goToAnswer);
    await settle(tester);
    expect(session.pages, 1);
    // The pane stays beside the chat on a wide window.
    expect(_pane, findsOneWidget);
    expect(find.text('The early cache').hitTestable(), findsWidgets);
    await finish(tester);
  });

  testWidgets('on a phone going to the answer closes the view first', (tester) async {
    final (_, _, session) = await open(tester, size: const Size(390, 844));
    await browse(tester);
    await tester.tap(_row('early'));
    await settle(tester);
    await tester.tap(_goToAnswer);
    await settle(tester);
    expect(_pane, findsNothing);
    expect(session.pages, 1);
    expect(find.text('The early cache').hitTestable(), findsWidgets);
    await finish(tester);
  });
}
