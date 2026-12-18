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

// Sample the interactive thumb itself, including Flutter's minimum extent.
Rect _thumb(WidgetTester tester) {
  final view = find.byKey(const ValueKey('transcript-scroll'));
  final area = tester.getRect(view);
  final painter = tester
      .widgetList<CustomPaint>(find.byType(CustomPaint))
      .map((paint) => paint.foregroundPainter)
      .whereType<ScrollbarPainter>()
      .firstWhere(
        (painter) => List.generate(area.height.floor(), (y) => y).any(
          (y) => painter.hitTestOnlyThumbInteractive(Offset(area.width - 3, y.toDouble()), PointerDeviceKind.mouse),
        ),
      );
  final hits = <double>[
    for (double y = 0; y < area.height; y++)
      if (painter.hitTestOnlyThumbInteractive(Offset(area.width - 3, y), PointerDeviceKind.mouse)) y,
  ];
  return Rect.fromLTRB(area.right - 6, area.top + hits.first, area.right, area.top + hits.last + 1);
}

void main() {
  testWidgets('only scrolled content fades under the header and the fade passes through wheel input', (tester) async {
    final controller = await _pump(tester, _HistoryNotifier());
    final view = tester.getRect(find.byKey(const ValueKey('transcript-scroll')));
    final fade = find.byKey(const ValueKey('history-header-fade'));
    expect(fade, findsOneWidget);
    final rect = tester.getRect(fade);
    expect(rect.top, view.top);
    expect(rect.height, inInclusiveRange(16, 24));
    final gradient = (tester.widget<DecoratedBox>(fade).decoration as BoxDecoration).gradient! as LinearGradient;
    expect(gradient.colors.first, FrameTokens.dark.surface);
    expect(gradient.colors.last.a, 0);
    final before = controller.offset;
    await tester.sendEventToBinding(PointerScrollEvent(position: rect.center, scrollDelta: const Offset(0, -60)));
    await tester.pumpAndSettle();
    expect(controller.offset, closeTo(before - 60, 1));
    controller.jumpTo(controller.position.minScrollExtent);
    await tester.pumpAndSettle();
    expect(fade, findsNothing);
    expect(_historyButton.hitTestable(), findsOneWidget);
  });

  testWidgets('Windows paints only one thumb for the history viewport', (tester) async {
    final notifier = _HistoryNotifier();
    final controller = await _pump(tester, notifier);
    controller.jumpTo(controller.position.minScrollExtent);
    await tester.pumpAndSettle();
    await tester.tap(_historyButton);
    notifier.releasePage.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 64));
    final area = tester.getSize(find.byKey(const ValueKey('transcript-scroll')));
    final painters = find
        .byType(CustomPaint)
        .evaluate()
        .where(
          (element) => (element.widget as CustomPaint).foregroundPainter is ScrollbarPainter && element.size == area,
        );
    expect(painters, hasLength(1));
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('a page arriving during a drag keeps the thumb under the mouse until release', (tester) async {
    final notifier = _HistoryNotifier();
    final controller = await _pump(tester, notifier);
    controller.jumpTo(controller.position.minScrollExtent);
    await tester.pumpAndSettle();
    await tester.tap(_historyButton);
    await tester.pump();
    final start = _thumb(tester);
    final drag = await tester.startGesture(start.center, kind: PointerDeviceKind.mouse);
    await drag.moveBy(const Offset(0, 60));
    await tester.pump();
    notifier.releasePage.complete();
    await tester.pumpAndSettle();
    expect(_thumb(tester).center.dy - start.center.dy, moreOrLessEquals(60, epsilon: 3));
    await drag.moveBy(const Offset(0, -30));
    await tester.pump();
    expect(_thumb(tester).center.dy - start.center.dy, moreOrLessEquals(30, epsilon: 3));
    await drag.up();
    await tester.pumpAndSettle();
    expect(_thumb(tester).top, greaterThan(start.top + 100));
  });

  testWidgets('a page eases the thumb into its loaded range without moving the message', (tester) async {
    final notifier = _HistoryNotifier();
    final controller = await _pump(tester, notifier);
    controller.jumpTo(controller.position.minScrollExtent);
    await tester.pumpAndSettle();
    await tester.tap(_historyButton);
    await tester.pump();
    final anchor = find.text('Message 20');
    final messageTop = tester.getTopLeft(anchor).dy;
    final start = _thumb(tester);
    notifier.releasePage.complete();
    final frames = <Rect>[start];
    for (var i = 0; i < 24; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      frames.add(_thumb(tester));
      expect(tester.getTopLeft(anchor).dy, moreOrLessEquals(messageTop, epsilon: 0.5));
    }
    final end = frames.last;
    expect(end.top, greaterThan(start.top + 50));
    expect(end.height, lessThan(start.height));
    for (var i = 1; i < frames.length; i++) {
      expect(frames[i].top - frames[i - 1].top, inInclusiveRange(0, (end.top - start.top) * 0.2));
      expect(frames[i].height, lessThanOrEqualTo(frames[i - 1].height + 1));
    }
    final view = tester.getRect(find.byKey(const ValueKey('transcript-scroll')));
    final position = controller.position;
    final fraction = position.extentBefore / (position.extentBefore + position.extentAfter);
    expect(end.top - view.top, moreOrLessEquals(fraction * (view.height - end.height), epsilon: 2));
    final drag = await tester.startGesture(end.center, kind: PointerDeviceKind.mouse);
    await drag.moveBy(const Offset(0, 40));
    await tester.pump();
    await drag.moveBy(const Offset(0, 45));
    await tester.pump();
    expect(_thumb(tester).center.dy - end.center.dy, moreOrLessEquals(85, epsilon: 3));
    await drag.moveBy(const Offset(0, -50));
    await tester.pump();
    expect(_thumb(tester).center.dy - end.center.dy, moreOrLessEquals(35, epsilon: 3));
    await drag.up();
    await tester.pumpAndSettle();
  });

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

  for (final reduced in [false, true]) {
    testWidgets('Windows wheel responds immediately and preserves distance with reduced motion = $reduced', (
      tester,
    ) async {
      final notifier = _HistoryNotifier();
      final controller = await _pump(tester, notifier, reducedMotion: reduced);
      final center = tester.getCenter(find.byKey(const ValueKey('transcript-scroll')));
      final start = controller.offset;
      Future<void> wheel(double dy) async {
        await tester.sendEventToBinding(PointerScrollEvent(position: center, scrollDelta: Offset(0, dy)));
        await tester.pump();
      }

      await wheel(-100);
      final first = start - controller.offset;
      expect(first, greaterThan(0));
      expect(first, reduced ? closeTo(100, 0.1) : lessThan(100));
      await tester.pump(const Duration(milliseconds: 32));
      if (!reduced) expect(start - controller.offset, greaterThan(first));
      await wheel(-100);
      await wheel(-100);
      await tester.pumpAndSettle();
      expect(controller.offset, closeTo(start - 300, 0.1));
      await wheel(8);
      expect(controller.offset, closeTo(start - 292, 0.1));
      await wheel(-100);
      final turning = controller.offset;
      await wheel(100);
      expect(controller.offset, greaterThan(turning));
      controller.jumpTo(start);
      await tester.pumpAndSettle();
      expect(controller.offset, closeTo(start, 0.1));
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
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
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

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
    // The message menu also handles touch. Get past gesture recognition
    // and the physics motion threshold before completing the page.
    final initialOffset = controller.offset;
    await gesture.moveBy(const Offset(0, 40));
    await tester.pump();
    await gesture.moveBy(const Offset(0, 24));
    await tester.pump();
    expect(controller.offset, lessThan(initialOffset));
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
