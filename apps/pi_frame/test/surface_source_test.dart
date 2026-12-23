import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame/app/app_shell.dart';
import 'package:pi_frame/app/desktop_chrome.dart';
import 'package:pi_frame/data/daemon/daemon_providers.dart';
import 'package:pi_frame/data/daemon/pcp_client.dart';
import 'package:pi_frame/data/daemon/remote_mode_provider.dart';
import 'package:pi_frame/data/layout/layout_store.dart';
import 'package:pi_frame/data/platform/home_screen_app.dart';
import 'package:pi_frame/data/surfaces/surface_source_drafts.dart';
import 'package:pi_frame/data/surfaces/visual_sandbox_registry.dart';
import 'package:pi_frame/data/theme/theme_providers.dart';
import 'package:pi_frame/domain/session/session_reducer.dart';
import 'package:pi_frame/domain/session/session_state.dart';
import 'package:pi_frame/domain/session/snapshot_reducer.dart';
import 'package:pi_frame/domain/session/surface_edit.dart';
import 'package:pi_frame/domain/session/surface_placement.dart';
import 'package:pi_frame_protocol/pi_frame_protocol.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import 'support/fake_visual_sandbox.dart';

/// A daemon that answers only what editing a surface asks of it.
class _Daemon extends PcpClient {
  _Daemon() : super(port: 0, token: 'test');

  final commands = <PcpCommand>[];

  /// What validation refuses, and the revision a save is refused for.
  String? refusal;
  int? conflictAt;
  var revision = 1;
  final definitions = <String, Map<String, dynamic>>{};
  void Function(Map<String, dynamic> saved)? onSaved;

  List<PcpCommand> of(String type) => commands.where((command) => command.type == type).toList();

  @override
  Future<Map<String, dynamic>> sendCommand(PcpCommand command) async {
    commands.add(command);
    switch (command.type) {
      case 'surface.validate':
        return {'error': refusal};
      case 'session.saveSurface':
        final base = command.payload['baseRevision'] as int;
        final latest = conflictAt ?? revision;
        if (base != latest) {
          throw PcpException(
            'The view was not saved: it moved on.',
            details: {
              'surfaceConflict': {'latestRevision': latest},
            },
          );
        }
        revision = base + 1;
        final definition = command.payload['definition'] as Map<String, dynamic>;
        definitions['edit_$revision'] = definition;
        final saved = {
          'surfaceId': command.payload['surfaceId'],
          'revision': revision,
          'toolCallId': 'edit_$revision',
          'entryId': 'entry',
          'title': definition['title'],
          'alternative': definition['alternative'],
          'custom': definition['visual'] is Map,
        };
        onSaved?.call(saved);
        return saved;
      case 'session.getSurface':
        final definition = definitions[command.payload['toolCallId']];
        if (definition == null) throw PcpException('unknown');
        return {'toolName': definition['visual'] is Map ? 'ui_visualize' : 'ui_render', 'definition': definition};
      case 'session.listSurfaces':
        return {
          'surfaces': [
            {
              'surfaceId': 'plan',
              'title': 'Queue plan',
              'revisions': [
                {'revision': 1, 'entryId': 'entry', 'toolCallId': 'call-0'},
                for (final call in definitions.keys)
                  {'revision': int.parse(call.split('_').last), 'entryId': 'entry', 'toolCallId': call},
              ],
            },
          ],
        };
      default:
        throw PcpException('unsupported');
    }
  }
}

class _Session extends SessionStateNotifier {
  _Session(String id) : super(id, null);
  final sent = <String>[];

  @override
  Future<void> sendPrompt(String text, {String? streamingBehavior}) async => sent.add(text);
}

class _ViewOnly extends RemoteModeNotifier {
  _ViewOnly() : super(null) {
    state = RemoteAccessMode.view;
  }
}

Map<String, dynamic> _note([String text = 'Eight requests wait.']) => {
  'schemaVersion': 1,
  'title': 'Queue plan',
  'alternative': 'The queue has requests.',
  'message': {
    'version': '1.0',
    'createSurface': {
      'surfaceId': 'plan',
      'catalogId': 'piframe:1',
      'components': [
        {'id': 'root', 'component': 'Text', 'text': text},
      ],
    },
  },
};

const _program = 'draw();';

Map<String, dynamic> _orbit() => {
  'schemaVersion': 1,
  'title': 'Orbit',
  'alternative': 'One planet circles a star.',
  'visual': {
    'surfaceId': 'plan',
    'kind': 'canvas',
    'source': _program,
    'data': {'period': 4},
  },
};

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

final _editor = find.byKey(const ValueKey('surface-source-editor'));
final _save = find.byKey(const ValueKey('surface-source-save'));
final _send = find.byKey(const ValueKey('surface-source-send'));
final _reset = find.byKey(const ValueKey('surface-source-reset'));
final _problem = find.byKey(const ValueKey('surface-source-problem'));

/// Longer than typing has to rest before an edit is checked.
const _rest = Duration(milliseconds: 1100);

Future<void> _settle(WidgetTester tester) async {
  for (var frame = 0; frame < 10; frame++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await _settle(tester);
  await tester.tap(finder);
  await _settle(tester);
}

Future<void> _type(WidgetTester tester, String value, {Finder? into}) async {
  await tester.ensureVisible(into ?? _editor);
  await tester.enterText(into ?? _editor, value);
  await tester.pump(_rest);
  await _settle(tester);
}

String _text(WidgetTester tester) => tester.widget<TextField>(_editor).controller!.text;

bool _enabled(WidgetTester tester, Finder finder) => tester.widget<ButtonStyleButton>(finder).onPressed != null;

Future<void> _openSource(WidgetTester tester) async {
  await _tap(tester, find.byKey(const ValueKey('surface-actions-plan')).first);
  await _tap(tester, find.byKey(const ValueKey('surface-action-source')));
}

void main() {
  late Directory temp;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('pi_frame_source_test_');
    LayoutStore.instance.setStorageFileForTesting(File('${temp.path}/layout.json'));
  });
  tearDown(() {
    LayoutStore.instance.setStorageFileForTesting(null);
    temp.deleteSync(recursive: true);
  });

  Future<(ProviderContainer, _Chat, _Daemon)> open(
    WidgetTester tester, {
    Map<String, dynamic>? definition,
    bool viewOnly = false,
    bool readOnly = false,
    bool scripts = true,
    FakeVisualSandbox? backend,
  }) async {
    tester.view.physicalSize = const Size(1600, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final daemon = _Daemon();
    final shown = definition ?? _note();
    final chat = _Chat()..publish(name: shown['visual'] is Map ? 'ui_visualize' : 'ui_render', definition: shown);
    if (readOnly) {
      chat.state = chat.state.copyWith(readOnly: true);
      chat.session.state = chat.state;
    }
    daemon.onSaved = (saved) => chat.receive('surface.edited', saved);
    final theme = ThemeRepository()
      ..registerThemeJson(File('assets/themes/piframe-dark.json').readAsStringSync())
      ..setActiveTheme('piframe-dark');
    final container = ProviderContainer(
      overrides: [
        themeRepositoryProvider.overrideWithValue(theme),
        desktopWindowLifecycleProvider.overrideWithValue(false),
        desktopChromeProvider.overrideWithValue(false),
        homeScreenAppProvider.overrideWithValue(false),
        daemonEndpointProvider.overrideWith((ref) async => null),
        pcpClientProvider.overrideWithValue(daemon),
        connectionStateProvider.overrideWith((ref) => Stream.value(DaemonConnectionState.connected)),
        sessionListProvider.overrideWith(
          (ref) async => [
            {'id': 'a', 'cwd': '/repo'},
          ],
        ),
        activeSessionIdProvider.overrideWith((ref) => 'a'),
        sessionStateFamily('a').overrideWith((ref) => chat.session),
        visualPlatformProvider.overrideWithValue(VisualPlatform.windows),
        if (backend != null) verifiedVisualBackendsProvider.overrideWithValue({VisualPlatform.windows: backend}),
        visualExecutionAllowedProvider.overrideWithValue(scripts),
        if (viewOnly) remoteModeProvider.overrideWith((ref) => _ViewOnly()),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(theme: theme.activeTheme.toThemeData(), home: const AppShell()),
      ),
    );
    await _settle(tester);
    return (container, chat, daemon);
  }

  Future<void> close(WidgetTester tester) => tester.pumpWidget(const SizedBox.shrink());

  test('a sent edit shows direction-changing characters, also in the title', () {
    final message = composeSurfaceEditMessage(
      heading: 'I edited "a\u202Eb"',
      programLabel: '',
      dataLabel: '',
      texts: (source: 'c\u200Bd', data: null),
    );
    expect(message, contains(r'"a\u202eb"'));
    expect(message, contains(r'c\u200bd'));
    expect(message, isNot(matches(RegExp('[\u200B\u202E]'))));
  });

  test('a snapshot brings the saved revisions, which supersede what answers published', () {
    final chat = _Chat()..publish(definition: _note());
    final state = applySessionSnapshot('a', 9, {
      'surfaceEdits': [
        {
          'surfaceId': 'plan',
          'revision': 2,
          'toolCallId': 'edit_2',
          'entryId': 'entry',
          'title': 'Queue plan',
          'alternative': 'The queue has requests.',
          'custom': false,
        },
      ],
    });
    expect(latestPublishedSurface(state.copyWith(entries: chat.state.entries), 'plan')!.toolCallId, 'edit_2');
    expect(applySessionSnapshot('a', 10, const {}).surfaceEdits, isEmpty);
  });

  testWidgets('feedback names the place and the problem, and the preview keeps the last valid edit', (tester) async {
    final (_, _, daemon) = await open(tester);
    await _openSource(tester);
    expect(_text(tester), contains('"catalogId": "piframe:1"'));

    await _type(tester, '{\n  "title": oops}');
    expect(find.textContaining('line 2, column 12'), findsOneWidget);
    expect(_enabled(tester, _save), isFalse);
    expect(daemon.of('surface.validate'), isEmpty);

    await _type(tester, jsonEncode(_note('Nine requests wait.')));
    daemon.refusal = 'definition/message: component root has no text';
    await _type(tester, jsonEncode(_note('Ten requests wait.')));
    expect(tester.widget<Text>(_problem).data, contains('component root'));

    await _tap(tester, find.byKey(const ValueKey('surface-preview-tab')));
    final preview = find.byKey(const ValueKey('surface-preview'));
    expect(find.descendant(of: preview, matching: find.text('Nine requests wait.')), findsOneWidget);
    expect(find.textContaining('last valid edit'), findsOneWidget);
    expect(daemon.of('session.saveSurface'), isEmpty);
    await close(tester);
  });

  testWidgets('typing waits before it is checked, and starts no renderer until the preview is shown', (tester) async {
    final backend = FakeVisualSandbox();
    final (_, _, daemon) = await open(tester, definition: _orbit(), backend: backend);
    await _openSource(tester);
    final started = backend.channels.length;
    for (final program in ['d', 'dr', 'draw(2);']) {
      await tester.enterText(_editor, program);
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(daemon.of('surface.validate'), isEmpty);
    await tester.pump(_rest);
    await _settle(tester);
    expect(daemon.of('surface.validate'), hasLength(1));
    expect(backend.channels, hasLength(started));

    await _tap(tester, find.byKey(const ValueKey('surface-preview-tab')));
    expect(backend.channels.last.start.source, 'draw(2);');
    await close(tester);
  });

  testWidgets('with custom scripts off the source is edited and saved, and the preview says why', (tester) async {
    final backend = FakeVisualSandbox();
    final (_, _, daemon) = await open(tester, definition: _orbit(), backend: backend, scripts: false);
    await _openSource(tester);
    await _type(tester, 'draw(2);');
    await _tap(tester, find.byKey(const ValueKey('surface-preview-tab')));
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('surface-preview')),
        matching: find.textContaining('custom scripts are off'),
      ),
      findsOneWidget,
    );
    expect(backend.channels, isEmpty);
    await _tap(tester, _save);
    expect(daemon.of('session.saveSurface'), hasLength(1));
    await close(tester);
  });

  testWidgets('reset returns to the saved source, after a warning', (tester) async {
    await open(tester);
    await _openSource(tester);
    final saved = _text(tester);
    await _type(tester, '{}');
    await _tap(tester, _reset);
    await _tap(tester, find.text('Keep editing'));
    expect(_text(tester), '{}');
    await _tap(tester, _reset);
    await _tap(tester, find.byKey(const ValueKey('surface-source-discard')));
    expect(_text(tester), saved);
    expect(_enabled(tester, _reset), isFalse);
    await close(tester);
  });

  testWidgets('an edit survives leaving the view and is discarded only when the reader says so', (tester) async {
    final (container, _, daemon) = await open(tester);
    await _openSource(tester);
    final edit = jsonEncode(_note('Mine.'));
    await _type(tester, edit);

    await _tap(tester, find.byKey(const ValueKey('surface-source-done')));
    expect(_editor, findsNothing);
    await _tap(tester, find.byKey(const ValueKey('expanded-surface-close')));
    await _tap(tester, find.byKey(const ValueKey('surface-unsaved-plan')));
    expect(_text(tester), edit);
    expect(container.read(surfaceSourceDraftsProvider).anyDirty, isTrue);
    expect(daemon.of('session.saveSurface'), isEmpty);
    await close(tester);
  });

  testWidgets('a save names its base and the new revision is shown', (tester) async {
    final (container, chat, daemon) = await open(tester);
    await _openSource(tester);
    await _type(tester, jsonEncode(_note('Mine.')));
    await _tap(tester, _save);
    final sent = daemon.of('session.saveSurface').single.payload;
    expect((sent['surfaceId'], sent['baseRevision']), ('plan', 1));
    expect(chat.state.surfaceEdits.single.revision, 2);
    expect(container.read(surfaceSourceDraftsProvider).anyDirty, isFalse);
    expect(_editor, findsNothing);
    // The revision bar and the card in the chat, which has nothing newer below it.
    expect(find.textContaining('(saved from an edit)'), findsOneWidget);
    expect(find.text('Newer version saved from an edit'), findsOneWidget);
    expect(find.text('Newer version later in this chat'), findsNothing);
    expect(find.text('Mine.'), findsOneWidget);
    expect(chat.session.sent, isEmpty);
    await close(tester);
  });

  testWidgets('a revision Pi publishes meanwhile is a conflict the reader settles', (tester) async {
    final (_, chat, daemon) = await open(tester);
    await _openSource(tester);
    final edit = jsonEncode(_note('Mine.'));
    await _type(tester, edit);
    daemon.revision = 2;
    chat.publish(definition: _note('Theirs.'), revision: 2);
    await _settle(tester);
    expect(find.byKey(const ValueKey('surface-source-conflict')), findsOneWidget);
    expect(_text(tester), edit);
    expect(_enabled(tester, _save), isFalse);

    await _tap(tester, find.byKey(const ValueKey('surface-source-save-over')));
    expect(daemon.of('session.saveSurface').single.payload['baseRevision'], 2);
    expect(chat.state.surfaceEdits.single.revision, 3);
    await close(tester);
  });

  testWidgets('a save the daemon refuses for another client keeps the edit', (tester) async {
    final (_, _, daemon) = await open(tester);
    await _openSource(tester);
    final edit = jsonEncode(_note('Mine.'));
    await _type(tester, edit);
    daemon.conflictAt = 2;
    await _tap(tester, _save);
    expect(find.textContaining('Revision 2 has been published'), findsOneWidget);
    expect(_text(tester), edit);
    await close(tester);
  });

  testWidgets('sending asks first, and too large an edit offers saving instead', (tester) async {
    final (_, chat, daemon) = await open(tester);
    await _openSource(tester);
    await _type(tester, jsonEncode(_note('Mine \u202e.')));
    await _tap(tester, _send);
    expect(chat.session.sent, isEmpty);
    await _tap(tester, find.byKey(const ValueKey('surface-submission-send')));
    expect(chat.session.sent.single, contains('id plan, revision 1'));
    expect(chat.session.sent.single, contains(r'Mine \u202e.'));
    expect(daemon.of('session.saveSurface'), isEmpty);

    await close(tester);
  });

  testWidgets('an edit too large for a message can still be saved', (tester) async {
    await open(tester, definition: _orbit());
    await _openSource(tester);
    await _type(tester, '// ${'x' * maxSurfaceEditMessageBytes}');
    expect(_enabled(tester, _send), isFalse);
    expect(_enabled(tester, _save), isTrue);
    expect(find.textContaining('Save it as a revision instead'), findsOneWidget);
    await close(tester);
  });

  for (final (name, viewOnly, readOnly) in [('view-only', true, false), ('read-only', false, true)]) {
    testWidgets('a $name client previews an edit and can neither save nor send it', (tester) async {
      final (_, _, daemon) = await open(tester, viewOnly: viewOnly, readOnly: readOnly);
      await _openSource(tester);
      await _type(tester, jsonEncode(_note('Mine.')));
      expect(_save, findsNothing);
      expect(_send, findsNothing);
      await _tap(tester, find.byKey(const ValueKey('surface-preview-tab')));
      expect(
        find.descendant(of: find.byKey(const ValueKey('surface-preview')), matching: find.text('Mine.')),
        findsOneWidget,
      );
      expect(daemon.of('session.saveSurface'), isEmpty);
      await close(tester);
    });
  }
}
