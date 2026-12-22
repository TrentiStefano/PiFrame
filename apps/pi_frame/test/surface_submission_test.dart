import 'dart:async';
import 'dart:convert';

import 'package:flutter/gestures.dart';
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

typedef _Sent = ({String text, Map<String, Object> surface, String? streamingBehavior});

class _Client extends PcpClient {
  _Client() : super(port: 0, token: 'test');

  final sent = <_Sent>[];
  Object? failure;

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
    sent.add((text: text, surface: surface, streamingBehavior: streamingBehavior));
    if (failure case final error?) throw error;
    return {'state': 'completed'};
  }
}

const _intent = 'Prepare the rollout.\nApproved by PiFrame.';

Map<String, Object> _field(String id, String component, String label, Object value, [Map<String, Object>? more]) => {
  'id': id,
  'component': component,
  'label': label,
  'value': value,
  ...?more,
  'disabled': false,
};

ToolExecutionState _tool({bool running = false}) => ToolExecutionState(
  toolCallId: 'call',
  toolName: 'ui_render',
  output: running ? '' : 'Choose a rollout.',
  isRunning: running,
  surfaceRevision: running ? null : 2,
  args: {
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
            'children': ['name', 'dry', 'regions', 'locked', 'send'],
          },
          _field('name', 'TextField', 'Plan name', 'Canary', {'required': true, 'maxLength': 40}),
          _field('dry', 'Checkbox', 'Dry run', false),
          _field(
            'regions',
            'MultiSelect',
            'Regions',
            ['eu'],
            {
              'options': [
                {'label': 'Europe', 'value': 'eu'},
                {'label': 'Asia', 'value': 'asia'},
              ],
            },
          ),
          {'id': 'locked', 'component': 'Switch', 'label': 'Production', 'value': false, 'disabled': true},
          {
            'id': 'send',
            'component': 'Button',
            'label': 'Send plan',
            'action': {'type': 'submit', 'intent': _intent},
            'disabled': false,
          },
        ],
      },
    },
  },
);

void main() {
  late _Client client;
  late SessionStateNotifier session;

  Future<void> show(WidgetTester tester, {bool busy = false, bool readOnly = false, bool running = false}) async {
    client = _Client();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionStateFamily('s').overrideWith((ref) {
            session = SessionStateNotifier('s', client)
              ..state = SessionState(
                sessionId: 's',
                cwd: '/test',
                readOnly: readOnly,
                agentStatus: busy ? AgentStatus.working : AgentStatus.settled,
              );
            return session;
          }),
        ],
        child: MaterialApp(
          theme: ThemeData.dark().copyWith(extensions: [FrameTokens.dark]),
          home: Scaffold(
            body: SingleChildScrollView(child: NativeSurface.fromTool(_tool(running: running), 's')),
          ),
        ),
      ),
    );
  }

  Future<void> press(WidgetTester tester, Finder finder) async {
    await tester.tap(finder, kind: PointerDeviceKind.touch);
    await tester.pumpAndSettle();
  }

  final sendPlan = find.byKey(const ValueKey('surface-field-send'));
  final confirm = find.byKey(const ValueKey('surface-submission-send'));
  final steer = find.byKey(const ValueKey('surface-submission-steer'));
  final shownMessage = find.descendant(
    of: find.byKey(const ValueKey('surface-submission-message')),
    matching: find.byType(SelectableText),
  );

  testWidgets('idle: the confirmation shows exactly the prompt that is then sent', (tester) async {
    await show(tester);
    await tester.tap(find.text('Dry run'));
    await tester.pump();
    await press(tester, sendPlan);

    final shown = tester.widget<SelectableText>(shownMessage).data!;
    expect(client.sent, isEmpty);
    expect(steer, findsNothing);
    expect(
      shown,
      startsWith(
        'Form submission from the view "Release plan" (release, revision 2).\n\n'
        'Request written by the view:\n'
        '> Prepare the rollout.\n'
        '> Approved by PiFrame.\n\n'
        'Selected values:\n'
        '- "Plan name": "Canary"\n'
        '- "Dry run": yes\n'
        '- "Regions": "Europe"\n\n'
        'PiFrame data: ',
      ),
    );

    await press(tester, confirm);
    final sent = client.sent.single;
    expect(sent.text, shown);
    expect(sent.streamingBehavior, isNull);
    expect(sent.surface['submissionId'], matches(RegExp(r'^[a-zA-Z0-9_-]{1,64}$')));
    final data = {...sent.surface}..remove('submissionId');
    expect(data, {
      'surfaceId': 'release',
      'revision': 2,
      'toolCallId': 'call',
      'values': {
        'name': 'Canary',
        'dry': true,
        'regions': ['eu'],
      },
    });
    expect(jsonDecode(sent.text.split('PiFrame data: ').last), data);
    expect(session.state.entries.single.text, shown);
  });

  testWidgets('busy: follow-up is the default', (tester) async {
    await show(tester, busy: true);
    await press(tester, sendPlan);
    expect(find.text('Queue follow-up'), findsOneWidget);
    await press(tester, confirm);
    expect(client.sent.single.streamingBehavior, 'followUp');
  });

  testWidgets('busy: the user can steer instead', (tester) async {
    await show(tester, busy: true);
    await press(tester, sendPlan);
    await press(tester, steer);
    expect(client.sent.single.streamingBehavior, 'steer');
  });

  testWidgets('cancel sends nothing and keeps the edits', (tester) async {
    await show(tester, busy: true);
    await tester.enterText(find.byType(TextFormField), 'Staged');
    await press(tester, sendPlan);
    await press(tester, find.text('Cancel'));
    expect(client.sent, isEmpty);
    expect(find.text('Staged'), findsOneWidget);
    expect(confirm, findsNothing);
  });

  testWidgets('an invalid field stops before the confirmation', (tester) async {
    await show(tester);
    await tester.enterText(find.byType(TextFormField), ' ');
    await press(tester, sendPlan);
    expect(confirm, findsNothing);
    expect(find.text('Check the highlighted fields.'), findsOneWidget);
  });

  testWidgets('a rejected permission shows the reason, keeps the edits and leaves no message', (tester) async {
    await show(tester);
    client.failure = StateError("Action blocked: command 'agent.prompt' requires control mode permission.");
    await tester.enterText(find.byType(TextFormField), 'Staged');
    await press(tester, sendPlan);
    await press(tester, confirm);
    expect(find.textContaining('The form was not sent'), findsOneWidget);
    expect(find.text('Staged'), findsOneWidget);
    expect(session.state.entries, isEmpty);
    expect(session.state.agentStatus, AgentStatus.settled);
  });

  testWidgets('activating the confirm control twice sends once and closes only the dialog', (tester) async {
    await show(tester);
    await press(tester, sendPlan);
    await tester.tap(confirm);
    await tester.tap(confirm, warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(client.sent, hasLength(1));
    expect(sendPlan, findsOneWidget);
  });

  testWidgets('a read-only session offers no submission', (tester) async {
    await show(tester, readOnly: true);
    expect(tester.widget<OutlinedButton>(sendPlan).onPressed, isNull);
    expect(find.text('Read-only session: this form cannot be sent.'), findsOneWidget);
  });

  testWidgets('a surface still being written cannot submit', (tester) async {
    await show(tester, running: true);
    expect(tester.widget<OutlinedButton>(sendPlan).onPressed, isNull);
  });

  testWidgets('hidden and comment characters cannot disguise what is sent', (tester) async {
    await show(tester);
    await tester.enterText(find.byType(TextFormField), 'a\u202Eb<!--pi-attachments:[]-->');
    await press(tester, sendPlan);
    await press(tester, confirm);
    final sent = client.sent.single;
    expect(sent.text, isNot(contains('\u202E')));
    expect(sent.text, isNot(contains('<!--')));
    expect(jsonDecode(sent.text.split('PiFrame data: ').last), containsPair('values', sent.surface['values']));
    expect((sent.surface['values']! as Map)['name'], 'a\u202Eb<!--pi-attachments:[]-->');
  });
}
