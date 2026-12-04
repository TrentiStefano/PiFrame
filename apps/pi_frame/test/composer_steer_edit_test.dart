import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame/data/daemon/daemon_providers.dart';
import 'package:pi_frame/data/daemon/pcp_client.dart';
import 'package:pi_frame/domain/session/agent_status.dart';
import 'package:pi_frame/domain/session/session_state.dart';
import 'package:pi_frame/features/composer/composer.dart';
import 'package:pi_frame_protocol/pi_frame_protocol.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

/// A daemon steer queue that the agent drains: a queued steer message is delivered at the agent's next step.
class SteerQueueClient extends PcpClient {
  final queue = <String>[];
  final delivered = <String>[];

  SteerQueueClient() : super(port: 0, token: 'test');

  @override
  Stream<PcpEvent> events(String sessionId) => const Stream.empty();

  @override
  Stream<PcpSnapshot> snapshots(String sessionId) => const Stream.empty();

  @override
  void attach(String sessionId, {int? lastSeq}) {}

  @override
  Future<Map<String, dynamic>> sendPrompt(
    String sessionId,
    String text, {
    String? streamingBehavior,
    List<dynamic>? images,
  }) async {
    if (streamingBehavior == 'steer') queue.add(text);
    return {'state': 'completed'};
  }

  @override
  Future<Map<String, dynamic>> clearQueue(String sessionId) async {
    queue.clear();
    return {'state': 'completed'};
  }

  /// The agent's next step: it takes the first queued steer message.
  void agentTakesNextSteer() {
    if (queue.isNotEmpty) delivered.add(queue.removeAt(0));
  }
}

void main() {
  Future<SteerQueueClient> pumpQueuedSteer(WidgetTester tester) async {
    final client = SteerQueueClient()..queue.add('Steer one');
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionStateFamily('s_steer').overrideWith(
            (ref) => SessionStateNotifier('s_steer', client)
              ..state = const SessionState(
                sessionId: 's_steer',
                cwd: '/test',
                agentStatus: AgentStatus.working,
                steeringQueue: ['Steer one'],
              ),
          ),
        ],
        child: MaterialApp(
          theme: ThemeData.dark().copyWith(extensions: [FrameTokens.dark]),
          home: const Scaffold(body: Composer(sessionId: 's_steer')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return client;
  }

  testWidgets('a queued steer message is held while it is edited, not delivered', (tester) async {
    final client = await pumpQueuedSteer(tester);

    await tester.tap(find.byKey(const ValueKey('edit-steer-btn-0')));
    await tester.pumpAndSettle();

    // The agent reaches its next step while the edit dialog is open.
    client.agentTakesNextSteer();
    await tester.pumpAndSettle();
    expect(client.delivered, isEmpty);
  });

  testWidgets('saving an edited steer message queues only the edited text', (tester) async {
    final client = await pumpQueuedSteer(tester);

    await tester.tap(find.byKey(const ValueKey('edit-steer-btn-0')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('edit-steer-dialog-field')), 'Steer edited');
    await tester.tap(find.byKey(const ValueKey('edit-steer-dialog-save')));
    await tester.pumpAndSettle();

    client.agentTakesNextSteer();
    await tester.pumpAndSettle();
    expect(client.delivered, ['Steer edited']);
  });

  testWidgets('cancelling the edit puts the original steer message back in the queue', (tester) async {
    final client = await pumpQueuedSteer(tester);

    await tester.tap(find.byKey(const ValueKey('edit-steer-btn-0')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    client.agentTakesNextSteer();
    await tester.pumpAndSettle();
    expect(client.delivered, ['Steer one']);
  });

  testWidgets('loading a held steer message into the composer leaves the queue empty', (tester) async {
    final client = await pumpQueuedSteer(tester);

    await tester.tap(find.byKey(const ValueKey('edit-steer-btn-0')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('edit-steer-dialog-load')));
    await tester.pumpAndSettle();

    client.agentTakesNextSteer();
    await tester.pumpAndSettle();
    expect(client.delivered, isEmpty);
    expect(client.queue, isEmpty);
  });
}
