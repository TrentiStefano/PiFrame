// A streamed fragment regroups only the running turn of the transcript, not
// its earlier entries (#231).
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame/data/daemon/daemon_providers.dart';
import 'package:pi_frame/data/transcript/step_grouping_settings.dart';
import 'package:pi_frame/domain/session/agent_status.dart';
import 'package:pi_frame/domain/session/session_state.dart';
import 'package:pi_frame/domain/session/transcript_grouping.dart';
import 'package:pi_frame/features/transcript/subagents_provider.dart';
import 'package:pi_frame/features/transcript/transcript_grouper_provider.dart';
import 'package:pi_frame/features/transcript/transcript_view.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

void main() {
  for (final mode in [StepGroupingMode.withThinking, StepGroupingMode.always, StepGroupingMode.full]) {
    testWidgets('in ${mode.name} mode a streamed fragment regroups only the running turn', (tester) async {
      const sid = 'regroup_scope';
      final grouped = <String>[];
      final notifier = SessionStateNotifier(sid, null)
        ..state = const SessionState(
          sessionId: sid,
          cwd: '/repo',
          agentStatus: AgentStatus.working,
          streamingTextBlocks: {0: 'Thi'},
          entries: [
            SessionEntry(id: 'u1', role: 'user', text: 'First question', timestamp: 1000),
            SessionEntry(id: 'a1', role: 'assistant', text: 'First answer', thinking: 'hmm', timestamp: 1001),
            SessionEntry(id: 'u2', role: 'user', text: 'Second question', timestamp: 1002),
            SessionEntry(id: 'a2', role: 'assistant', text: 'Second answer', timestamp: 1003),
            SessionEntry(id: 'u3', role: 'user', text: 'Third question', timestamp: 1004),
          ],
        );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            daemonEndpointProvider.overrideWith((ref) async => null),
            sessionStateFamily(sid).overrideWith((ref) => notifier),
            stepGroupingSettingsProvider.overrideWith((ref) => StepGroupingSettingsNotifier()..setMode(mode)),
            transcriptGrouperProvider(sid).overrideWith((ref) => TranscriptGrouper(onTurnGrouped: grouped.add)),
          ],
          child: MaterialApp(
            theme: ThemeData.dark().copyWith(extensions: const [FrameTokens.dark]),
            home: const Scaffold(body: TranscriptView(sessionId: sid)),
          ),
        ),
      );
      await tester.pump();
      expect(grouped, containsAll(['u1', 'u2', 'u3']), reason: 'the first build groups every turn');

      final container = ProviderScope.containerOf(tester.element(find.byType(TranscriptView)), listen: false);
      final agents = container.read(subagentsFamily(sid));
      for (final text in ['Third', 'Third ans', 'Third answer']) {
        grouped.clear();
        notifier.state = notifier.state.copyWith(streamingTextBlocks: {0: text});
        await tester.pump();
        expect(container.read(subagentsFamily(sid)), same(agents), reason: 'text alone cannot change subagents');
        expect(grouped, everyElement('u3'), reason: 'earlier turns keep their groups');
        expect(grouped, isNotEmpty, reason: 'the running turn shows the new text');
      }
      expect(find.text('Third answer', findRichText: true), findsOneWidget);
      expect(find.text('Second answer', findRichText: true), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
