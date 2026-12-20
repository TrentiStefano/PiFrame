import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame/data/daemon/daemon_providers.dart';
import 'package:pi_frame/domain/session/session_state.dart';
import 'package:pi_frame/features/transcript/chat_search_bar.dart';
import 'package:pi_frame/features/transcript/chat_search_provider.dart';
import 'package:pi_frame/features/transcript/transcript_view.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

/// #344: every match is highlighted in the drawn text, the current one more strongly, and moving to a match
/// brings it into view even deep inside a long answer.
const _sessionId = 'highlight';
const _currentMatchKey = ValueKey('chat-search-current-match');

final _field = find.byKey(const ValueKey('chat-search-field'));

final _otherBackground = FrameTokens.dark.accent.withValues(alpha: 0.25);

List<SessionEntry> _transcript() => const [
  SessionEntry(id: 'u1', role: 'user', text: 'Build the parser', timestamp: 1000),
  SessionEntry(id: 'a1', role: 'assistant', text: 'Parser built.', timestamp: 2000),
  SessionEntry(id: 'u2', role: 'user', text: 'Now test it', timestamp: 3000),
  SessionEntry(id: 'a2', role: 'assistant', text: 'Tests pass.', timestamp: 4000),
];

class _HighlightSession extends SessionStateNotifier {
  _HighlightSession({required List<SessionEntry> entries}) : super(_sessionId, null) {
    state = SessionState(sessionId: _sessionId, cwd: '/repo', entries: entries);
  }
}

Future<ProviderContainer> _pump(WidgetTester tester, List<SessionEntry> entries, {bool reducedMotion = false}) async {
  tester.view.physicalSize = const Size(1200, 760);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final session = _HighlightSession(entries: entries);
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
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: reducedMotion),
          child: const Scaffold(body: TranscriptView(sessionId: _sessionId)),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  container.read(chatSearchProvider.notifier).open(_sessionId);
  await tester.pumpAndSettle();
  return container;
}

Future<void> _type(WidgetTester tester, String text) async {
  await tester.enterText(_field, text);
  await tester.pump(chatSearchTypingDelay);
  await tester.pumpAndSettle();
}

Future<void> _enter(WidgetTester tester) async {
  await tester.sendKeyEvent(LogicalKeyboardKey.enter);
  await tester.pumpAndSettle();
}

/// The highlighted runs of the row for [entryId], with their background colours, in drawn order.
List<({String text, Color? background})> _highlights(WidgetTester tester, String entryId) {
  final runs = <({String text, Color? background})>[];
  void collect(InlineSpan span) {
    if (span is! TextSpan) return;
    final background = span.style?.backgroundColor;
    if (span.text != null && background != null) runs.add((text: span.text!, background: background));
    span.children?.forEach(collect);
  }

  final row = find.byKey(ValueKey('entry_row_$entryId'));
  for (final rich in tester.widgetList<RichText>(find.descendant(of: row, matching: find.byType(RichText)))) {
    collect(rich.text);
  }
  // Code blocks draw their text as selectable text, not as a plain rich text.
  for (final text in tester.widgetList<SelectableText>(
    find.descendant(of: row, matching: find.byType(SelectableText)),
  )) {
    collect(text.textSpan!);
  }
  return runs;
}

void main() {
  testWidgets('every match is highlighted in the drawn text of its entry, and nothing else is', (tester) async {
    await _pump(tester, _transcript());
    await _type(tester, 'parser');

    expect(_highlights(tester, 'u1').map((run) => run.text), ['parser']);
    expect(_highlights(tester, 'a1').map((run) => run.text), ['Parser']);
    expect(_highlights(tester, 'a2'), isEmpty);
  });

  testWidgets('the current match has a stronger highlight, and it moves with next', (tester) async {
    await _pump(tester, _transcript());
    await _type(tester, 'parser');

    // The nearest match above the bottom is the answer, so it is current.
    expect(_highlights(tester, 'a1').single.background, FrameTokens.dark.accent);
    expect(_highlights(tester, 'u1').single.background, _otherBackground);

    await _enter(tester);
    expect(_highlights(tester, 'u1').single.background, FrameTokens.dark.accent);
    expect(_highlights(tester, 'a1').single.background, _otherBackground);
  });

  testWidgets('moving to a match deep inside a long answer brings the match itself into view', (tester) async {
    final answer = [
      for (var i = 0; i < 120; i++) 'Paragraph $i of the long answer.',
      'The needle sits at the very end.',
    ].join('\n\n');
    await _pump(tester, [
      const SessionEntry(id: 'u1', role: 'user', text: 'Write it all', timestamp: 1000),
      SessionEntry(id: 'a1', role: 'assistant', text: answer, timestamp: 2000),
    ]);
    await _type(tester, 'needle');
    await _enter(tester);

    final anchor = find.byKey(_currentMatchKey);
    final viewport = tester.getRect(find.byType(TranscriptView));
    expect(anchor, findsOneWidget);
    expect(tester.getRect(anchor).top, inInclusiveRange(viewport.top, viewport.bottom));
  });

  testWidgets('closing the bar removes every highlight', (tester) async {
    final container = await _pump(tester, _transcript());
    await _type(tester, 'parser');
    expect(_highlights(tester, 'a1'), isNotEmpty);

    container.read(chatSearchProvider.notifier).close();
    await tester.pumpAndSettle();
    expect(_highlights(tester, 'u1'), isEmpty);
    expect(_highlights(tester, 'a1'), isEmpty);
  });
  testWidgets('a match inside a fenced code block is highlighted', (tester) async {
    await _pump(tester, [
      const SessionEntry(id: 'u1', role: 'user', text: 'Build the parser', timestamp: 1000),
      const SessionEntry(
        id: 'a1',
        role: 'assistant',
        text: 'Here it is:\n\n```dart\nfinal parser = 1;\n```',
        timestamp: 2000,
      ),
    ]);
    await _type(tester, 'parser');

    expect(_highlights(tester, 'a1').map((run) => run.text), ['parser']);
    expect(_highlights(tester, 'a1').single.background, FrameTokens.dark.accent);
  });

  testWidgets('a match on a command chip name is highlighted, the match only', (tester) async {
    await _pump(tester, [
      const SessionEntry(id: 'u1', role: 'user', text: '/skill:bugfix parser', timestamp: 1000),
      const SessionEntry(id: 'a1', role: 'assistant', text: 'Done.', timestamp: 2000),
    ]);
    await _type(tester, 'bugfix');

    expect(_highlights(tester, 'u1').map((run) => run.text), ['bugfix']);
  });

  testWidgets('a match that starts with the slash of a command chip highlights the slash too', (tester) async {
    await _pump(tester, [
      const SessionEntry(id: 'u1', role: 'user', text: '/skill:bugfix parser', timestamp: 1000),
      const SessionEntry(id: 'a1', role: 'assistant', text: 'Done.', timestamp: 2000),
    ]);
    await _type(tester, '/skill');

    expect(_highlights(tester, 'u1').map((run) => run.text), ['/skill']);
  });

  testWidgets('with reduced motion, the move to a deep match is a jump: it is in view after two frames', (
    tester,
  ) async {
    final answer = [
      for (var i = 0; i < 120; i++) 'Paragraph $i of the long answer.',
      'The needle sits at the very end.',
    ].join('\n\n');
    await _pump(tester, [
      const SessionEntry(id: 'u1', role: 'user', text: 'Write it all', timestamp: 1000),
      SessionEntry(id: 'a1', role: 'assistant', text: answer, timestamp: 2000),
    ], reducedMotion: true);
    await _type(tester, 'needle');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump();

    final viewport = tester.getRect(find.byType(TranscriptView));
    expect(tester.getRect(find.byKey(_currentMatchKey)).top, inInclusiveRange(viewport.top, viewport.bottom));
  });
  testWidgets('a match inside a diff fence is highlighted on its line', (tester) async {
    await _pump(tester, [
      const SessionEntry(id: 'u1', role: 'user', text: 'Show the change', timestamp: 1000),
      const SessionEntry(
        id: 'a1',
        role: 'assistant',
        text: 'Changed:\n\n```diff\n@@ -1 +1 @@\n-final parser = 0;\n+final parser = 1;\n```',
        timestamp: 2000,
      ),
    ]);
    await _type(tester, 'parser');

    expect(_highlights(tester, 'a1').map((run) => run.text), ['parser', 'parser']);
  });
}
