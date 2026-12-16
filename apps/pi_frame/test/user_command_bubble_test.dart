import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame/data/daemon/daemon_providers.dart';
import 'package:pi_frame/domain/session/agent_status.dart';
import 'package:pi_frame/domain/session/session_state.dart';
import 'package:pi_frame/features/composer/command_chip.dart';
import 'package:pi_frame/features/transcript/transcript_view.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

/// #284: a message that ran a skill or a prompt template shows the composer's
/// command chip and the user's own text, not the expanded skill or template.
void main() {
  const template = '# Grill With Docs\n\nInterview the user about the plan, citing a documentation URL each time.';

  testWidgets('skill and prompt template messages show the command chip and the user text', (tester) async {
    SessionEntry user(String id, String text) =>
        SessionEntry(id: id, role: 'user', text: text, timestamp: DateTime(2026, 12, 16).millisecondsSinceEpoch);
    final state = SessionState(
      sessionId: 's_cmd',
      cwd: '/repo',
      agentStatus: AgentStatus.settled,
      entries: [
        user(
          'u_skill',
          '<skill name="to-spec" location="/skills/to-spec/SKILL.md">\nSpec writing steps.\n</skill>\n\nyes I agree',
        ),
        user('u_prompt', template),
        user('u_plain', 'An ordinary message'),
      ],
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionStateFamily('s_cmd').overrideWith((ref) => SessionStateNotifier('s_cmd', null)..state = state),
          sessionCommandsProvider('s_cmd').overrideWith(
            (ref) => const [
              {'name': 'grill-with-docs', 'source': 'prompt', 'content': template},
              {'name': 'skill:grill-with-docs', 'source': 'skill'},
            ],
          ),
        ],
        child: MaterialApp(
          theme: ThemeData.dark().copyWith(extensions: const [FrameTokens.dark]),
          home: const Scaffold(
            body: SizedBox(width: 900, height: 800, child: TranscriptView(sessionId: 's_cmd')),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    final chips = tester.widgetList<ComposerCommandChip>(find.byType(ComposerCommandChip)).toList();
    expect(chips.map((chip) => '${chip.name}|${chip.sourceLabel}'), ['skill:to-spec|skill', 'grill-with-docs|prompt']);
    expect(chips.every((chip) => chip.onRemove == null), isTrue);
    expect(find.textContaining('yes I agree'), findsOneWidget);
    expect(find.textContaining('/skill:to-spec yes I agree'), findsNothing);
    expect(find.textContaining('Grill With Docs'), findsNothing);
    expect(find.textContaining('An ordinary message'), findsOneWidget);
  });
}
