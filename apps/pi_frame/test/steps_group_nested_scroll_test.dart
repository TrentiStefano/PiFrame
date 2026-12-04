// Regression for #193: expanding a step in a settled, scrolled step list made the list flash between two
// widths. The settled list shrink-wraps, and a ShrinkWrappingViewport does not count notification depth, so
// the expanded step's SelectableText reported its own scroll metrics at depth 0. The group read them as its
// own, dropped the scrollbar gutter, then restored it from the list's real metrics, frame after frame.
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame/domain/session/session_state.dart';
import 'package:pi_frame/domain/session/transcript_grouping.dart';
import 'package:pi_frame/features/transcript/steps_group.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

StepsGroupBlock _settledBlock(int steps) => StepsGroupBlock(
  groupId: 'steps_u1',
  turnId: 'u1',
  steps: [
    for (int i = 0; i < steps; i++)
      ToolStep(
        id: 'tool_$i',
        tool: ToolExecutionState(
          toolCallId: 'tool_$i',
          toolName: 'ctx_search',
          args: {
            'source': 's1o2',
            'queries': ['minimal commit path', 'recommended version test', 'snapshot and dirty'],
          },
          output: 'Query "minimal commit path":\n### Recommended minimal identity path\n' * 6,
          isRunning: false,
          durationMs: 587,
        ),
      ),
  ],
  isRunning: false,
  hasError: false,
  aborted: false,
  stepCount: steps,
  elapsed: const Duration(seconds: 393),
);

void main() {
  testWidgets('an expanded step keeps a scrolled step list in its overflow layout', (tester) async {
    // A narrow chat column, as in the report.
    tester.view.physicalSize = const Size(600, 928);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: ThemeData.dark().copyWith(extensions: const [FrameTokens.dark]),
          home: Scaffold(
            body: SingleChildScrollView(
              child: StepsGroup(sessionId: 's_nested', block: _settledBlock(16), tokens: FrameTokens.dark),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('step_group_header_steps_u1')));
    await tester.pumpAndSettle();

    // Scroll the compact list down to a step and expand it.
    final list = find
        .descendant(
          of: find.byKey(const ValueKey('step_group_compact_list_steps_u1')),
          matching: find.byType(Scrollable),
        )
        .first;
    tester.state<ScrollableState>(list).position.jumpTo(144);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('tool_step_header_tool_6')));

    final header = find.byKey(const ValueKey('tool_step_header_tool_6'));
    final widths = <double>{};
    for (int frame = 0; frame < 30; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
      widths.add(tester.getSize(header).width);
    }

    expect(tester.state<ScrollableState>(list).position.maxScrollExtent, greaterThan(0));
    // The list still overflows, so it keeps its "show all" button and one width for its rows.
    expect(find.byKey(const ValueKey('step_group_expand_all_steps_u1')), findsOneWidget);
    expect(widths, hasLength(1));
  });
}
