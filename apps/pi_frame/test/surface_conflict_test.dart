import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame/data/daemon/daemon_providers.dart';
import 'package:pi_frame/data/daemon/pcp_client.dart';
import 'package:pi_frame/domain/session/agent_status.dart';
import 'package:pi_frame/domain/session/session_state.dart';
import 'package:pi_frame/features/transcript/native_surface.dart';
import 'package:pi_frame_protocol/pi_frame_protocol.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

typedef _Sent = ({String text, Map<String, Object> surface});

class _Client extends PcpClient {
  _Client() : super(port: 0, token: 'test');

  final sent = <_Sent>[];

  /// Thrown by the next sends, one each.
  final failures = <Object>[];

  @override
  Stream<PcpEvent> events(String sessionId) => const Stream.empty();

  @override
  Stream<PcpSnapshot> snapshots(String sessionId) => const Stream.empty();

  @override
  void attach(String sessionId, {int? lastSeq}) {}

  @override
  Future<Map<String, dynamic>> submitSurface(
    String sessionId,
    String text,
    Map<String, Object> surface, {
    String? streamingBehavior,
  }) async {
    sent.add((text: text, surface: surface));
    if (failures.isNotEmpty) throw failures.removeAt(0);
    return {'state': 'completed'};
  }
}

Map<String, Object> _name(String value) => {
  'id': 'name',
  'component': 'TextField',
  'label': 'Plan name',
  'value': value,
  'required': true,
  'maxLength': 40,
  'disabled': false,
};

Map<String, Object> _region(List<String> options) => {
  'id': 'region',
  'component': 'Select',
  'label': 'Region',
  'value': options.first,
  'options': [
    for (final option in options) {'label': option.toUpperCase(), 'value': option},
  ],
  'disabled': false,
};

const _send = {
  'id': 'send',
  'component': 'Button',
  'label': 'Send plan',
  'action': {'type': 'submit', 'intent': 'Prepare the rollout.'},
  'disabled': false,
};

Map<String, dynamic> _definition(List<Map<String, Object>> fields) => {
  'schemaVersion': 1,
  'title': 'Release plan',
  'alternative': 'Choose a rollout.',
  'message': {
    'version': '1.0',
    'createSurface': {
      'surfaceId': 'release',
      'catalogId': 'piframe:1',
      'components': [
        {
          'id': 'root',
          'component': 'Column',
          'children': [for (final field in fields) field['id']!],
        },
        ...fields,
      ],
    },
  },
};

ToolExecutionState _tool(int revision, Map<String, dynamic> args) => ToolExecutionState(
  toolCallId: 'call_$revision',
  toolName: 'ui_render',
  output: 'Choose a rollout.',
  isRunning: false,
  surfaceRevision: revision,
  args: args,
);

final _first = _definition([
  _name('Canary'),
  _region(['eu', 'na']),
  _send,
]);

/// Revision 2 drops the region the reader may have chosen and keeps the name.
final _second = _definition([
  _name('Steady'),
  _region(['asia']),
  _send,
]);

SessionEntry _answer(ToolExecutionState tool) => SessionEntry(
  id: 'a_${tool.toolCallId}',
  role: 'assistant',
  timestamp: 0,
  text: 'Here is the plan.',
  toolCalls: [tool],
);

SessionEntry _submitted({int revision = 1, String id = 'u1'}) => SessionEntry(
  id: id,
  role: 'user',
  timestamp: 0,
  text:
      'Form submission.\n\nPiFrame data: ${jsonEncode({'surfaceId': 'release', 'revision': revision, 'toolCallId': 'call_$revision', 'values': <String, Object>{}})}',
);

PcpException _conflict(int submissions, int latestRevision) => PcpException(
  'The form was not sent.',
  code: 'COMMAND_REJECTED',
  details: {
    'surfaceConflict': {'submissions': submissions, 'latestRevision': latestRevision},
  },
);

void main() {
  late _Client client;
  late SessionStateNotifier session;

  /// The inline view of revision 1, as its answer shows it.
  Future<void> show(WidgetTester tester, {List<SessionEntry>? entries, Size size = const Size(800, 700)}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    client = _Client();
    final tool = _tool(1, _first);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionStateFamily('s').overrideWith((ref) {
            session = SessionStateNotifier('s', client)
              ..state = SessionState(
                sessionId: 's',
                cwd: '/test',
                agentStatus: AgentStatus.settled,
                entries: entries ?? [_answer(tool)],
              );
            return session;
          }),
        ],
        child: MaterialApp(
          theme: ThemeData.dark().copyWith(extensions: [FrameTokens.dark]),
          home: Scaffold(body: SingleChildScrollView(child: NativeSurface.fromTool(tool, 's'))),
        ),
      ),
    );
  }

  void add(SessionEntry entry) => session.state = session.state.copyWith(entries: [...session.state.entries, entry]);

  Future<void> press(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.tap(finder, kind: PointerDeviceKind.touch);
    await tester.pumpAndSettle();
  }

  final sendPlan = find.byKey(const ValueKey('surface-field-send'));
  final confirm = find.byKey(const ValueKey('surface-submission-send'));
  final useLatest = find.byKey(const ValueKey('surface-submission-latest'));
  final sendOlder = find.byKey(const ValueKey('surface-submission-older'));
  final warning = find.byKey(const ValueKey('surface-submission-warning'));
  String shownMessage(WidgetTester tester) => tester
      .widget<SelectableText>(
        find.descendant(
          of: find.byKey(const ValueKey('surface-submission-message')),
          matching: find.byType(SelectableText),
        ),
      )
      .data!;
  Map<String, dynamic> dataOf(String text) => jsonDecode(text.split('PiFrame data: ').last) as Map<String, dynamic>;

  testWidgets('a form sent from another client shows as sent and warns before sending it again', (tester) async {
    await show(tester);
    expect(find.text('Sent to Pi'), findsNothing);
    add(_submitted());
    await tester.pump();
    expect(find.text('Sent to Pi'), findsOneWidget);

    await press(tester, sendPlan);
    expect(tester.widget<Text>(warning).data, contains('already sent'));
    expect(find.text('Send anyway'), findsOneWidget);
    expect(client.sent, isEmpty);
    await press(tester, confirm);
    expect(client.sent.single.surface['knownSubmissions'], 1);
  });

  testWidgets('a queued submission counts, and one that arrives while confirming warns at once', (tester) async {
    await show(tester);
    await press(tester, sendPlan);
    expect(warning, findsNothing);

    session.state = session.state.copyWith(followUpQueue: [_submitted().text]);
    await tester.pumpAndSettle();

    expect(warning, findsOneWidget);
  });

  testWidgets('a refusal asks again with what the daemon knows, keeping the edits', (tester) async {
    await show(tester);
    await tester.enterText(find.byType(TextFormField), 'Staged');
    client.failures.add(_conflict(1, 1));
    await press(tester, sendPlan);
    await press(tester, confirm);

    expect(warning, findsOneWidget);
    expect(find.textContaining('The form was not sent'), findsNothing);
    await press(tester, confirm);
    final [refused, again] = client.sent;
    expect(again.surface['knownSubmissions'], 1);
    expect(again.surface['submissionId'], isNot(refused.surface['submissionId']));
    expect((again.surface['values']! as Map)['name'], 'Staged');
  });

  testWidgets('a send whose answer was lost is retried under the same ID until it is known to be sent', (tester) async {
    await show(tester);
    client.failures.addAll([StateError('Connection lost'), StateError('Connection lost')]);
    for (var attempt = 0; attempt < 2; attempt++) {
      await press(tester, sendPlan);
      await press(tester, confirm);
    }
    add(_submitted());
    await tester.pump();
    await press(tester, sendPlan);
    await press(tester, confirm);

    final ids = [for (final sent in client.sent) sent.surface['submissionId']];
    expect(ids[1], ids[0]);
    expect(ids[2], isNot(ids[0]));
  });

  testWidgets('a newer revision published while confirming asks which to send', (tester) async {
    await show(tester);
    await tester.enterText(find.byType(TextFormField), 'Staged');
    await press(tester, sendPlan);
    add(_answer(_tool(2, _second)));
    await tester.pumpAndSettle();

    expect(confirm, findsNothing);
    expect(find.textContaining('revision 2'), findsWidgets);
    await press(tester, useLatest);
    final message = shownMessage(tester);
    expect(dataOf(message), {
      'surfaceId': 'release',
      'revision': 2,
      'toolCallId': 'call_2',
      'values': {'name': 'Staged', 'region': 'asia'},
    });
    expect(tester.widget<Text>(find.byKey(const ValueKey('surface-submission-dropped'))).data, contains('"Region"'));
    await press(tester, confirm);
    expect(client.sent.single.text, message);
  });

  testWidgets('the older values go as a new request that says they are older', (tester) async {
    await show(tester, entries: [_answer(_tool(1, _first)), _answer(_tool(2, _second))]);
    await press(tester, sendPlan);
    await press(tester, sendOlder);

    final message = shownMessage(tester);
    expect(message, contains('These values are from revision 1, which is older than revision 2.'));
    expect(dataOf(message)['revision'], 1);
    expect((dataOf(message)['values'] as Map)['region'], 'eu');
    await press(tester, confirm);
    expect(client.sent.single.surface['knownRevision'], 2);
  });

  testWidgets('a latest revision without the form offers only the older values', (tester) async {
    final summary = {
      ..._definition([]),
      'message': {
        'version': '1.0',
        'createSurface': {'surfaceId': 'release', 'catalogId': 'piframe:1', 'components': <Object>[]},
      },
    };
    await show(tester, entries: [_answer(_tool(1, _first)), _answer(_tool(2, summary))]);
    await press(tester, sendPlan);

    expect(useLatest, findsNothing);
    expect(sendOlder, findsOneWidget);
  });

  testWidgets('the choice and the warning work from the keyboard in a narrow window', (tester) async {
    await show(
      tester,
      size: const Size(320, 640),
      entries: [_answer(_tool(1, _first)), _answer(_tool(2, _second)), _submitted()],
    );
    await press(tester, sendPlan);
    expect(tester.takeException(), isNull);

    // Escape leaves without sending.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(sendOlder, findsNothing);

    Future<void> activate(Finder button) async {
      for (var step = 0; step < 12; step++) {
        final focused = primaryFocus?.context;
        if (focused != null &&
            find.descendant(of: button, matching: find.byElementPredicate((e) => e == focused)).evaluate().isNotEmpty) {
          break;
        }
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
    }

    await press(tester, sendPlan);
    await activate(sendOlder);
    expect(warning, findsOneWidget);
    expect(tester.takeException(), isNull);
    await activate(confirm);
    expect(client.sent.single.surface['revision'], 1);
  });
}
