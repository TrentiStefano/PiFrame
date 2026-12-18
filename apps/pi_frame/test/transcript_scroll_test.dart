import 'package:material_ui/material_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame/data/daemon/daemon_providers.dart';
import 'package:pi_frame/data/transcript/step_grouping_settings.dart';
import 'package:pi_frame/domain/session/agent_status.dart';
import 'package:pi_frame/domain/session/session_state.dart';
import 'package:pi_frame/domain/session/transcript_grouping.dart';
import 'package:pi_frame/features/transcript/transcript_view.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

void main() {
  test('scroll estimates use measured heights after a card changes size', () {
    final heights = {'seen': 100.0, 'measured': 100.0};
    final delegate = SmartTranscriptChildDelegate(
      builder: (_, _) => const SizedBox.shrink(),
      itemKeys: const ['seen', 'measured', 'unmeasured-a', 'unmeasured-b'],
      heightCache: heights,
    );

    final before = delegate.estimateMaxScrollOffset(0, 0, 0, 100);
    heights['seen'] = 200;
    final after = delegate.estimateMaxScrollOffset(0, 0, 0, 100);

    expect(before, 400);
    expect(after, 500);
  });

  for (final (mode, toolCount) in [
    for (final mode in StepGroupingMode.values) (mode, 0),
    (StepGroupingMode.withThinking, 40),
  ]) {
    final scenario = toolCount == 0 ? '${mode.name} step grouping' : '$toolCount intermediate tool calls';
    testWidgets('a growing reply stays in view with $scenario', (tester) async {
      const sessionId = 'follow-growing-reply';
      final entries = [
        for (int i = 0; i < 10; i++) ...[
          SessionEntry(id: 'u$i', role: 'user', text: 'Question $i', timestamp: i * 10),
          SessionEntry(
            id: 'a$i',
            role: 'assistant',
            text: List.filled(8, 'Earlier reply $i').join('\n\n'),
            timestamp: i * 10 + 5,
          ),
        ],
        const SessionEntry(id: 'prompt', role: 'user', text: 'New question', timestamp: 100),
        if (toolCount > 0)
          SessionEntry(
            id: 'intermediate-steps',
            role: 'assistant',
            text: '',
            thinking: 'Check the affected files before answering.',
            toolCalls: [
              for (int i = 0; i < toolCount; i++)
                ToolExecutionState(
                  toolCallId: 'read-$i',
                  toolName: 'read',
                  args: {'path': 'lib/file_$i.dart'},
                  output: 'Read complete',
                  isRunning: false,
                ),
            ],
            timestamp: 105,
          ),
      ];
      final notifier = SessionStateNotifier(sessionId, null)
        ..state = SessionState(sessionId: sessionId, cwd: '/repo', entries: entries, agentStatus: AgentStatus.working);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            daemonEndpointProvider.overrideWith((ref) async => null),
            sessionStateFamily(sessionId).overrideWith((ref) => notifier),
            stepGroupingSettingsProvider.overrideWith((ref) => StepGroupingSettingsNotifier()..setMode(mode)),
          ],
          child: MaterialApp(
            theme: ThemeData.dark().copyWith(extensions: const [FrameTokens.dark]),
            home: const Scaffold(body: TranscriptView(sessionId: sessionId)),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      final scrollView = find.byKey(const ValueKey('transcript-scroll'));
      final controller = tester.widget<ScrollView>(scrollView).controller!;
      expect(controller.position.extentAfter, lessThan(1));
      final expandAllSteps = find.byKey(const ValueKey('step_group_expand_all_steps_prompt'));
      if (toolCount > 0) {
        for (int frame = 0; frame < 10; frame++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(expandAllSteps, findsOneWidget);
        expect(find.text('Show all steps (${toolCount + 1})'), findsOneWidget);
      }
      var reply = '';
      for (int chunk = 0; chunk < 3; chunk++) {
        for (int line = 0; line < 6; line++) {
          reply += 'Response paragraph $chunk-$line\n\n';
        }
        final latest = 'Latest streamed paragraph $chunk';
        notifier.state = notifier.state.copyWith(streamingTextBlocks: {0: '$reply$latest'});
        await tester.pump();
        final text = find.text(latest, findRichText: true);
        expect(text, findsOneWidget);
        expect(tester.getBottomLeft(text).dy, lessThanOrEqualTo(tester.getBottomLeft(scrollView).dy));
        reply += '$latest\n\n';
      }
      notifier.state = notifier.state.copyWith(
        entries: [
          ...entries,
          SessionEntry(id: 'answer', role: 'assistant', text: reply, timestamp: 110),
        ],
        agentStatus: AgentStatus.idle,
        streamingTextBlocks: {},
      );
      await tester.pumpAndSettle();
      expect(controller.position.extentAfter, lessThan(1), reason: 'the saved reply stays in view');
      if (toolCount > 0) expect(expandAllSteps, findsNothing, reason: 'the running step group collapsed');
    });
  }

  testWidgets('long transcript lazily builds turns and remains scrollable', (tester) async {
    tester.view.physicalSize = const Size(1200, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);

    final entries = List.generate(
      80,
      (index) => SessionEntry(
        id: 'entry_$index',
        role: index.isEven ? 'user' : 'assistant',
        text: 'Transcript entry $index\n${List.filled(index % 9 + 1, 'Variable height line').join('\n')}',
        timestamp: index,
      ),
    );
    // A settled finder misses rows built and immediately discarded while
    // opening the session. Count those transient builds as well.
    var builtMiddle = false;
    final previous = debugOnRebuildDirtyWidget;
    debugOnRebuildDirtyWidget = (element, _) {
      if (element.widget.key == const ValueKey('assistant_turn_entry_39')) builtMiddle = true;
    };
    try {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            daemonEndpointProvider.overrideWith((ref) async => null),
            sessionStateFamily('scroll').overrideWith(
              (ref) =>
                  SessionStateNotifier('scroll', null)
                    ..state = SessionState(sessionId: 'scroll', cwd: '/repo', entries: entries),
            ),
          ],
          child: MaterialApp(
            theme: ThemeData.dark().copyWith(extensions: const [FrameTokens.dark]),
            home: const Scaffold(body: TranscriptView(sessionId: 'scroll')),
          ),
        ),
      );
      await tester.pumpAndSettle();
    } finally {
      debugOnRebuildDirtyWidget = previous;
    }
    expect(builtMiddle, isFalse, reason: 'opening at the latest reply must skip distant history');
    final scrollView = find.byKey(const ValueKey('transcript-scroll'));
    final controller = tester.widget<ScrollView>(scrollView).controller!;
    expect(controller.position.viewportDimension, greaterThan(0));
    expect(controller.position.maxScrollExtent, greaterThan(0));
    // Initial load lands on the latest message at the bottom
    expect(find.textContaining('Transcript entry 79'), findsOneWidget);
    // Scroll beyond the cache extent and back. Nearby rows can be reused,
    // but walking the full history must evict the original tail.
    final latest = find.byKey(const ValueKey('assistant_turn_entry_79'), skipOffstage: false);
    final original = tester.element(latest);
    controller.position.pointerScroll(-850);
    await tester.pumpAndSettle();
    controller.position.pointerScroll(850);
    await tester.pumpAndSettle();
    expect(tester.element(latest), same(original));
    // The full loaded list still builds rows lazily.
    expect(find.textContaining('Transcript entry 0'), findsNothing);
    final firstEntry = find.textContaining('Transcript entry 0');
    await tester.scrollUntilVisible(
      firstEntry,
      -450,
      scrollable: find.descendant(of: scrollView, matching: find.byType(Scrollable)).first,
    );
    expect(firstEntry, findsOneWidget);
    await tester.pumpAndSettle();
    expect(latest, findsNothing);
  });

  testWidgets('expanding a live tool card does not move transcript content', (tester) async {
    tester.view.physicalSize = const Size(1200, 760);
    tester.view.devicePixelRatio = 1.25;
    addTearDown(tester.view.resetPhysicalSize);

    final entries = List.generate(
      20,
      (index) =>
          SessionEntry(id: 'entry_$index', role: 'user', text: 'Stable transcript message $index', timestamp: index),
    );
    final notifier = SessionStateNotifier('streaming-scroll', null)
      ..state = SessionState(
        sessionId: 'streaming-scroll',
        cwd: '/repo',
        entries: entries,
        agentStatus: AgentStatus.working,
        streamingTextBlocks: const {0: 'Original streaming answer'},
        activeToolCalls: {
          'tool-1': ToolExecutionState(
            toolCallId: 'tool-1',
            toolName: 'bash',
            args: const {'command': 'run tests'},
            output: List.filled(30, 'tool output').join('\n'),
            isRunning: true,
            startedAt: 0,
          ),
        },
      );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          daemonEndpointProvider.overrideWith((ref) async => null),
          sessionStateFamily('streaming-scroll').overrideWith((ref) => notifier),
          stepGroupingSettingsProvider.overrideWith(
            (ref) => StepGroupingSettingsNotifier()..setMode(StepGroupingMode.off),
          ),
        ],
        child: MaterialApp(
          theme: ThemeData.dark().copyWith(extensions: const [FrameTokens.dark]),
          home: const Scaffold(body: TranscriptView(sessionId: 'streaming-scroll')),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));

    final scrollView = find.byKey(const ValueKey('transcript-scroll'));
    final scrollController = tester.widget<ScrollView>(scrollView).controller!;
    final beforeOffset = scrollController.offset;
    // The live turn renders its prompt as rich text.
    final anchor = find.textContaining('Stable transcript message 19', findRichText: true);
    final before = tester.getTopLeft(anchor).dy;
    await tester.tap(find.descendant(of: find.byKey(const ValueKey('tool-1')), matching: find.byType(TextButton)));
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump();

    expect(tester.getTopLeft(anchor).dy, closeTo(before, 0.01));
    expect(scrollController.offset, closeTo(beforeOffset, 0.01));
    expect(find.byType(FloatingActionButton), findsOneWidget);

    notifier.state = notifier.state.copyWith(
      streamingTextBlocks: {0: List.filled(20, 'Additional streaming response line').join('\n')},
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.getTopLeft(anchor).dy, closeTo(before, 0.01));
    expect(scrollController.offset, closeTo(beforeOffset, 0.01));

    await tester.tap(find.descendant(of: find.byKey(const ValueKey('tool-1')), matching: find.byType(TextButton)));
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump();
    expect(tester.getTopLeft(anchor).dy, closeTo(before, 0.01));
    expect(scrollController.offset, closeTo(beforeOffset, 0.01));
  });

  // While the agent streams the first answer of a turn the prompt is still the
  // last committed entry. Re-enabling auto-follow on every such rebuild pulled
  // a user who had scrolled up back to the bottom on each streaming update.
  testWidgets('scrolling up while the agent streams its first answer stays where the user left it', (tester) async {
    tester.view.physicalSize = const Size(1200, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);

    const sid = 'read-while-streaming';
    final entries = [
      for (int i = 0; i < 12; i++) ...[
        SessionEntry(id: 'u$i', role: 'user', text: 'Question $i', timestamp: i * 10),
        SessionEntry(
          id: 'a$i',
          role: 'assistant',
          text: List.filled(8, 'Earlier answer line $i').join('\n'),
          timestamp: i * 10 + 5,
        ),
      ],
      const SessionEntry(id: 'u_now', role: 'user', text: 'New question', timestamp: 500),
    ];
    final notifier = SessionStateNotifier(sid, null)
      ..state = SessionState(sessionId: sid, cwd: '/repo', entries: entries, agentStatus: AgentStatus.working);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          daemonEndpointProvider.overrideWith((ref) async => null),
          sessionStateFamily(sid).overrideWith((ref) => notifier),
          stepGroupingSettingsProvider.overrideWith(
            (ref) => StepGroupingSettingsNotifier()..setMode(StepGroupingMode.off),
          ),
        ],
        child: MaterialApp(
          theme: ThemeData.dark().copyWith(extensions: const [FrameTokens.dark]),
          home: const Scaffold(body: TranscriptView(sessionId: sid)),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));

    final scrollView = find.byKey(const ValueKey('transcript-scroll'));
    final controller = tester.widget<ScrollView>(scrollView).controller!;
    final atBottom = controller.offset;
    await tester.drag(scrollView, const Offset(0, 400));
    await tester.pump(const Duration(milliseconds: 300));
    final reading = controller.offset;
    expect((reading - atBottom).abs(), greaterThan(200), reason: 'the drag scrolled away from the bottom');

    var answer = '';
    for (int i = 0; i < 6; i++) {
      answer += 'Streaming answer line $i\n';
      notifier.state = notifier.state.copyWith(streamingTextBlocks: {0: answer});
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(controller.offset, closeTo(reading, 1), reason: 'update $i pulled the view back to the bottom');
    }
  });

  // A mouse wheel tick reports its direction before it moves the view, so the
  // tick that reached the bottom was judged from where it started. Following
  // stayed off and the final answer grew below the screen.
  testWidgets('scrolling back to the bottom with the mouse wheel follows the final answer', (tester) async {
    tester.view.physicalSize = const Size(1200, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);

    const sid = 'wheel-back-to-bottom';
    final entries = [
      for (int i = 0; i < 12; i++) ...[
        SessionEntry(id: 'u$i', role: 'user', text: 'Question $i', timestamp: i * 10),
        SessionEntry(
          id: 'a$i',
          role: 'assistant',
          text: List.filled(8, 'Earlier answer line $i').join('\n'),
          timestamp: i * 10 + 5,
        ),
      ],
      const SessionEntry(id: 'u_now', role: 'user', text: 'New question', timestamp: 500),
    ];
    final notifier = SessionStateNotifier(sid, null)
      ..state = SessionState(
        sessionId: sid,
        cwd: '/repo',
        entries: entries,
        agentStatus: AgentStatus.working,
        streamingTextBlocks: const {0: 'Still'},
      );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          daemonEndpointProvider.overrideWith((ref) async => null),
          sessionStateFamily(sid).overrideWith((ref) => notifier),
          stepGroupingSettingsProvider.overrideWith(
            (ref) => StepGroupingSettingsNotifier()..setMode(StepGroupingMode.off),
          ),
        ],
        child: MaterialApp(
          theme: ThemeData.dark().copyWith(extensions: const [FrameTokens.dark]),
          home: const Scaffold(body: TranscriptView(sessionId: sid)),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));

    final scrollView = find.byKey(const ValueKey('transcript-scroll'));
    final controller = tester.widget<ScrollView>(scrollView).controller!;
    final mouse = TestPointer(1, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(mouse.hover(tester.getCenter(scrollView)));
    Future<void> wheel(double dy) async {
      await tester.sendEventToBinding(mouse.scroll(Offset(0, dy)));
      await tester.pump();
    }

    await wheel(-100);
    final reading = controller.offset;
    notifier.state = notifier.state.copyWith(streamingTextBlocks: {0: 'Still streaming'});
    await tester.pump();
    await tester.pump();
    expect(controller.offset, closeTo(reading, 1), reason: 'one upward tick must pause following');
    for (int i = 0; i < 2; i++) {
      await wheel(-100);
    }
    expect(controller.position.extentAfter, greaterThan(200), reason: 'the wheel scrolled away from the bottom');
    for (int i = 0; i < 3; i++) {
      await wheel(100);
    }
    await tester.pump(const Duration(milliseconds: 150));
    expect(controller.position.extentAfter, 0, reason: 'the wheel brought the view back to the bottom');

    notifier.state = notifier.state.copyWith(
      entries: [
        ...entries,
        SessionEntry(
          id: 'a_now',
          role: 'assistant',
          text: List.filled(20, 'Final answer line').join('\n'),
          timestamp: 510,
        ),
      ],
      streamingTextBlocks: const {},
      agentStatus: AgentStatus.idle,
    );
    await tester.pumpAndSettle();

    expect(controller.position.extentAfter, lessThan(1), reason: 'the final answer is shown whole');
  }, variant: TargetPlatformVariant(<TargetPlatform>{TargetPlatform.android, TargetPlatform.windows}));
}
