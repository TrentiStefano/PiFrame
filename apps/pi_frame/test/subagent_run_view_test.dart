import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame/data/daemon/daemon_providers.dart';
import 'package:pi_frame/data/daemon/pcp_client.dart';
import 'package:pi_frame/domain/session/agent_status.dart';
import 'package:pi_frame/domain/session/session_state.dart';
import 'package:pi_frame/features/transcript/steps_group.dart';
import 'package:pi_frame/features/transcript/subagent_panel.dart';
import 'package:pi_frame/features/transcript/subagents_provider.dart';
import 'package:pi_frame/features/transcript/workflows_provider.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

class _StepsClient extends PcpClient {
  _StepsClient() : super(port: 0, token: 'test');
  final requests = <(String, String)>[];

  @override
  DaemonConnectionState get state => DaemonConnectionState.connected;

  @override
  Future<Map<String, dynamic>> listSessions({String? query, int? limit}) async => {'sessions': <dynamic>[]};

  // The agent list comes from the test; the daemon's copy would replace it.
  @override
  Future<({List<Map<String, dynamic>> subagents, Map<String, dynamic> live})> getSubagentsWithLive(
    String sessionId,
  ) async => throw StateError('not used');

  @override
  Future<List<Map<String, dynamic>>> getSubagentEntries(String sessionId, String childSessionId) async {
    requests.add((sessionId, childSessionId));
    return [
      {'id': 'u1', 'role': 'user', 'content': 'Fix the ARM64 build', 'timestamp': 1000},
      {
        'id': 'a1',
        'role': 'assistant',
        'timestamp': 2000,
        'content': [
          {'type': 'text', 'text': 'Starting the build.'},
          {
            'type': 'toolCall',
            'id': 'call-1',
            'name': 'bash',
            'arguments': {'command': 'ninja -C build'},
          },
        ],
      },
      {
        'id': 't1',
        'role': 'toolResult',
        'toolCallId': 'call-1',
        'toolName': 'bash',
        'timestamp': 3000,
        'content': [
          {'type': 'text', 'text': '{"bash_n_rc": 0}'},
        ],
      },
      {
        'id': 'a2',
        'role': 'assistant',
        'timestamp': 4000,
        'content': [
          {'type': 'text', 'text': 'The build is green.'},
        ],
      },
    ];
  }
}

class _FixedSubagents extends SubagentsNotifier {
  _FixedSubagents(super.ref, super.sessionId, List<SubagentItem> agents) {
    state = agents;
  }
}

const _startedAt = 1000000;
const _updatedAt = _startedAt + 177000;

const _agent = SubagentItem(
  id: 'agent-1',
  name: 'Fix container wrapper',
  agentType: 'worker',
  model: 'claude-haiku-5.5',
  cost: 0.0278,
  status: 'completed',
  output: '{"bash_n_rc": 0}',
  childSessionId: 'child-1',
  startedAt: _startedAt,
  updatedAt: _updatedAt,
);

Future<_StepsClient> _pumpPanel(WidgetTester tester, {double? width}) async {
  final client = _StepsClient();
  final container = ProviderContainer(
    overrides: [
      pcpClientProvider.overrideWithValue(client),
      sessionStateFamily('parent').overrideWith(
        (ref) =>
            SessionStateNotifier('parent', null)
              ..state = const SessionState(sessionId: 'parent', cwd: '/repo', agentStatus: AgentStatus.settled),
      ),
      subagentsFamily('parent').overrideWith((ref) => _FixedSubagents(ref, 'parent', const [_agent])),
      workflowsFamily('parent').overrideWith((ref) => const <WorkflowItem>[]),
    ],
  );
  addTearDown(() {
    container.dispose();
    client.dispose();
  });
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: ThemeData.dark().copyWith(extensions: const [FrameTokens.dark]),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: width,
              child: const AgentActivityPanel(sessionId: 'parent'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  // A finished agent sits in the collapsed "Completed subagents" group.
  await tester.tap(find.byKey(const ValueKey('agent-tree-completed-toggle')));
  await tester.pumpAndSettle();
  return client;
}

void main() {
  // Issue #145: an expanded agent showed one raw text box; it now shows its
  // run the way the chat shows a turn.
  testWidgets('an expanded agent shows its steps grouped like the chat', (tester) async {
    final client = await _pumpPanel(tester);
    await tester.tap(find.byKey(const ValueKey('subagent-card-agent-1')));
    await tester.pumpAndSettle();

    expect(client.requests, [('parent', 'child-1')]);
    final run = find.byKey(const ValueKey('subagent-run-agent-1'));
    expect(find.descendant(of: run, matching: find.byType(StepsGroup)), findsOneWidget);
    expect(find.descendant(of: run, matching: find.text('The build is green.', findRichText: true)), findsOneWidget);
    // The tool's raw result stays inside its collapsed step.
    expect(find.text('{"bash_n_rc": 0}'), findsNothing);
  });

  testWidgets('the timer shares a line with the agent type, model and cost', (tester) async {
    await _pumpPanel(tester);
    final metaLine = find.byKey(const ValueKey('agent-meta-agent-1'));
    final elapsed = formatAgentElapsed(_startedAt, _updatedAt);
    expect(find.descendant(of: metaLine, matching: find.text(elapsed)), findsOneWidget);
    expect(find.descendant(of: metaLine, matching: find.text('worker · claude-haiku-5.5')), findsOneWidget);
    expect(find.descendant(of: metaLine, matching: find.text(r' · $0.0278')), findsOneWidget);
    expect(find.text(elapsed), findsOneWidget, reason: 'The timer is no longer under the status label');
    final metaCenter = tester.getCenter(find.descendant(of: metaLine, matching: find.text(elapsed)));
    final typeCenter = tester.getCenter(find.text('worker · claude-haiku-5.5'));
    expect(metaCenter.dy, typeCenter.dy);
  });

  // In a narrow pane the meta line ran out of room and cut the cost to "$0…".
  testWidgets('a narrow pane shortens the model name, never the cost or the timer', (tester) async {
    await _pumpPanel(tester, width: 300);
    final metaLine = find.byKey(const ValueKey('agent-meta-agent-1'));
    bool clipped(Finder text) =>
        tester.renderObject<RenderParagraph>(find.descendant(of: metaLine, matching: text)).didExceedMaxLines;

    expect(clipped(find.text('worker · claude-haiku-5.5')), isTrue, reason: 'The model name gives way first');
    expect(clipped(find.text(r' · $0.0278')), isFalse);
    expect(clipped(find.text(formatAgentElapsed(_startedAt, _updatedAt))), isFalse);
    // The shortened name uses all the room left: no gap opens before the timer.
    final costRight = tester.getTopRight(find.descendant(of: metaLine, matching: find.text(r' · $0.0278'))).dx;
    final timerLeft = tester
        .getTopLeft(find.descendant(of: metaLine, matching: find.text(formatAgentElapsed(_startedAt, _updatedAt))))
        .dx;
    expect(timerLeft - costRight, lessThanOrEqualTo(8));
  });
}
