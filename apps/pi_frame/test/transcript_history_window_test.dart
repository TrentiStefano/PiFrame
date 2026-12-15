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
  _HistoryNotifier({this.failFirst = false, this.twoPages = false, int initialCount = 20}) : super(_sessionId, null) {
    state = SessionState(
      sessionId: _sessionId,
      cwd: '/repo',
      entries: _messages(20).take(initialCount).toList(),
      hasMoreHistory: true,
      historyPage: (beforeId: 'entry-20', olderMessageCount: 20),
    );
  }

  final bool failFirst;
  final bool twoPages;
  final secondPage = Completer<void>();
  final releasePage = Completer<void>();
  final requests = <int>[];

  @override
  Future<int> loadOlderHistory({int limit = 20}) async {
    requests.add(limit);
    if (failFirst && requests.length == 1) return 0;
    final second = twoPages && requests.length == 2;
    await (second ? secondPage : releasePage).future;
    state = state.copyWith(
      entries: [..._messages(second ? -20 : 0), ...state.entries],
      hasMoreHistory: twoPages && !second,
    );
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
  return tester.widget<ScrollView>(find.byKey(const ValueKey('transcript-scroll'))).controller!;
}

void main() {
  for (final reducedMotion in [false, true]) {
    testWidgets('wheel bends at the newest message and springs back with reduced motion = $reducedMotion', (
      tester,
    ) async {
      final notifier = _HistoryNotifier();
      final controller = await _pump(tester, notifier, reducedMotion: reducedMotion);
      final last = find.text('Message 39');
      final before = tester.getTopLeft(last).dy;
      final position = tester.getCenter(find.byKey(const ValueKey('transcript-scroll')));
      await tester.sendEventToBinding(PointerScrollEvent(position: position, scrollDelta: const Offset(0, 60)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(tester.getTopLeft(last).dy, reducedMotion ? before : lessThan(before));
      await tester.pump(const Duration(milliseconds: 240));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(last).dy, before);
      expect(controller.position.extentAfter, 0);
      expect(notifier.requests, isEmpty);
    });

    testWidgets('a wheel tick at the top loads history with reduced motion = $reducedMotion', (tester) async {
      final notifier = _HistoryNotifier();
      final controller = await _pump(tester, notifier, reducedMotion: reducedMotion);
      controller.jumpTo(controller.position.minScrollExtent);
      await tester.pumpAndSettle();
      final anchor = find.text('Message 20');
      final before = tester.getTopLeft(anchor).dy;

      final position = tester.getCenter(find.byKey(const ValueKey('transcript-scroll')));
      await tester.sendEventToBinding(PointerScrollEvent(position: position, scrollDelta: const Offset(0, -50)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));

      expect(notifier.requests, [20]);
      expect(tester.getTopLeft(anchor).dy, before, reason: 'a page boundary is not the start of the chat');
      notifier.releasePage.complete();
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(anchor).dy, moreOrLessEquals(before, epsilon: 1));
    });
  }
  for (final newest in [false, true]) {
    testWidgets('continuous wheel input holds one stretch at the ${newest ? "newest" : "oldest"} message', (
      tester,
    ) async {
      final notifier = _HistoryNotifier();
      final controller = await _pump(tester, notifier);
      final position = tester.getCenter(find.byKey(const ValueKey('transcript-scroll')));
      if (!newest) {
        controller.jumpTo(controller.position.minScrollExtent);
        await tester.pumpAndSettle();
        await tester.tap(_historyButton);
        await tester.pump();
        notifier.releasePage.complete();
        await tester.pumpAndSettle();
        controller.jumpTo(controller.position.minScrollExtent);
        await tester.pumpAndSettle();
      }
      final anchor = find.text(newest ? 'Message 39' : 'Message 0');
      final before = tester.getTopLeft(anchor).dy;
      final delta = Offset(0, newest ? 60 : -60);
      Future<void> tick() async {
        await tester.sendEventToBinding(PointerScrollEvent(position: position, scrollDelta: delta));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 80));
      }

      await tick();
      await tick();
      final held = tester.getTopLeft(anchor).dy;
      expect(held, newest ? lessThan(before) : greaterThan(before));
      for (var i = 0; i < 8; i++) {
        await tick();
        expect(tester.getTopLeft(anchor).dy, moreOrLessEquals(held, epsilon: 0.1));
      }
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.getTopLeft(anchor).dy, moreOrLessEquals(held, epsilon: 0.1));
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(anchor).dy, moreOrLessEquals(before, epsilon: 0.1));
    });
  }

  testWidgets('wheel scroll crosses the old page boundary without waiting there', (tester) async {
    final notifier = _HistoryNotifier();
    final controller = await _pump(tester, notifier);
    final position = tester.getCenter(find.byKey(const ValueKey('transcript-scroll')));
    final oldStart = controller.position.minScrollExtent;
    expect(notifier.requests, isEmpty);
    Future<void> up() async {
      await tester.sendEventToBinding(PointerScrollEvent(position: position, scrollDelta: const Offset(0, -120)));
      await tester.pump(const Duration(milliseconds: 32));
    }

    await up();
    expect(controller.position.extentBefore, greaterThan(controller.position.viewportDimension));
    expect(notifier.requests, [20], reason: 'prefetch before reaching the first visible page');
    for (var i = 0; i < 4; i++) {
      await up();
    }
    expect(notifier.requests, [20]);
    notifier.releasePage.complete();
    await tester.pump();
    for (var i = 0; i < 8; i++) {
      final before = controller.offset;
      await up();
      expect(controller.offset, moreOrLessEquals(before - 120, epsilon: 0.5));
    }
    expect(controller.offset, lessThan(oldStart));
  });

  testWidgets('prepending variable-height history keeps the reading position on every frame', (tester) async {
    final notifier = _HistoryNotifier();
    final controller = await _pump(tester, notifier);
    controller.jumpTo(controller.position.minScrollExtent);
    await tester.pumpAndSettle();
    await tester.tap(_historyButton);
    await tester.pump();
    controller.jumpTo(controller.position.minScrollExtent + 114);
    await tester.pumpAndSettle();
    final anchor = find.text('Message 22');
    final before = tester.getTopLeft(anchor).dy;
    notifier.releasePage.complete();
    for (var frame = 0; frame < 8; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
      expect(anchor, findsOneWidget, reason: 'message disappeared on frame $frame');
      expect(tester.getTopLeft(anchor).dy, moreOrLessEquals(before, epsilon: 0.5), reason: 'frame $frame');
    }
    expect(controller.position.extentBefore, greaterThan(114));
  });

  testWidgets('the next older page preserves a drag already in progress', (tester) async {
    final notifier = _HistoryNotifier(twoPages: true);
    final controller = await _pump(tester, notifier);
    controller.jumpTo(controller.position.minScrollExtent);
    await tester.pumpAndSettle();
    await tester.tap(_historyButton);
    await tester.pump();
    notifier.releasePage.complete();
    await tester.pumpAndSettle();
    controller.jumpTo(controller.position.minScrollExtent);
    await tester.pumpAndSettle();
    await tester.tap(_historyButton);
    await tester.pump();
    controller.jumpTo(controller.position.minScrollExtent + 180);
    await tester.pumpAndSettle();
    final anchor = find.text('Message 2');
    final gesture = await tester.startGesture(tester.getCenter(find.byKey(const ValueKey('transcript-scroll'))));
    await gesture.moveBy(const Offset(0, 40));
    await tester.pump();
    final before = tester.getTopLeft(anchor).dy;
    notifier.secondPage.complete();
    await tester.pump();
    expect(tester.getTopLeft(anchor).dy, moreOrLessEquals(before, epsilon: 0.5));
    await gesture.moveBy(const Offset(0, 24));
    await tester.pump();
    expect(tester.getTopLeft(anchor).dy, moreOrLessEquals(before + 24, epsilon: 0.5));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(notifier.requests, [20, 20]);
  });

  testWidgets('a short first page keeps the history button visible', (tester) async {
    final notifier = _HistoryNotifier(initialCount: 2);
    await _pump(tester, notifier);
    expect(_historyButton.hitTestable(), findsOneWidget);
    expect(find.text('Message 21').hitTestable(), findsOneWidget);
  });

  testWidgets('scrolling up near the top requests one page and preserves the visible message', (tester) async {
    final notifier = _HistoryNotifier();
    final controller = await _pump(tester, notifier);
    controller.jumpTo(controller.position.minScrollExtent + 220);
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
    expect(controller.position.extentBefore, greaterThan(0));
    controller.jumpTo(controller.position.minScrollExtent);
    await tester.pumpAndSettle();
    expect(find.text('Message 0'), findsOneWidget);
    expect(notifier.requests, [20]);
  });

  testWidgets('the history button stays available after a failed request', (tester) async {
    final notifier = _HistoryNotifier(failFirst: true);
    final controller = await _pump(tester, notifier);
    controller.jumpTo(controller.position.minScrollExtent);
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
    controller.jumpTo(controller.position.minScrollExtent);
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
