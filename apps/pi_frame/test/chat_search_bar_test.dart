import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame/data/daemon/daemon_providers.dart';
import 'package:pi_frame/domain/session/session_state.dart';
import 'package:pi_frame/features/transcript/chat_search_bar.dart';
import 'package:pi_frame/features/transcript/chat_search_provider.dart';
import 'package:pi_frame/features/transcript/transcript_view.dart';
import 'package:pi_frame/ui/escape_layers.dart';
import 'package:pi_frame/ui/frame_icon_action.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

/// #343: the chat pane's chat search bar, on a transcript with a fake session.
const _sessionId = 'search';
const _otherSessionId = 'elsewhere';

final _field = find.byKey(const ValueKey('chat-search-field'));
final _count = find.byKey(const ValueKey('chat-search-count'));

List<SessionEntry> _transcript() => const [
  SessionEntry(id: 'u1', role: 'user', text: 'Build the parser', timestamp: 1000),
  SessionEntry(id: 'a1', role: 'assistant', text: 'Parser built.', timestamp: 2000),
  SessionEntry(id: 'u2', role: 'user', text: 'Now test it', timestamp: 3000),
  SessionEntry(id: 'a2', role: 'assistant', text: 'Tests pass.', timestamp: 4000),
];

class _SearchSession extends SessionStateNotifier {
  _SearchSession({List<SessionEntry>? entries}) : super(_sessionId, null) {
    state = SessionState(sessionId: _sessionId, cwd: '/repo', entries: entries ?? _transcript());
  }

  void streamText(String text) {
    state = state.copyWith(streamingTextBlocks: {0: text});
  }
}

Future<ProviderContainer> _pump(WidgetTester tester, _SearchSession session) async {
  tester.view.physicalSize = const Size(1200, 760);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final container = ProviderContainer(
    overrides: [
      daemonEndpointProvider.overrideWith((ref) async => null),
      sessionStateFamily(_sessionId).overrideWith((ref) => session),
    ],
  );
  addTearDown(container.dispose);
  container.read(activeSessionIdProvider.notifier).state = _sessionId;
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: ThemeData.dark().copyWith(extensions: const [FrameTokens.dark]),
        home: const Scaffold(body: TranscriptView(sessionId: _sessionId)),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return container;
}

Future<void> _type(WidgetTester tester, String text) async {
  await tester.enterText(_field, text);
  await tester.pump(chatSearchTypingDelay);
  await tester.pumpAndSettle();
}

Future<void> _press(WidgetTester tester, LogicalKeyboardKey key, {bool shift = false}) async {
  if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyEvent(key);
  if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  await tester.pumpAndSettle();
}

String _countText(WidgetTester tester) =>
    tester.widget<Text>(find.descendant(of: _count, matching: find.byType(Text))).data!;

void main() {
  testWidgets('opening the bar shows it with its field focused, and closing it hides it', (tester) async {
    final container = await _pump(tester, _SearchSession());
    expect(_field, findsNothing);
    container.read(chatSearchProvider.notifier).open(_sessionId);
    await tester.pumpAndSettle();
    expect(_field, findsOneWidget);
    final editable = tester.widget<EditableText>(find.descendant(of: _field, matching: find.byType(EditableText)));
    expect(editable.focusNode.hasFocus, isTrue);
    expect(container.read(escapeLayersProvider).isOpen, isTrue);

    await tester.tap(find.byKey(const ValueKey('chat-search-close')));
    await tester.pumpAndSettle();
    expect(_field, findsNothing);
    expect(container.read(escapeLayersProvider).isOpen, isFalse);
  });

  testWidgets('typing searches after the delay, and the count reads N of M from the nearest match above the bottom', (
    tester,
  ) async {
    final container = await _pump(tester, _SearchSession());
    container.read(chatSearchProvider.notifier).open(_sessionId);
    await tester.pumpAndSettle();

    await tester.enterText(_field, 'parser');
    await tester.pump(const Duration(milliseconds: 100));
    expect(container.read(chatSearchProvider).matches, isEmpty, reason: 'the search waits for the typing delay');
    await tester.pump(chatSearchTypingDelay);
    await tester.pumpAndSettle();

    // Both entries fit the view, so the bottom is the last entry and its match is the nearest.
    expect(_countText(tester), '2 of 2');
  });

  testWidgets('Enter and the next button go forward, Shift+Enter and the previous button go back, wrapping', (
    tester,
  ) async {
    final container = await _pump(tester, _SearchSession());
    container.read(chatSearchProvider.notifier).open(_sessionId);
    await tester.pumpAndSettle();
    await _type(tester, 'parser');

    await _press(tester, LogicalKeyboardKey.enter);
    expect(_countText(tester), '1 of 2');
    await _press(tester, LogicalKeyboardKey.enter);
    expect(_countText(tester), '2 of 2');
    await _press(tester, LogicalKeyboardKey.enter, shift: true);
    expect(_countText(tester), '1 of 2');
    await _press(tester, LogicalKeyboardKey.enter, shift: true);
    expect(_countText(tester), '2 of 2');

    await tester.tap(find.byKey(const ValueKey('chat-search-next')));
    await tester.pumpAndSettle();
    expect(_countText(tester), '1 of 2');
    await tester.tap(find.byKey(const ValueKey('chat-search-previous')));
    await tester.pumpAndSettle();
    expect(_countText(tester), '2 of 2');
  });

  testWidgets('a query without matches says so and disables the move buttons', (tester) async {
    final container = await _pump(tester, _SearchSession());
    container.read(chatSearchProvider.notifier).open(_sessionId);
    await tester.pumpAndSettle();
    await _type(tester, 'zebra');

    expect(_countText(tester), 'No matches');
    final next = tester.widget<FrameIconAction>(find.byKey(const ValueKey('chat-search-next')));
    expect(next.onPressed, isNull);
  });

  testWidgets('Escape closes the bar and leaves the Escape stack, so a running agent is not interrupted by it', (
    tester,
  ) async {
    final container = await _pump(tester, _SearchSession());
    container.read(chatSearchProvider.notifier).open(_sessionId);
    await tester.pumpAndSettle();
    expect(container.read(escapeLayersProvider).isOpen, isTrue);

    await _press(tester, LogicalKeyboardKey.escape);
    expect(_field, findsNothing);
    expect(container.read(chatSearchProvider).open, isFalse);
    expect(container.read(escapeLayersProvider).isOpen, isFalse);
  });

  testWidgets('Enter scrolls the matching entry into view, even when it is far above the bottom', (tester) async {
    final long = [
      for (var i = 0; i < 40; i++)
        SessionEntry(
          id: 'f$i',
          role: i.isEven ? 'user' : 'assistant',
          text: i == 2 ? 'Needle far up the transcript' : 'Filler line $i',
          timestamp: 1000 * i,
        ),
    ];
    final container = await _pump(tester, _SearchSession(entries: long));
    container.read(chatSearchProvider.notifier).open(_sessionId);
    await tester.pumpAndSettle();
    await _type(tester, 'needle');
    await _press(tester, LogicalKeyboardKey.enter);

    final row = find.byKey(const ValueKey('entry_row_f2'));
    final viewport = tester.getRect(find.byType(TranscriptView));
    expect(row, findsOneWidget);
    expect(tester.getRect(row).top, inInclusiveRange(viewport.top, viewport.bottom));
  });

  testWidgets('switching sessions closes the bar and clears its query', (tester) async {
    final container = await _pump(tester, _SearchSession());
    container.read(chatSearchProvider.notifier).open(_sessionId);
    await tester.pumpAndSettle();
    await _type(tester, 'parser');

    container.read(activeSessionIdProvider.notifier).state = _otherSessionId;
    await tester.pumpAndSettle();
    expect(_field, findsNothing);
    expect(container.read(chatSearchProvider).query, '');
  });

  testWidgets('a streaming final answer that adds a match updates the count without moving the current match', (
    tester,
  ) async {
    final session = _SearchSession();
    final container = await _pump(tester, session);
    container.read(chatSearchProvider.notifier).open(_sessionId);
    await tester.pumpAndSettle();
    await _type(tester, 'parser');
    await _press(tester, LogicalKeyboardKey.enter);
    expect(_countText(tester), '1 of 2');

    session.streamText('A parser for the next round');
    await tester.pumpAndSettle();
    expect(_countText(tester), '1 of 3');
    expect(container.read(chatSearchProvider).current, 0);
  });

  testWidgets('the count is a live region that announces each change, and the field and buttons have labels', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();

    final container = await _pump(tester, _SearchSession());
    container.read(chatSearchProvider.notifier).open(_sessionId);
    await tester.pumpAndSettle();

    final liveCount = find.ancestor(
      of: _count,
      matching: find.byWidgetPredicate((widget) => widget is Semantics && widget.properties.liveRegion == true),
    );
    expect(liveCount, findsOneWidget, reason: 'screen readers announce the count when it changes');

    await _type(tester, 'parser');
    expect(_countText(tester), '2 of 2');
    expect(tester.getSemantics(liveCount).flagsCollection.isLiveRegion, isTrue);

    await _press(tester, LogicalKeyboardKey.enter);
    expect(_countText(tester), '1 of 2');

    expect(find.bySemanticsLabel('Find in chat'), findsOneWidget, reason: 'the field has its label');
    expect(find.byTooltip('Previous (Shift+Enter)'), findsOneWidget);
    expect(find.byTooltip('Next (Enter)'), findsOneWidget);
    expect(find.byTooltip('Close (Esc)'), findsOneWidget);
    semantics.dispose();
  });
}
