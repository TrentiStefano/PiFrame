// The pin rail draws a faint tick for each prompt and a bright one for each pinned message in the transcript's
// scrollbar track, from 900 px up and only while the transcript scrolls. A tick's card lists its messages with Jump
// and Unpin; a jump loads older history until the message is there, scrolls to it and highlights it (#249).
import 'dart:async';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/services.dart';
import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame/data/daemon/daemon_providers.dart';
import 'package:pi_frame/data/daemon/pcp_client.dart';
import 'package:pi_frame/data/daemon/pin_rail_provider.dart';
import 'package:pi_frame/data/transcript/step_grouping_settings.dart';
import 'package:pi_frame/domain/session/agent_status.dart';
import 'package:pi_frame/domain/session/session_state.dart';
import 'package:pi_frame/domain/session/transcript_grouping.dart';
import 'package:pi_frame_protocol/pi_frame_protocol.dart';
import 'package:pi_frame/features/transcript/transcript_view.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

const _sid = 'rail';
const _turns = 20;

List<SessionEntry> _turnEntries(int from, int to) => [
  for (var i = from; i < to; i++) ...[
    SessionEntry(id: 'u$i', role: 'user', text: 'Prompt number $i', timestamp: 1000 + i * 10),
    SessionEntry(
      id: 'a$i',
      role: 'assistant',
      text: 'Answer number $i\n\nWith a second paragraph.',
      timestamp: 1005 + i * 10,
    ),
  ],
];

Map<String, dynamic> _mark(String id, int position, {bool pinned = false}) => {
  'entryId': id,
  'role': id.startsWith('u') ? 'user' : 'assistant',
  'position': position,
  'excerpt': id.startsWith('u') ? 'Prompt number ${id.substring(1)}' : 'Answer number ${id.substring(1)}',
  'timestamp': 1000,
  'pinned': pinned,
};

/// A daemon whose rail the test sets, and which records the pin commands.
class _RailClient extends PcpClient {
  _RailClient(this.rail) : super(port: 1, token: 'test');

  Map<String, dynamic> rail;
  final commands = <String>[];

  @override
  Stream<PcpEvent> events(String sessionId) => const Stream.empty();

  @override
  Stream<PcpSnapshot> snapshots(String sessionId) => const Stream.empty();

  @override
  Future<Map<String, dynamic>> getPins(String sessionId) async => {'data': rail};

  @override
  Future<Map<String, dynamic>> setMessagePinned(String sessionId, String entryId, {required bool pinned}) async {
    commands.add('${pinned ? 'pin' : 'unpin'} $entryId');
    final marks = [
      for (final mark in (rail['marks'] as List).cast<Map<String, dynamic>>())
        if (mark['entryId'] == entryId) {...mark, 'pinned': pinned} else mark,
    ];
    rail = {...rail, 'marks': marks};
    return {'data': rail};
  }
}

/// A session whose older history arrives in one page when asked for.
class _PagedSession extends SessionStateNotifier {
  _PagedSession(this.older) : super(_sid, null);

  final List<SessionEntry> older;
  int loads = 0;
  Completer<void>? hold;

  @override
  Future<int> loadOlderHistory({int limit = 20}) async {
    loads++;
    if (hold != null) await hold!.future;
    state = state.copyWith(entries: [...older, ...state.entries], hasMoreHistory: false);
    return older.length;
  }
}

Map<String, dynamic> _fullRail({Set<String> pinned = const {'a5'}}) => {
  'messageCount': _turns * 2,
  'marks': [
    for (var i = 0; i < _turns; i++) _mark('u$i', i * 2, pinned: pinned.contains('u$i')),
    for (final id in pinned)
      if (id.startsWith('a')) _mark(id, int.parse(id.substring(1)) * 2 + 1, pinned: true),
  ],
};

Future<(_RailClient, _PagedSession)> _pump(
  WidgetTester tester, {
  double width = 1200,
  double height = 900,
  List<SessionEntry>? loaded,
  List<SessionEntry> older = const [],
  Map<String, dynamic>? rail,
}) async {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final client = _RailClient(rail ?? _fullRail());
  final session = _PagedSession(older)
    ..state = SessionState(
      sessionId: _sid,
      cwd: '/repo',
      agentStatus: AgentStatus.settled,
      entries: loaded ?? _turnEntries(0, _turns),
      hasMoreHistory: older.isNotEmpty,
    );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        daemonEndpointProvider.overrideWith((ref) async => null),
        sessionStateFamily(_sid).overrideWith((ref) => session),
        pinRailFamily(_sid).overrideWith((ref) => PinRailNotifier(_sid, client)),
        stepGroupingSettingsProvider.overrideWith(
          (ref) => StepGroupingSettingsNotifier()..setMode(StepGroupingMode.always),
        ),
      ],
      child: MaterialApp(
        theme: ThemeData.dark().copyWith(extensions: const [FrameTokens.dark]),
        home: MediaQuery(
          data: MediaQueryData(size: Size(width, height), disableAnimations: true),
          child: const Scaffold(body: TranscriptView(sessionId: _sid)),
        ),
      ),
    ),
  );
  for (var i = 0; i < 4; i++) {
    await tester.pump();
  }
  return (client, session);
}

Finder _tick(String id) => find.byKey(ValueKey('pin-rail-tick-$id'));
Finder _highlight(String id) => find.byKey(ValueKey('jump-highlight-$id'));

Future<void> _hover(WidgetTester tester, Finder target) async {
  final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
  addTearDown(gesture.removePointer);
  await gesture.addPointer(location: tester.getCenter(target));
  await gesture.moveTo(tester.getCenter(target));
  await tester.pump(FrameMotionTokens.tooltipWait);
  await tester.pump();
}

/// Whether keyboard focus is on [target] or inside it.
bool _focused(WidgetTester tester, Finder target) {
  final focused = FocusManager.instance.primaryFocus?.context;
  if (focused == null) return false;
  final element = tester.element(target);
  var inside = identical(focused, element);
  focused.visitAncestorElements((ancestor) {
    if (identical(ancestor, element)) inside = true;
    return !inside;
  });
  return inside;
}

Future<void> _settleHighlight(WidgetTester tester) async {
  await tester.pump(FrameMotionTokens.jumpHighlight);
  await tester.pump();
}

void main() {
  testWidgets('scrolling between tall and short replies keeps the thumb stable and moving forward', (tester) async {
    final entries = _turnEntries(0, _turns);
    entries[35] = SessionEntry(id: 'a17', role: 'assistant', text: 'Tall paragraph.\n\n' * 70, timestamp: 1175);
    await _pump(tester, loaded: entries);
    final list = find.byKey(const ValueKey('transcript-scroll'));
    final scroll = tester.widget<ScrollView>(list).controller!;
    final thumb = find.byKey(const ValueKey('history-thumb'));
    var previous = tester.getRect(thumb);
    final bottom = previous.bottom;
    for (var i = 0; i < 45; i++) {
      scroll.position.pointerScroll(-100);
      await tester.pumpAndSettle();
      final current = tester.getRect(thumb);
      expect(current.height, closeTo(previous.height, 0.1));
      expect(current.top, lessThanOrEqualTo(previous.top + 0.1));
      previous = current;
    }
    expect(previous.bottom, lessThan(bottom - 100));
    scroll.jumpTo(scroll.position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(tester.getRect(thumb).bottom, closeTo(bottom, 1));
  });

  testWidgets('a tall viewport opens a long conversation at the true bottom', (tester) async {
    await _pump(tester, height: 1900);
    final list = find.byKey(const ValueKey('transcript-scroll'));
    final scroll = tester.widget<ScrollView>(list).controller!;
    expect(scroll.position.extentBefore, greaterThan(0));
    expect(scroll.position.extentAfter, lessThan(1));
    expect(
      tester.getBottomLeft(find.byKey(const ValueKey('entry_row_a19'))).dy,
      closeTo(tester.getBottomLeft(list).dy - 28, 1),
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('streaming reuses completed rows and the rail, scrolling only moves tick targets', (tester) async {
    final (_, session) = await _pump(tester);
    final answer = find.byKey(const ValueKey('entry_row_a18'));
    final row = tester.widget(answer);
    final tick = tester.widget(_tick('u0'));
    session.state = session.state.copyWith(agentStatus: AgentStatus.working, streamingTextBlocks: {0: 'Next fragment'});
    await tester.pump();
    expect(tester.widget(answer), same(row));
    expect(tester.widget(_tick('u0')), same(tick));
    final thumb = find.byKey(const ValueKey('history-thumb'));
    final handle = tester.widget(thumb);
    final start = tester.getCenter(thumb).dy;
    await tester.drag(find.byKey(const ValueKey('transcript-scroll')), const Offset(0, 300));
    await tester.pump();
    await tester.pump();
    expect(tester.widget(_tick('u0')), same(tick));
    expect(tester.getCenter(thumb).dy, lessThan(start));
    expect(tester.widget(thumb), same(handle));
    final bottom = tester.getCenter(_tick('u19')).dy;
    tester.view.physicalSize = const Size(1200, 800);
    await tester.pump();
    expect(tester.getCenter(_tick('u19')).dy, lessThan(bottom));
    expect(tester.widget(_tick('u0')), same(tick));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('entering a different tick retires the previous card immediately', (tester) async {
    await _pump(tester);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: tester.getCenter(_tick('u4')));
    await tester.pump(FrameMotionTokens.tooltipWait);
    await tester.pump();
    final card = find.byKey(const ValueKey('pin-rail-card'));
    expect(card, findsOneWidget);
    await mouse.moveTo(tester.getCenter(card));
    await tester.pump();
    await mouse.moveTo(tester.getCenter(_tick('u7')));
    await tester.pump();
    expect(card, findsNothing);
    await tester.pump(FrameMotionTokens.tooltipWait);
    await tester.pump();
    expect(card, findsOneWidget);
    expect(find.descendant(of: card, matching: find.text('Prompt number 7')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  for (final id in ['u1', 'a5']) {
    testWidgets('jump highlight fits the painted message $id', (tester) async {
      await _pump(tester);
      await tester.tap(_tick(id));
      for (var i = 0; i < 6; i++) {
        await tester.pump();
      }
      final surface = id == 'u1'
          ? find
                .ancestor(
                  of: find.text('Prompt number 1', findRichText: true),
                  matching: find.byWidgetPredicate((w) => w is Container && w.constraints?.maxWidth == 720),
                )
                .first
          : find.byKey(ValueKey('assistant_turn_$id'));
      expect(tester.getRect(_highlight(id)), tester.getRect(surface));
      await _settleHighlight(tester);
    });
  }

  testWidgets('prompts get faint ticks and pinned messages bright ones, at their positions', (tester) async {
    await _pump(tester);
    expect(_tick('u0'), findsOneWidget);
    expect(_tick('u19'), findsOneWidget);
    expect(_tick('a5'), findsOneWidget);

    final top = tester.getCenter(_tick('u0')).dy;
    final pinned = tester.getCenter(_tick('a5')).dy;
    final bottom = tester.getCenter(_tick('u19')).dy;
    expect(top, lessThan(pinned));
    expect(pinned, lessThan(bottom));
    // a5 is message 11 of 40: about 29% of the way between message 0 and message 38.
    expect((pinned - top) / (bottom - top), closeTo(11 / 38, 0.02));

    expect(tester.getSemantics(_tick('a5')), isSemantics(label: 'Pinned message: Answer number 5', isButton: true));
    expect(tester.getSemantics(_tick('u0')), isSemantics(label: 'Prompt: Prompt number 0', isButton: true));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a drag into unloaded messages centers the target and accepts wheel input over the handle', (
    tester,
  ) async {
    final (_, session) = await _pump(tester, loaded: _turnEntries(10, _turns), older: _turnEntries(0, 10));
    final list = find.byKey(const ValueKey('transcript-scroll'));
    final scroll = tester.widget<ScrollView>(list).controller!;
    final track = tester.getRect(list);
    final thumb = find.byKey(const ValueKey('history-thumb'));
    final start = tester.getCenter(thumb);
    final drag = await tester.startGesture(start, kind: PointerDeviceKind.mouse);
    final destination = Offset(start.dx, tester.getCenter(_tick('u4')).dy);
    await drag.moveTo(destination);
    await drag.up();
    await tester.pumpAndSettle();
    expect(session.loads, 1);
    expect(tester.getCenter(thumb).dy, closeTo(destination.dy, 2));
    expect(tester.getCenter(find.text('Prompt number 4', findRichText: true)).dy, closeTo(track.center.dy, 35));
    final before = scroll.offset;
    await tester.sendEventToBinding(
      PointerScrollEvent(position: tester.getCenter(thumb), scrollDelta: const Offset(0, 100)),
    );
    await tester.pumpAndSettle();
    expect(scroll.offset, closeTo(before + 100, 1));
  });
  const thumbKey = ValueKey('history-thumb');
  testWidgets('whole history thumb stays aligned across prepends and pushes only nearby tick targets', (tester) async {
    final (_, session) = await _pump(tester, loaded: _turnEntries(10, _turns), older: _turnEntries(0, 10));
    final list = find.byKey(const ValueKey('transcript-scroll'));
    final scroll = tester.widget<ScrollView>(list).controller!;
    scroll.jumpTo(scroll.position.minScrollExtent + 100);
    await tester.pumpAndSettle();
    final track = tester.getRect(list);
    final thumb = find.byKey(thumbKey);
    expect(thumb, findsOneWidget);
    final before = tester.getRect(thumb);
    expect(before.width, 4);
    expect(before.height, greaterThanOrEqualTo(24));
    expect(before.center.dy, greaterThan(track.center.dy));
    final nearby = [for (var i = 10; i < _turns; i++) tester.getRect(_tick('u$i'))]
        .where((r) => r.center.dy >= before.top && r.center.dy <= before.bottom);
    expect(nearby, isNotEmpty);
    final shifted = [for (var i = 10; i < _turns; i++) _tick('u$i')]
        .firstWhere((tick) => nearby.contains(tester.getRect(tick)));
    expect(shifted.hitTestable(), findsOneWidget);
    for (final tick in nearby) {
      expect(tick.right, lessThan(before.left));
    }
    expect(tester.getRect(_tick('u0')).right, closeTo(track.right, 1));
    await session.loadOlderHistory();
    await tester.pumpAndSettle();
    expect(tester.getRect(thumb).center.dy, closeTo(before.center.dy, 1));
    scroll.jumpTo(scroll.position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(tester.getRect(thumb).bottom, closeTo(track.bottom, 1));
  });

  testWidgets('dragging to older history loads it and a newer drag wins', (tester) async {
    final (_, session) = await _pump(tester, loaded: _turnEntries(10, _turns), older: _turnEntries(0, 10));
    session.hold = Completer<void>();
    final list = find.byKey(const ValueKey('transcript-scroll'));
    final track = tester.getRect(list);
    final thumb = find.byKey(thumbKey);
    final start = tester.getCenter(thumb);
    final drag = await tester.startGesture(start, kind: PointerDeviceKind.mouse);
    await drag.moveTo(Offset(start.dx, track.top + 5));
    await tester.pump();
    await tester.pump();
    expect(session.loads, 1);
    expect(tester.getRect(thumb).top, closeTo(track.top, 1));
    await drag.up();
    final newer = await tester.startGesture(tester.getCenter(thumb), kind: PointerDeviceKind.mouse);
    await newer.moveTo(start);
    await newer.up();
    await tester.pump();
    session.hold!.complete();
    await tester.pumpAndSettle();
    expect(session.loads, 1);
    expect(tester.getRect(thumb).bottom, closeTo(track.bottom, 1));
    expect(tester.widget<ScrollView>(list).controller!.position.extentAfter, closeTo(0, 1));
  });

  testWidgets('the rail is hidden when the transcript does not scroll and below 900 px', (tester) async {
    await _pump(
      tester,
      loaded: _turnEntries(0, 1),
      rail: {
        'messageCount': 2,
        'marks': [_mark('u0', 0, pinned: true)],
      },
    );
    expect(_tick('u0'), findsNothing, reason: 'nothing scrolls');
    await tester.pumpWidget(const SizedBox());

    await _pump(tester, width: 800);
    expect(_tick('u0'), findsNothing, reason: 'single-pane layout');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('close ticks merge; the card lists each message and Unpin removes a pin', (tester) async {
    final (client, _) = await _pump(
      tester,
      rail: {
        'messageCount': 400,
        'marks': [_mark('u0', 0), _mark('a0', 1, pinned: true), _mark('u1', 2), _mark('u19', 300)],
      },
    );
    expect(_tick('a0'), findsOneWidget, reason: 'the merged tick is named after its pinned message');
    expect(_tick('u0'), findsNothing);
    expect(_tick('u1'), findsNothing);

    await _hover(tester, _tick('a0'));
    final card = find.byKey(const ValueKey('pin-rail-card'));
    expect(card, findsOneWidget);
    expect(tester.getTopLeft(card).dy, greaterThanOrEqualTo(0));
    for (final excerpt in ['Prompt number 0', 'Answer number 0', 'Prompt number 1']) {
      expect(
        find.descendant(of: card, matching: find.text(excerpt)),
        findsOneWidget,
        reason: excerpt,
      );
    }
    expect(
      find.descendant(of: card, matching: find.text('Unpin')),
      findsOneWidget,
      reason: 'only the pinned one',
    );

    await tester.tap(find.descendant(of: card, matching: find.text('Unpin')));
    await tester.pump();
    await tester.pump();
    expect(client.commands, ['unpin a0']);
    expect(_tick('u0'), findsOneWidget, reason: 'with no pin left the merged tick is named after its first prompt');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a click on a tick for unloaded history loads it, scrolls to the message and highlights it', (
    tester,
  ) async {
    final (_, session) = await _pump(tester, loaded: _turnEntries(10, _turns), older: _turnEntries(0, 10));
    expect(find.text('Prompt number 0', findRichText: true), findsNothing);

    await tester.tap(_tick('u0'));
    for (var i = 0; i < 6; i++) {
      await tester.pump();
    }
    expect(session.loads, 1);
    expect(_highlight('u0'), findsOneWidget);
    final row = tester.getRect(find.text('Prompt number 0', findRichText: true));
    expect(row.top, greaterThanOrEqualTo(0));
    expect(row.bottom, lessThanOrEqualTo(900), reason: 'the message is scrolled into view');

    await _settleHighlight(tester);
    expect(_highlight('u0'), findsNothing, reason: 'the highlight is brief');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('ticks are in focus order; Enter jumps and the context-menu key offers Unpin', (tester) async {
    final (client, _) = await _pump(tester);
    final first = Focus.of(tester.element(find.descendant(of: _tick('u0'), matching: find.byType(Container))));
    first.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(_focused(tester, _tick('u1')), isTrue, reason: 'Tab moves to the next tick down');

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    for (var i = 0; i < 4; i++) {
      await tester.pump();
    }
    expect(_highlight('u1'), findsOneWidget, reason: 'Enter jumps');
    await _settleHighlight(tester);

    Focus.of(tester.element(find.descendant(of: _tick('a5'), matching: find.byType(Container)))).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Unpin message'));
    await tester.pumpAndSettle();
    expect(client.commands, ['unpin a5']);
    await tester.pumpWidget(const SizedBox());
  });
}
