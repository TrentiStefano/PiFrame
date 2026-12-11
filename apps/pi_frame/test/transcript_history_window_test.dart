import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame/data/daemon/daemon_providers.dart';
import 'package:pi_frame/domain/session/session_state.dart';
import 'package:pi_frame/features/transcript/transcript_view.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

const _sessionId = 'history';
final _historyButton = find.textContaining('Load earlier messages');

List<SessionEntry> _messages(int start) => List.generate(
  20,
  (i) => SessionEntry(
    id: 'entry-${start + i}',
    role: i.isEven ? 'user' : 'assistant',
    text: start == 0 && i.isOdd
        ? 'Message ${start + i}\n${List.filled(13, 'An older line').join('\n')}'
        : 'Message ${start + i}',
    timestamp: 1000 * (start + i),
  ),
);

class _HistoryNotifier extends SessionStateNotifier {
  _HistoryNotifier({this.failFirst = false}) : super(_sessionId, null) {
    state = SessionState(
      sessionId: _sessionId,
      cwd: '/repo',
      entries: _messages(20),
      hasMoreHistory: true,
      historyPage: (beforeId: 'entry-20', olderMessageCount: 20),
    );
  }

  final bool failFirst;
  final releasePage = Completer<void>();
  final requests = <int>[];

  @override
  Future<int> loadOlderHistory({int limit = 20}) async {
    requests.add(limit);
    if (failFirst && requests.length == 1) return 0;
    await releasePage.future;
    state = state.copyWith(entries: [..._messages(0), ...state.entries], hasMoreHistory: false);
    return 20;
  }
}

Future<ScrollController> _pump(WidgetTester tester, _HistoryNotifier notifier, {bool reducedMotion = false}) async {
  tester.view.physicalSize = const Size(1200, 760);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        daemonEndpointProvider.overrideWith((ref) async => null),
        sessionStateFamily(_sessionId).overrideWith((ref) => notifier),
      ],
      child: MaterialApp(
        theme: ThemeData.dark().copyWith(extensions: const [FrameTokens.dark]),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: reducedMotion),
          child: child!,
        ),
        home: const Scaffold(body: TranscriptView(sessionId: _sessionId)),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return tester.widget<ListView>(find.byKey(const ValueKey('transcript-scroll'))).controller!;
}

void main() {
  for (final reducedMotion in [false, true]) {
    testWidgets('a wheel tick at the top loads history with reduced motion = $reducedMotion', (tester) async {
      final notifier = _HistoryNotifier();
      final controller = await _pump(tester, notifier, reducedMotion: reducedMotion);
      controller.jumpTo(0);
      await tester.pumpAndSettle();
      final anchor = find.text('Message 20');
      final before = tester.getTopLeft(anchor).dy;

      final position = tester.getCenter(find.byKey(const ValueKey('transcript-scroll')));
      await tester.sendEventToBinding(PointerScrollEvent(position: position, scrollDelta: const Offset(0, -50)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));

      expect(notifier.requests, [20]);
      expect(tester.getTopLeft(anchor).dy, reducedMotion ? before : greaterThan(before));
      notifier.releasePage.complete();
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(anchor).dy, moreOrLessEquals(before, epsilon: 1));
    });
  }
  testWidgets('scrolling up near the top requests one page and preserves the visible message', (tester) async {
    final notifier = _HistoryNotifier();
    final controller = await _pump(tester, notifier);
    controller.jumpTo(220);
    await tester.pumpAndSettle();
    expect(notifier.requests, isEmpty, reason: 'programmatic scrolling does not load a page');

    final position = tester.getCenter(find.byKey(const ValueKey('transcript-scroll')));
    for (final delta in [-140.0, -180.0]) {
      await tester.sendEventToBinding(PointerScrollEvent(position: position, scrollDelta: Offset(0, delta)));
      await tester.pump();
    }
    expect(notifier.requests, [20], reason: 'additional scrolling shares the in-flight request');
    final anchor = find.text('Message 20');
    final before = tester.getTopLeft(anchor).dy;

    notifier.releasePage.complete();
    await tester.pumpAndSettle();

    expect(tester.getTopLeft(anchor).dy, moreOrLessEquals(before, epsilon: 1));
    expect(_historyButton, findsNothing);
    expect(controller.offset, greaterThan(0));
    controller.jumpTo(0);
    await tester.pumpAndSettle();
    expect(find.text('Message 0'), findsOneWidget);
    expect(notifier.requests, [20]);
  });

  testWidgets('the history button stays available after a failed request', (tester) async {
    final notifier = _HistoryNotifier(failFirst: true);
    final controller = await _pump(tester, notifier);
    controller.jumpTo(0);
    await tester.pumpAndSettle();

    await tester.tap(_historyButton);
    await tester.pumpAndSettle();
    expect(notifier.requests, [20]);
    expect(find.text('Load earlier messages (20)'), findsOneWidget);

    await tester.tap(_historyButton);
    await tester.pump();
    expect(notifier.requests, [20, 20]);

    notifier.releasePage.complete();
    await tester.pumpAndSettle();
    expect(_historyButton, findsNothing);
  });

  testWidgets('the history button loads the same page and keeps the anchor', (tester) async {
    final notifier = _HistoryNotifier();
    final controller = await _pump(tester, notifier);
    controller.jumpTo(0);
    await tester.pumpAndSettle();
    final anchor = find.text('Message 20');
    final before = tester.getTopLeft(anchor).dy;

    expect(find.text('Load earlier messages (20)'), findsOneWidget);
    await tester.tap(_historyButton);
    await tester.pump();
    expect(notifier.requests, [20]);
    notifier.releasePage.complete();
    await tester.pumpAndSettle();

    expect(tester.getTopLeft(anchor).dy, moreOrLessEquals(before, epsilon: 1));
    expect(_historyButton, findsNothing);
  });
}
