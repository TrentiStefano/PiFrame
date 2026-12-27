// Staging a reference from a surface's menu, what the composer shows and sends, and what the sent message shows (#335).
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame/data/composer/composer_settings.dart';
import 'package:pi_frame/data/daemon/daemon_providers.dart';
import 'package:pi_frame/data/daemon/pcp_client.dart';
import 'package:pi_frame/data/daemon/remote_mode_provider.dart';
import 'package:pi_frame/domain/session/session_state.dart';
import 'package:pi_frame/domain/session/surface_edit.dart';
import 'package:pi_frame/features/composer/composer.dart';
import 'package:pi_frame/features/transcript/expanded_surface.dart';
import 'package:pi_frame/features/transcript/transcript_view.dart';
import 'package:pi_frame_protocol/pi_frame_protocol.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

class _Client extends PcpClient {
  _Client() : super(port: 0, token: 'test');

  final sent = <({String session, String text, String? id, String? behaviour})>[];

  /// Set to fail the next send.
  String? refusal;

  /// What the daemon answers for a revision the reader saved, whose definition no history holds.
  @override
  Future<Map<String, dynamic>> getSurface(
    String sessionId, {
    required String toolCallId,
    required int revision,
  }) async => {'toolName': 'ui_render', 'definition': _render(revision, _rows).args};

  @override
  Stream<PcpEvent> events(String sessionId) => const Stream.empty();

  @override
  Stream<PcpSnapshot> snapshots(String sessionId) => const Stream.empty();

  @override
  void attach(String sessionId, {int? lastSeq}) {}

  @override
  Future<Map<String, dynamic>> getAvailableModels(String sessionId) async => {'models': <Map<String, dynamic>>[]};

  @override
  Future<Map<String, dynamic>> getAvailableThinkingLevels(String sessionId) async => {'levels': <String>[]};

  Future<Map<String, dynamic>> _record(String session, String text, String? id, String? behaviour) async {
    sent.add((session: session, text: text, id: id, behaviour: behaviour));
    final reason = refusal;
    refusal = null;
    if (reason != null) throw StateError(reason);
    return {'state': 'completed'};
  }

  @override
  Future<Map<String, dynamic>> sendPrompt(
    String sessionId,
    String text, {
    String? streamingBehavior,
    List<dynamic>? images,
  }) => _record(sessionId, text, null, streamingBehavior);

  @override
  Future<Map<String, dynamic>> sendReferences(
    String sessionId,
    String text, {
    required String submissionId,
    String? streamingBehavior,
  }) => _record(sessionId, text, submissionId, streamingBehavior);
}

ToolExecutionState _render(int revision, List<Object> rows, {String title = 'Latency report'}) => ToolExecutionState(
  toolCallId: 'call$revision',
  toolName: revision == 1 ? 'ui_render' : 'ui_update',
  output: 'Latency by service.',
  surfaceRevision: revision,
  args: {
    'schemaVersion': 1,
    'title': title,
    'alternative': 'Latency by service.',
    'message': {
      'version': '1.0',
      'createSurface': {
        'surfaceId': 'latency',
        'catalogId': 'piframe:1',
        'components': [
          {
            'id': 'root',
            'component': 'Table',
            'columns': [
              {'label': 'Service', 'kind': 'text', 'total': false},
              {'label': 'ms', 'kind': 'number', 'total': false},
            ],
            'rows': rows,
          },
        ],
      },
    },
  },
);

const _rows = [
  {
    'id': 'r1',
    'cells': ['api', 120],
  },
  {
    'id': 'r2',
    'cells': ['db', 640],
  },
];

List<SessionEntry> _turn(ToolExecutionState tool) => [
  SessionEntry(id: 'u${tool.toolCallId}', role: 'user', text: 'Show latency', timestamp: 1),
  SessionEntry(id: 'a${tool.toolCallId}', role: 'assistant', text: 'Here.', timestamp: 2, toolCalls: [tool]),
];

SessionStateNotifier _session(String id, _Client client, {bool readOnly = false}) => SessionStateNotifier(id, client)
  ..state = SessionState(
    sessionId: id,
    cwd: '/repo',
    currentModel: 'test-model',
    currentThinkingLevel: 'off',
    readOnly: readOnly,
    entries: _turn(_render(1, _rows)),
  );

final _shown = StateProvider<String>((ref) => 'one');

Future<ProviderContainer> _pump(
  WidgetTester tester,
  List<SessionStateNotifier> sessions, {
  PcpClient? daemon,
  bool viewOnly = false,
}) async {
  tester.view.physicalSize = const Size(1000, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        daemonEndpointProvider.overrideWith((ref) async => null),
        if (daemon != null) pcpClientProvider.overrideWithValue(daemon),
        if (viewOnly) remoteModeProvider.overrideWith((ref) => RemoteModeNotifier(null)..state = RemoteAccessMode.view),
        composerSettingsProvider.overrideWith((ref) => ComposerSettingsNotifier()..setSendWithEnter(true)),
        for (final session in sessions) sessionStateFamily(session.sessionId).overrideWith((ref) => session),
      ],
      child: MaterialApp(
        theme: ThemeData.dark().copyWith(extensions: const [FrameTokens.dark]),
        home: Scaffold(
          body: Consumer(
            builder: (context, ref, _) {
              final id = ref.watch(_shown);
              return Column(
                children: [
                  Expanded(
                    child: TranscriptView(key: ValueKey('t$id'), sessionId: id),
                  ),
                  Composer(key: ValueKey('c$id'), sessionId: id),
                ],
              );
            },
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return ProviderScope.containerOf(tester.element(find.byType(Scaffold)));
}

Finder _key(String value) => find.byKey(ValueKey(value));

/// Dismisses an error notice, which stays over the composer's buttons until then.
Future<void> _noticeGone(WidgetTester tester) async {
  ScaffoldMessenger.of(tester.element(_key('composer-input-area'))).removeCurrentSnackBar();
  await tester.pumpAndSettle();
}

Future<void> _menu(WidgetTester tester, String entry) async {
  await tester.ensureVisible(_key('surface-actions-latency').first);
  await tester.tap(_key('surface-actions-latency').first);
  await tester.pumpAndSettle();
  await tester.tap(_key('surface-action-$entry'));
  await tester.pumpAndSettle();
}

Future<void> _send(WidgetTester tester, String text) async {
  await tester.enterText(find.descendant(of: _key('composer-input-area'), matching: find.byType(TextField)), text);
  await tester.tap(_key('composer-send-btn'));
  await tester.pumpAndSettle();
}

Future<void> _selectRow(WidgetTester tester, String row) async {
  await tester.ensureVisible(_key('surface-table-root-select-$row'));
  await tester.tap(_key('surface-table-root-select-$row'));
  await tester.pumpAndSettle();
}

String _draft(WidgetTester tester) => tester
    .widget<TextField>(find.descendant(of: _key('composer-input-area'), matching: find.byType(TextField)))
    .controller!
    .text;

void main() {
  late _Client client;
  setUp(() => client = _Client());
  tearDown(() => client.dispose());

  testWidgets('staging sends nothing, the chip opens what will be sent and can be removed', (tester) async {
    await _pump(tester, [_session('one', client)]);
    await _menu(tester, 'reference');
    expect(find.text('Latency report · rev. 1 · whole view'), findsOneWidget);
    expect(client.sent, isEmpty);

    await tester.tap(_key('composer-reference-0-show'));
    await tester.pumpAndSettle();
    final preview = tester.widget<SelectableText>(_key('composer-reference-preview')).data!;
    expect(preview, contains('PiFrame references: '));
    expect(preview, contains('"type":"native"'));
    expect(preview, isNot(contains('640')), reason: 'a whole view carries no definition');
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();

    await tester.tap(_key('composer-reference-0-remove'));
    await tester.pumpAndSettle();
    expect(_key('composer-reference-0'), findsNothing);
    await _send(tester, 'Plain');
    expect(client.sent.single.text, 'Plain');
    expect(client.sent.single.id, isNull);
  });

  testWidgets('selected rows travel with the message, which shows them and leads back', (tester) async {
    final container = await _pump(tester, [_session('one', client)]);
    await tester.ensureVisible(_key('surface-actions-latency'));
    await tester.tap(_key('surface-actions-latency'));
    await tester.pumpAndSettle();
    expect(_key('surface-action-reference-selection'), findsNothing, reason: 'nothing is selected');
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();

    await _selectRow(tester, 'r2');
    await _menu(tester, 'reference-selection');
    expect(find.text('Latency report · rev. 1 · 1 selected'), findsOneWidget);
    await _send(tester, 'Why is it slow?');

    final sent = client.sent.single;
    expect(sent.id, startsWith('ref_'));
    expect(sent.text, startsWith('Why is it slow?\n'));
    expect(sent.text, contains('"cells":["db",640]'));
    expect(sent.text, isNot(contains('"api"')));
    expect(_key('composer-reference-0'), findsNothing);
    expect(_draft(tester), isEmpty);

    expect(find.textContaining('PiFrame references'), findsNothing);
    await tester.ensureVisible(_key('sent-reference-0'));
    await tester.tap(_key('sent-reference-0'));
    await tester.pumpAndSettle();
    expect(find.textContaining('"Service" = "db"'), findsOneWidget);
    SurfaceAnswer? asked;
    container.listen(surfaceAnswerProvider, (_, next) => asked ??= next);
    await tester.ensureVisible(_key('sent-reference-0-go'));
    await tester.tap(_key('sent-reference-0-go'));
    await tester.pumpAndSettle();
    expect(asked?.toolCallId, 'call1');
  });

  testWidgets('a refused or unanswered send keeps text and chips and repeats with the same ID', (tester) async {
    await _pump(tester, [_session('one', client)]);
    await _menu(tester, 'reference');
    client.refusal = 'The reference was not sent: no such revision.';
    await _send(tester, 'Explain');
    expect(find.textContaining('no such revision'), findsOneWidget);
    expect(_draft(tester), 'Explain');
    expect(_key('composer-reference-0'), findsOneWidget);
    expect(_key('sent-reference-0'), findsNothing, reason: 'no failed message is left behind');
    await _noticeGone(tester);

    await tester.tap(_key('composer-send-btn'));
    await tester.pumpAndSettle();
    expect(client.sent, hasLength(2));
    expect(client.sent[1].id, client.sent[0].id);
    expect(client.sent[1].text, client.sent[0].text);
    expect(_key('composer-reference-0'), findsNothing);
  });

  testWidgets('a newer revision asks before anything is sent: keep the staged one', (tester) async {
    final session = _session('one', client);
    await _pump(tester, [session]);
    await _selectRow(tester, 'r2');
    await _menu(tester, 'reference-selection');
    session.state = session.state.copyWith(
      entries: [
        ...session.state.entries,
        ..._turn(
          _render(2, [
            {
              'id': 'r2',
              'cells': ['db', 70],
            },
          ]),
        ),
      ],
    );
    await tester.pumpAndSettle();
    expect(find.text('Revision 2 is newer.'), findsOneWidget);
    await _send(tester, 'Why?');
    expect(client.sent, isEmpty);
    expect(_draft(tester), 'Why?');
    await _noticeGone(tester);

    await tester.tap(_key('composer-reference-0-keep'));
    await tester.pumpAndSettle();
    expect(find.text('Revision 2 is newer.'), findsNothing);
    await tester.tap(_key('composer-send-btn'));
    await tester.pumpAndSettle();
    expect(client.sent.single.text, contains('"revision":1'));
    expect(client.sent.single.text, contains('640'));
  });

  testWidgets('a newer revision: move to it, or only keep when the selection is gone', (tester) async {
    final session = _session('one', client);
    await _pump(tester, [session]);
    await _selectRow(tester, 'r2');
    await _menu(tester, 'reference-selection');
    void publish(int revision, List<Object> rows) =>
        session.state = session.state.copyWith(entries: [...session.state.entries, ..._turn(_render(revision, rows))]);
    publish(2, [
      {
        'id': 'r2',
        'cells': ['db', 70],
      },
    ]);
    await tester.pumpAndSettle();
    await tester.tap(_key('composer-reference-0-move'));
    await tester.pumpAndSettle();
    expect(find.text('Latency report · rev. 2 · 1 selected'), findsOneWidget);

    publish(3, const []);
    await tester.pumpAndSettle();
    expect(find.text('Revision 3 no longer holds the whole selection.'), findsOneWidget);
    expect(_key('composer-reference-0-move'), findsNothing);
    expect(find.text('Latency report · rev. 2 · 1 selected'), findsOneWidget);
  });

  testWidgets('a revision the reader saved counts as newer and can be moved to', (tester) async {
    final session = _session('one', client);
    await _pump(tester, [session], daemon: client);
    await _selectRow(tester, 'r2');
    await _menu(tester, 'reference-selection');
    session.state = session.state.copyWith(
      surfaceEdits: const [
        SurfaceEditRef(
          surfaceId: 'latency',
          revision: 2,
          toolCallId: 'edit_1',
          title: 'Latency report',
          alternative: 'Latency by service.',
        ),
      ],
    );
    await tester.pumpAndSettle();
    expect(find.text('Revision 2 is newer.'), findsOneWidget);
    await tester.tap(_key('composer-reference-0-move'));
    await tester.pumpAndSettle();
    await _send(tester, 'Why?');
    expect(client.sent.single.text, contains('"revision":2,"toolCallId":"edit_1"'));
    expect(client.sent.single.text, contains('"type":"native"'));
  });

  testWidgets('each session keeps its own references, and a read-only one offers none', (tester) async {
    final container = await _pump(tester, [_session('one', client), _session('two', client, readOnly: true)]);
    await _menu(tester, 'reference');
    container.read(_shown.notifier).state = 'two';
    await tester.pumpAndSettle();
    expect(_key('composer-reference-0'), findsNothing);
    // Its menu still copies and exports, and offers no reference.
    await tester.tap(_key('surface-actions-latency'));
    await tester.pumpAndSettle();
    expect(_key('surface-action-reference'), findsNothing);
    await tester.tapAt(Offset.zero);
    await tester.pumpAndSettle();
    container.read(_shown.notifier).state = 'one';
    await tester.pumpAndSettle();
    expect(_key('composer-reference-0'), findsOneWidget);
  });

  testWidgets('a view-only device is offered no reference', (tester) async {
    await _pump(tester, [_session('one', client)], viewOnly: true);
    await tester.tap(_key('surface-actions-latency'));
    await tester.pumpAndSettle();
    expect(_key('surface-action-copy-source'), findsOneWidget);
    expect(_key('surface-action-reference'), findsNothing);
  });

  testWidgets('a follow-up and /visualize carry the reference; other commands do not', (tester) async {
    final session = _session('one', client);
    await _pump(tester, [session]);
    await _menu(tester, 'reference');
    await tester.tap(_key('composer-input-area'));
    await tester.enterText(
      find.descendant(of: _key('composer-input-area'), matching: find.byType(TextField)),
      '/side ',
    );
    await tester.pumpAndSettle();
    await tester.tap(_key('composer-send-btn'));
    await tester.pumpAndSettle();
    expect(client.sent, isEmpty);
    expect(_key('composer-reference-0'), findsOneWidget);
    await _noticeGone(tester);
    await tester.tap(_key('composer-command-chip-remove'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(of: _key('composer-input-area'), matching: find.byType(TextField)),
      '/visualize the queue',
    );
    await tester.pumpAndSettle();
    await tester.tap(_key('composer-send-btn'));
    await tester.pumpAndSettle();
    expect(client.sent.single.text, contains('the queue'));
    expect(client.sent.single.text, contains('PiFrame references: '));
  });
}
