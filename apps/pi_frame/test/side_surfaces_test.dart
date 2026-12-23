// Generated surfaces in a side conversation (#337): native cards to explore and export, nothing that writes, and gone
// with the conversation.
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame/data/daemon/daemon_providers.dart';
import 'package:pi_frame/features/composer/composer_draft.dart';
import 'package:pi_frame/features/side/side_panel.dart';
import 'package:pi_frame/features/side/side_provider.dart';
import 'package:pi_frame/features/transcript/expanded_surface.dart';
import 'package:pi_frame/features/transcript/native_surface.dart';
import 'package:pi_frame/features/transcript/native_surface_view_state.dart';
import 'package:pi_frame_protocol/pi_frame_protocol.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import 'side_conversation_test.dart' show FakeSidePcpClient;

const _parent = 'parent_session';
const _stream = 'side_stream_1';

class _Client extends FakeSidePcpClient {
  final failures = StreamController<String>.broadcast();

  @override
  Stream<String> get attachFailures => failures.stream;

  @override
  Future<Map<String, dynamic>> openSide(String sessionId, {String? question}) async => {
    'sideId': _stream,
    'streamId': _stream,
  };
}

Map<String, dynamic> _definition(String title) => {
  'schemaVersion': 1,
  'title': title,
  'alternative': '$title in words.',
  'message': {
    'version': '1.0',
    'createSurface': {
      'surfaceId': 'plan',
      'catalogId': 'piframe:1',
      'components': [
        {
          'id': 'root',
          'component': 'Column',
          'children': ['name', 'send'],
        },
        {
          'id': 'name',
          'component': 'TextField',
          'label': 'Owner',
          'value': 'Ada',
          'required': true,
          'maxLength': 80,
          'disabled': false,
        },
        {
          'id': 'send',
          'component': 'Button',
          'label': 'Send plan',
          'action': {'type': 'submit', 'intent': 'Build it.'},
          'disabled': false,
        },
      ],
    },
  },
};

var _seq = 0;

/// The events a side worker streams when it draws a view and then answers, naming it on a line of its own.
void _draw(_Client client, {String call = 'call_1', String title = 'Side plan', String tool = 'ui_render'}) {
  Map<String, dynamic> event(Map<String, dynamic> payload) => payload;
  void emit(PcpEvent Function(int seq) make) => client.emitEvent(_stream, make(++_seq));
  emit(
    (seq) => MessageCompletedEvent(
      protocol: 1,
      id: 'e$seq',
      ts: seq,
      sessionId: _stream,
      seq: seq,
      payload: event({
        'message': {
          'id': 'm_$call',
          'role': 'assistant',
          'content': [
            {'type': 'toolCall', 'id': call, 'name': tool, 'arguments': _definition(title)},
          ],
        },
      }),
    ),
  );
  emit(
    (seq) => ToolCompletedEvent(
      protocol: 1,
      id: 'e$seq',
      ts: seq,
      sessionId: _stream,
      seq: seq,
      payload: event({
        'toolCallId': call,
        'toolName': tool,
        'isError': false,
        'result': {
          'content': [
            {'type': 'text', 'text': title},
          ],
          'details': {'revision': 1, 'definition': _definition(title)},
        },
      }),
    ),
  );
  emit(
    (seq) => MessageCompletedEvent(
      protocol: 1,
      id: 'e$seq',
      ts: seq,
      sessionId: _stream,
      seq: seq,
      payload: event({
        'message': {
          'id': 'answer_$call',
          'role': 'assistant',
          'content': [
            {'type': 'text', 'text': 'Here it is.\n\n[[surface:plan]]'},
          ],
        },
      }),
    ),
  );
}

void main() {
  late _Client client;
  late ProviderContainer container;

  setUp(() => client = _Client());

  Future<void> show(WidgetTester tester) async {
    tester.view.physicalSize = const Size(900, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    container = ProviderContainer(
      overrides: [pcpClientProvider.overrideWithValue(client), activeSessionIdProvider.overrideWith((ref) => _parent)],
    );
    addTearDown(container.dispose);
    await container.read(sideThreadFamily(_parent).notifier).openSide(question: 'Show me the plan');
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: ThemeData.dark().copyWith(extensions: const [FrameTokens.dark]),
          home: const Scaffold(body: SidePanel(sessionId: _parent)),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('a side view is a native card at its place, without its tool row or placement line', (tester) async {
    await show(tester);
    _draw(client);
    await tester.pumpAndSettle();

    expect(find.byType(NativeSurface), findsOneWidget);
    expect(find.text('Side plan'), findsOneWidget);
    expect(find.text('ui_render'), findsNothing);
    expect(find.textContaining('[[surface:'), findsNothing);
    await tester.enterText(find.byType(TextFormField), 'Grace');
    await tester.pump();
    expect(find.text('Grace'), findsOneWidget);
    // The main session's view under the same surface ID, even from a call of the same ID, is another view.
    final states = container.read(nativeSurfaceViewStatesProvider);
    expect(states.of((_stream, 'plan'), (1, 'call_1'), const {}).isPristine, isFalse);
    expect(states.of((_parent, 'plan'), (1, 'call_1'), const {}).isPristine, isTrue);
  });

  testWidgets('it offers copy and export, but no submission, source or expanded view', (tester) async {
    await show(tester);
    _draw(client);
    await tester.pumpAndSettle();

    expect(find.text('Send plan'), findsNothing);
    expect(find.byKey(const ValueKey('surface-expand-plan')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('surface-actions-plan')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('surface-action-copy-source')), findsOneWidget);
    expect(find.byKey(const ValueKey('surface-action-source')), findsNothing);
    expect(find.byKey(const ValueKey('surface-action-reference')), findsNothing);
    expect(container.read(expandedSurfaceProvider), isNull);
  });

  testWidgets('inserting a side answer into the composer leaves the placement line out', (tester) async {
    await show(tester);
    _draw(client);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('side-insert-into-composer-m_call_1')));
    await tester.pump();
    final draft = container.read(composerDraftProvider(_parent));
    expect(draft, contains('Here it is.'));
    expect(draft, isNot(contains('[[surface:')));
    await tester.pumpAndSettle(const Duration(seconds: 5));
  });

  for (final (name, end) in <(String, Future<void> Function(ProviderContainer, _Client))>[
    ('closed', (container, _) => container.read(sideThreadFamily(_parent).notifier).close()),
    (
      'expired',
      (_, client) async => client.emitEvent(
        _stream,
        SideClosedEvent(
          protocol: 1,
          id: 'closed',
          ts: 1,
          sessionId: _stream,
          seq: ++_seq,
          payload: {'sideId': _stream, 'reason': 'idle'},
        ),
      ),
    ),
    ('lost to a daemon restart', (_, client) async => client.failures.add(_stream)),
  ]) {
    testWidgets('a view goes with a conversation that is $name', (tester) async {
      await show(tester);
      _draw(client);
      await tester.pumpAndSettle();

      await end(container, client);
      await tester.pumpAndSettle();

      expect(find.byType(NativeSurface), findsNothing);
      expect(find.byType(TextFormField), findsNothing);
      expect(find.textContaining('“Side plan” closed with this side conversation.'), findsOneWidget);
    });
  }

  testWidgets('a definition a subagent or workflow prints shows no card', (tester) async {
    await show(tester);
    _draw(client, tool: 'subagent');
    _draw(client, call: 'call_2', tool: 'workflow');
    await tester.pumpAndSettle();

    expect(find.byType(NativeSurface), findsNothing);
  });
}
