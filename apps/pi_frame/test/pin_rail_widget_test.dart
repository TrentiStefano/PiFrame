// The transcript has two independent controls (#249, #300). At the right edge, a thumb follows the scroll position in
// pixels and knows nothing of messages or pins. At the left edge, the pin rail lists each prompt and pinned message
// as a tick in a compact column that never moves while scrolling. Ticks of the messages on screen are brighter,
// ticks near the pointer grow, and resting on one previews the message with a pin button. A click jumps at once,
// loading older history when needed.
import 'dart:async';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/gestures.dart' show PointerScrollEvent, kSecondaryMouseButton;
import 'package:flutter/rendering.dart' show RenderCustomPaint;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame/data/daemon/daemon_providers.dart';
import 'package:pi_frame/data/daemon/pcp_client.dart';
import 'package:pi_frame/data/daemon/pin_rail_provider.dart';
import 'package:pi_frame/data/daemon/remote_mode_provider.dart';
import 'package:pi_frame/data/transcript/step_grouping_settings.dart';
import 'package:pi_frame/domain/session/agent_status.dart';
import 'package:pi_frame/domain/session/session_state.dart';
import 'package:pi_frame/domain/session/transcript_grouping.dart';
import 'package:pi_frame/features/transcript/pin_rail_overlay.dart';
import 'package:pi_frame/features/transcript/transcript_scrollbar.dart';
import 'package:pi_frame/features/transcript/transcript_view.dart';
import 'package:pi_frame_protocol/pi_frame_protocol.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

const _sid = 'rail';
const _other = 'other';
const _turns = 20;

List<SessionEntry> _turnEntries(int from, int to, {String prefix = ''}) => [
  for (var i = from; i < to; i++) ...[
    SessionEntry(id: '${prefix}u$i', role: 'user', text: 'Prompt number $i', timestamp: 1000 + i * 10),
    SessionEntry(
      id: '${prefix}a$i',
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
  _PagedSession(String sessionId, this.older) : super(sessionId, null);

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

/// The session on screen; tests switch it to [_other].
final _shown = ValueNotifier(_sid);

Future<(_RailClient, _PagedSession)> _pump(
  WidgetTester tester, {
  double width = 1200,
  double height = 900,
  List<SessionEntry>? loaded,
  List<SessionEntry> older = const [],
  Map<String, dynamic>? rail,
  bool reducedMotion = true,
  RemoteAccessMode mode = RemoteAccessMode.local,
}) async {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  _shown.value = _sid;
  final client = _RailClient(rail ?? _fullRail());
  final session = _PagedSession(_sid, older)
    ..state = SessionState(
      sessionId: _sid,
      cwd: '/repo',
      agentStatus: AgentStatus.settled,
      entries: loaded ?? _turnEntries(0, _turns),
      hasMoreHistory: older.isNotEmpty,
    );
  final other = _PagedSession(_other, const [])
    ..state = SessionState(
      sessionId: _other,
      cwd: '/repo',
      agentStatus: AgentStatus.settled,
      entries: _turnEntries(0, _turns, prefix: 'o'),
    );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        daemonEndpointProvider.overrideWith((ref) async => null),
        sessionStateFamily(_sid).overrideWith((ref) => session),
        sessionStateFamily(_other).overrideWith((ref) => other),
        pinRailFamily(_sid).overrideWith((ref) => PinRailNotifier(_sid, client)),
        pinRailFamily(_other).overrideWith((ref) => PinRailNotifier(_other, _RailClient(_fullRail(pinned: {})))),
        remoteModeProvider.overrideWith((ref) => RemoteModeNotifier(null)..state = mode),
        stepGroupingSettingsProvider.overrideWith(
          (ref) => StepGroupingSettingsNotifier()..setMode(StepGroupingMode.always),
        ),
      ],
      child: MaterialApp(
        theme: ThemeData.dark().copyWith(extensions: const [FrameTokens.dark]),
        home: MediaQuery(
          data: MediaQueryData(size: Size(width, height), disableAnimations: reducedMotion),
          child: Scaffold(
            body: ValueListenableBuilder<String>(
              valueListenable: _shown,
              builder: (context, id, _) => TranscriptView(sessionId: id),
            ),
          ),
        ),
      ),
    ),
  );
  for (var i = 0; i < 4; i++) {
    await tester.pump();
  }
  return (client, session);
}

final _list = find.byKey(const ValueKey('transcript-scroll'));
final _thumb = find.byKey(const ValueKey('transcript-thumb'));
final _card = find.byKey(const ValueKey('pin-rail-card'));
Finder _tick(String id) => find.byKey(ValueKey('pin-rail-tick-$id'));
Finder _highlight(String id) => find.byKey(ValueKey('jump-highlight-$id'));
ScrollPosition _position(WidgetTester tester) => tester.widget<ScrollView>(_list).controller!.position;

/// The entries the rail currently treats as on screen.
Set<String> _visible(WidgetTester tester) =>
    tester.widget<PinRailOverlay>(find.byType(PinRailOverlay)).visibleEntries.value;

Future<TestGesture> _mouseAt(WidgetTester tester, Offset location) async {
  final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
  addTearDown(gesture.removePointer);
  await gesture.addPointer(location: location);
  await gesture.moveTo(location);
  await tester.pump();
  return gesture;
}

Future<TestGesture> _hover(WidgetTester tester, Finder target) async {
  final gesture = await _mouseAt(tester, tester.getCenter(target));
  await tester.pump(FrameMotionTokens.tooltipWait);
  await tester.pump();
  return gesture;
}

/// The lengths of the ticks as painted, top to bottom.
List<double> _tickLengths(WidgetTester tester) {
  final paint = tester.renderObject<RenderCustomPaint>(
    find.descendant(of: find.byType(PinRailOverlay), matching: find.byType(CustomPaint)).first,
  );
  final lengths = <double>[];
  expect(
    paint,
    paints..everything((method, arguments) {
      if (method == #drawRRect) {
        final rect = arguments.first as RRect;
        if (rect.height <= 3) lengths.add(rect.width);
      }
      return true;
    }),
  );
  return lengths;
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

Future<void> _frames(WidgetTester tester, [int count = 6]) async {
  for (var i = 0; i < count; i++) {
    await tester.pump();
  }
}

void main() {
  group('scrollbar', () {
    testWidgets('the thumb is the same whatever the rail holds', (tester) async {
      Future<Rect> thumbWith(Map<String, dynamic> rail) async {
        await _pump(tester, rail: rail);
        _position(tester).jumpTo(_position(tester).minScrollExtent + 600);
        await tester.pumpAndSettle();
        final rect = tester.getRect(_thumb);
        await tester.pumpWidget(const SizedBox());
        return rect;
      }

      final none = await thumbWith({'messageCount': 0, 'marks': <Object>[]});
      final some = await thumbWith(_fullRail());
      final many = await thumbWith({
        'messageCount': 900,
        'marks': [for (var i = 0; i < 300; i++) _mark('u$i', i * 3, pinned: i.isEven)],
      });
      expect(some, none);
      expect(many, none);
    });

    testWidgets('wheeling through tall and short replies moves the thumb steadily up and back down', (tester) async {
      final entries = _turnEntries(0, _turns);
      entries[35] = SessionEntry(id: 'a17', role: 'assistant', text: 'Tall paragraph.\n\n' * 70, timestamp: 1175);
      entries[21] = SessionEntry(id: 'a10', role: 'assistant', text: 'Tall paragraph.\n\n' * 40, timestamp: 1105);
      await _pump(tester, loaded: entries, reducedMotion: false);
      final view = tester.getRect(_list);
      var previous = tester.getRect(_thumb);
      expect(previous.bottom, closeTo(view.bottom, 1));
      final start = previous;
      while (_position(tester).extentBefore > 0) {
        _position(tester).pointerScroll(-100);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 16));
        final current = tester.getRect(_thumb);
        expect(current.top, lessThanOrEqualTo(previous.top + 0.01), reason: 'never runs backwards');
        // A measured tall reply resizes the thumb over several frames, never in one step.
        expect((current.height - previous.height).abs(), lessThan(4), reason: 'no abrupt resize');
        previous = current;
      }
      await tester.pumpAndSettle();
      expect(tester.getRect(_thumb).top, closeTo(view.top, 0.5));
      while (_position(tester).extentAfter > 0) {
        _position(tester).pointerScroll(100);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 16));
        final current = tester.getRect(_thumb);
        expect(current.top, greaterThanOrEqualTo(previous.top - 0.01), reason: 'never runs backwards');
        previous = current;
      }
      await tester.pumpAndSettle();
      expect(tester.getRect(_thumb).bottom, closeTo(start.bottom, 0.5));
    });

    testWidgets('dragging the thumb is exact and reaches both ends; older history loads at the top', (tester) async {
      final (_, session) = await _pump(tester, loaded: _turnEntries(10, _turns), older: _turnEntries(0, 10));
      final view = tester.getRect(_list);
      final start = tester.getCenter(_thumb);
      final drag = await tester.startGesture(start, kind: PointerDeviceKind.mouse);
      await drag.moveBy(const Offset(0, -40));
      await tester.pump();
      expect(tester.getCenter(_thumb).dy, closeTo(start.dy - 40, 0.5), reason: 'the thumb stays under the mouse');
      await drag.moveTo(Offset(start.dx, view.top - 50));
      await tester.pump();
      // Held at the top, the content follows the top while the older page arrives and its rows are measured.
      await tester.pumpAndSettle();
      expect(session.loads, 1, reason: 'reaching the top asks for the older page like any drag');
      expect(_position(tester).pixels, closeTo(_position(tester).minScrollExtent, 0.5));
      expect(find.text('Prompt number 0', findRichText: true), findsOneWidget);
      expect(tester.getRect(_thumb).top, closeTo(view.top, 0.5));
      await drag.moveTo(Offset(start.dx, view.bottom + 50));
      await tester.pumpAndSettle();
      expect(_position(tester).extentAfter, closeTo(0, 0.5));
      expect(tester.getRect(_thumb).bottom, closeTo(view.bottom, 0.5));
      await drag.up();
      await tester.pumpAndSettle();
      expect(tester.getRect(_thumb).bottom, closeTo(view.bottom, 0.5));
    });

    testWidgets('a press on the track beside the thumb pages toward the press', (tester) async {
      await _pump(tester);
      final view = tester.getRect(_list);
      final thumb = tester.getRect(_thumb);
      final before = _position(tester).pixels;
      await tester.tapAt(Offset(thumb.center.dx, view.top + 4), kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(_position(tester).pixels, closeTo(before - _position(tester).viewportDimension, 1));
      await tester.tapAt(Offset(thumb.center.dx, view.bottom - 4), kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(_position(tester).pixels, closeTo(before, 1), reason: 'below the thumb pages back down');
    });

    testWidgets('wheel input over the thumb or the rail scrolls the transcript', (tester) async {
      await _pump(tester);
      for (final target in [_thumb, _tick('u10')]) {
        final before = _position(tester).pixels;
        await tester.sendEventToBinding(
          PointerScrollEvent(position: tester.getCenter(target), scrollDelta: const Offset(0, -100)),
        );
        await tester.pumpAndSettle();
        expect(_position(tester).pixels, closeTo(before - 100, 1));
      }
    });
  });

  group('rail', () {
    testWidgets('ticks sit at the left edge in a compact column that stays put while scrolling', (tester) async {
      await _pump(tester);
      final view = tester.getRect(_list);
      final ticks = [for (var i = 0; i < _turns; i++) tester.getRect(_tick('u$i'))];
      expect(ticks.first.left, view.left);
      expect(ticks.first.right, lessThanOrEqualTo(view.left + kPinRailWidth));
      for (var i = 1; i < ticks.length; i++) {
        expect(ticks[i].top, greaterThan(ticks[i - 1].top));
      }
      final pinned = tester.getRect(_tick('a5'));
      expect(pinned.top, greaterThan(ticks[5].top));
      expect(pinned.top, lessThan(ticks[6].top));
      expect(ticks.last.bottom - ticks.first.top, lessThan(view.height / 2), reason: 'compact, not spread out');
      expect((ticks.first.top + ticks.last.bottom) / 2, closeTo(view.center.dy, kPinRailTickSpacing));

      await tester.drag(_list, const Offset(0, 600));
      await tester.pumpAndSettle();
      expect(tester.getRect(_tick('u0')), ticks.first);
      expect(tester.getRect(_tick('u19')), ticks.last);
      expect(tester.getSemantics(_tick('a5')), isSemantics(label: 'Pinned message: Answer number 5', isButton: true));
      expect(tester.getSemantics(_tick('u0')), isSemantics(label: 'Prompt: Prompt number 0', isButton: true));
    });

    testWidgets('the messages on screen, and only those, are highlighted as the view moves', (tester) async {
      await _pump(tester);
      Set<String> onScreen() {
        final view = tester.getRect(_list);
        return {
          for (var i = 0; i < _turns; i++)
            for (final id in ['u$i', 'a$i'])
              if (find.byKey(ValueKey('entry_row_$id')).evaluate().isNotEmpty &&
                  tester.getRect(find.byKey(ValueKey('entry_row_$id'))).overlaps(view))
                id,
        };
      }

      expect(_visible(tester), containsAll(onScreen()));
      expect(_visible(tester), contains('u19'));
      expect(_visible(tester), isNot(contains('u0')));
      final lengths = _tickLengths(tester);
      expect(lengths.last, greaterThan(lengths.first), reason: 'the on-screen tick is longer');

      _position(tester).jumpTo(_position(tester).minScrollExtent);
      await tester.pump();
      await tester.pump();
      final top = _visible(tester).where((id) => id.startsWith('u') || id.startsWith('a')).toSet();
      expect(top, onScreen(), reason: 'partly visible rows count, rows kept alive off screen do not');
      expect(top, contains('u0'));
      expect(top, isNot(contains('u19')));
    });

    testWidgets('the pointer magnifies the nearest tick most and its neighbours less, targets stay', (tester) async {
      await _pump(tester, reducedMotion: false);
      final targets = [for (var i = 0; i < _turns; i++) tester.getRect(_tick('u$i'))];
      final rest = _tickLengths(tester);
      final mouse = await _mouseAt(tester, tester.getCenter(_tick('u8')));
      await tester.pumpAndSettle();
      final magnified = _tickLengths(tester);
      // Index 8 is u8: a5 sits between u5 and u6 in the column.
      final at = 9;
      expect(magnified[at], greaterThan(rest[at]));
      expect(magnified[at], greaterThanOrEqualTo(magnified[at - 1]));
      expect(magnified[at], greaterThanOrEqualTo(magnified[at + 1]));
      expect(magnified[at - 1], greaterThan(magnified[at - 4]));
      expect(magnified.first, rest.first, reason: 'far ticks stay at rest');
      expect([for (var i = 0; i < _turns; i++) tester.getRect(_tick('u$i'))], targets);

      await mouse.moveTo(tester.getCenter(_tick('u8')) + const Offset(0, kPinRailTickSpacing / 2 - 1));
      await tester.pump();
      expect(tester.getRect(_tick('u8')), targets[8], reason: 'moving within a tick does not move its target');

      await mouse.moveTo(tester.getCenter(_list));
      await tester.pumpAndSettle();
      expect(_tickLengths(tester), rest);
    });

    testWidgets('with reduced motion only the tick under the pointer grows', (tester) async {
      await _pump(tester);
      final rest = _tickLengths(tester);
      await _mouseAt(tester, tester.getCenter(_tick('u8')));
      final hovered = _tickLengths(tester);
      for (var i = 0; i < rest.length; i++) {
        if (i == 9) {
          expect(hovered[i], greaterThan(rest[i]));
        } else {
          expect(hovered[i], rest[i], reason: 'tick $i');
        }
      }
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
      expect(find.byType(PinRailOverlay), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('preview', () {
    testWidgets('resting on a tick previews it to the right of the rail; moving on switches at once', (tester) async {
      await _pump(tester);
      final mouse = await _hover(tester, _tick('u4'));
      expect(_card, findsOneWidget);
      expect(find.descendant(of: _card, matching: find.text('Prompt number 4')), findsOneWidget);
      expect(find.descendant(of: _card, matching: find.text('Jump')), findsNothing);
      final card = tester.getRect(_card);
      expect(card.left, greaterThan(tester.getRect(_tick('u4')).right));
      expect(card.top, greaterThanOrEqualTo(tester.getRect(_list).top));

      await mouse.moveTo(tester.getCenter(_tick('u7')));
      await tester.pump();
      expect(
        find.descendant(of: _card, matching: find.text('Prompt number 7')),
        findsOneWidget,
        reason: 'at once',
      );
      await tester.pumpAndSettle();
      expect(find.descendant(of: _card, matching: find.text('Prompt number 7')), findsOneWidget);
      expect(find.descendant(of: _card, matching: find.text('Prompt number 4')), findsNothing);

      await mouse.moveTo(tester.getCenter(_card));
      await tester.pump(FrameMotionTokens.tooltipWait);
      expect(_card, findsOneWidget, reason: 'the pointer can move into the card');
      await mouse.moveTo(tester.getCenter(_list));
      await tester.pump(FrameMotionTokens.tooltipWait);
      expect(_card, findsNothing);
    });

    testWidgets('the pin button pins and unpins without jumping or closing the card', (tester) async {
      final (client, _) = await _pump(tester);
      await _hover(tester, _tick('u4'));
      final pin = find.byKey(const ValueKey('pin-rail-pin-u4'));
      expect(pin, findsOneWidget);
      final before = _position(tester).pixels;
      await tester.tap(pin);
      await _frames(tester);
      expect(client.commands, ['pin u4']);
      expect(_card, findsOneWidget);
      expect(_highlight('u4'), findsNothing);
      expect(_position(tester).pixels, before);
      expect(tester.getSemantics(_tick('u4')), isSemantics(label: 'Pinned message: Prompt number 4', isButton: true));

      await tester.tap(pin);
      await _frames(tester);
      expect(client.commands, ['pin u4', 'unpin u4']);
      expect(_card, findsOneWidget);
    });

    testWidgets('a merged tick previews each message; pinning one keeps the card open', (tester) async {
      final (client, _) = await _pump(
        tester,
        height: 400,
        rail: {
          'messageCount': 400,
          'marks': [for (var i = 0; i < 100; i++) _mark('u$i', i * 2), _mark('a0', 1, pinned: true)],
        },
      );
      expect(_tick('a0'), findsOneWidget, reason: 'the merged tick is named after its pinned message');
      expect(_tick('u0'), findsNothing);
      await _hover(tester, _tick('a0'));
      for (final excerpt in ['Prompt number 0', 'Answer number 0']) {
        expect(
          find.descendant(of: _card, matching: find.text(excerpt)),
          findsOneWidget,
          reason: excerpt,
        );
      }
      final card = tester.getRect(_card);
      expect(card.top, greaterThanOrEqualTo(0));
      expect(card.bottom, lessThanOrEqualTo(400));

      await tester.tap(find.byKey(const ValueKey('pin-rail-pin-a0')));
      await _frames(tester);
      expect(client.commands, ['unpin a0']);
      expect(_tick('u0'), findsOneWidget, reason: 'with no pin left the merged tick is named after its first prompt');
      expect(_card, findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a tap on another tick moves an open preview there, also without a hover first', (tester) async {
      await _pump(tester);
      await _hover(tester, _tick('u4'));
      await tester.tap(_tick('u10'));
      await tester.pumpAndSettle();
      expect(find.descendant(of: _card, matching: find.text('Prompt number 10')), findsOneWidget);
      expect(find.descendant(of: _card, matching: find.text('Prompt number 4')), findsNothing);
      await _settleHighlight(tester);
    });

    testWidgets('a preview taller than the chat stays inside it and scrolls', (tester) async {
      await _pump(
        tester,
        height: 330,
        rail: {
          'messageCount': 400,
          'marks': [for (var i = 0; i < 100; i++) _mark('u$i', i * 2)],
        },
      );
      await _hover(tester, _tick('u0'));
      final card = tester.getRect(_card);
      final chat = tester.getRect(_list);
      expect(card.top, greaterThanOrEqualTo(chat.top - 0.5));
      expect(card.bottom, lessThanOrEqualTo(chat.bottom + 0.5));
      expect(find.descendant(of: _card, matching: find.byType(Scrollable)), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a paired device in view mode sees pins in the card but no pin button', (tester) async {
      await _pump(tester, mode: RemoteAccessMode.view);
      await _hover(tester, _tick('a5'));
      expect(find.descendant(of: _card, matching: find.text('Answer number 5')), findsOneWidget);
      expect(find.byKey(const ValueKey('pin-rail-pin-a5')), findsNothing);
      expect(find.descendant(of: _card, matching: find.byIcon(FrameIcons.pin.fill)), findsOneWidget);
    });
  });

  group('navigation', () {
    for (final id in ['u1', 'a5']) {
      testWidgets('a click jumps to $id at once and the highlight fits the message', (tester) async {
        await _pump(tester);
        await tester.tap(_tick(id));
        await _frames(tester);
        final surface = id == 'u1'
            ? find
                  .ancestor(
                    of: find.text('Prompt number 1', findRichText: true),
                    matching: find.byWidgetPredicate((w) => w is Container && w.constraints?.maxWidth == 720),
                  )
                  .first
            : find.byKey(ValueKey('assistant_turn_$id'));
        expect(tester.getRect(_highlight(id)), tester.getRect(surface));
        expect(tester.getRect(surface).overlaps(tester.getRect(_list)), isTrue);
        expect(_position(tester).isScrollingNotifier.value, isFalse, reason: 'no animated scroll through the rows');
        await _settleHighlight(tester);
      });
    }

    testWidgets('a click on the preview jumps, a click on its pin button does not', (tester) async {
      await _pump(tester);
      await _hover(tester, _tick('u2'));
      await tester.tap(find.byKey(const ValueKey('pin-rail-card-u2')));
      await _frames(tester);
      expect(_highlight('u2'), findsOneWidget);
      await _settleHighlight(tester);
    });

    testWidgets('a click on a tick for unloaded history loads it, scrolls to the message and highlights it', (
      tester,
    ) async {
      final (_, session) = await _pump(tester, loaded: _turnEntries(10, _turns), older: _turnEntries(0, 10));
      expect(find.text('Prompt number 0', findRichText: true), findsNothing);

      await tester.tap(_tick('u0'));
      await _frames(tester);
      expect(session.loads, 1);
      expect(_highlight('u0'), findsOneWidget);
      final row = tester.getRect(find.text('Prompt number 0', findRichText: true));
      expect(row.top, greaterThanOrEqualTo(0));
      expect(row.bottom, lessThanOrEqualTo(900), reason: 'the message is scrolled into view');

      await _settleHighlight(tester);
      expect(_highlight('u0'), findsNothing, reason: 'the highlight is brief');
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a right click on a tick offers Pin; a drag across the rail jumps nowhere', (tester) async {
      final (client, _) = await _pump(tester);
      await tester.tapAt(tester.getCenter(_tick('u1')), kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Pin message'));
      await tester.pumpAndSettle();
      expect(client.commands, ['pin u1']);
      expect(_highlight('u1'), findsNothing, reason: 'the menu does not jump');

      final drag = await tester.startGesture(tester.getCenter(_tick('u1')));
      await drag.moveBy(const Offset(0, 40));
      await drag.up();
      await _frames(tester);
      expect(find.byWidgetPredicate((w) => '${w.key}'.contains('jump-highlight-')), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('the newest of several quick jumps wins', (tester) async {
      final (_, session) = await _pump(tester, loaded: _turnEntries(10, _turns), older: _turnEntries(0, 10));
      session.hold = Completer<void>();
      await tester.tap(_tick('u0'));
      await tester.pump();
      await tester.tap(_tick('u12'));
      await _frames(tester);
      expect(_highlight('u12'), findsOneWidget);
      session.hold!.complete();
      await _frames(tester, 10);
      expect(_highlight('u0'), findsNothing, reason: 'the older jump gave way');
      expect(_highlight('u12'), findsOneWidget);
      expect(tester.getRect(find.byKey(const ValueKey('entry_row_u12'))).overlaps(tester.getRect(_list)), isTrue);
      await _settleHighlight(tester);
    });

    testWidgets('ticks are in focus order; Enter jumps and the context-menu key pins and unpins', (tester) async {
      final (client, _) = await _pump(tester);
      final node = Focus.of(tester.element(find.descendant(of: _tick('u0'), matching: find.byType(MetaData))));
      node.requestFocus();
      // Focus changes apply in a microtask after the request.
      await tester.pump();
      await tester.pump();
      expect(_card, findsOneWidget, reason: 'a focused tick shows its preview');
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(_focused(tester, _tick('u1')), isTrue, reason: 'Tab moves to the next tick down');

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await _frames(tester, 4);
      expect(_highlight('u1'), findsOneWidget, reason: 'Enter jumps');
      await _settleHighlight(tester);

      await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Pin message'));
      await tester.pumpAndSettle();
      Focus.of(tester.element(find.descendant(of: _tick('a5'), matching: find.byType(MetaData)))).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Unpin message'));
      await tester.pumpAndSettle();
      expect(client.commands, ['pin u1', 'unpin a5']);
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('performance', () {
    testWidgets('hover, previews, highlights and streaming never rebuild the transcript or its rows', (tester) async {
      final (_, session) = await _pump(tester);
      final answer = find.byKey(const ValueKey('entry_row_a18'));
      final row = tester.widget(answer);
      final scrollbar = tester.widget(find.byType(TranscriptScrollbar));
      final rail = tester.widget(find.byType(PinRailOverlay));

      final mouse = await _hover(tester, _tick('u3'));
      await mouse.moveTo(tester.getCenter(_tick('u6')));
      await tester.pump();
      await tester.drag(_list, const Offset(0, 120));
      await tester.pumpAndSettle();
      expect(_visible(tester), isNotEmpty);
      expect(tester.widget(find.byType(TranscriptScrollbar)), same(scrollbar), reason: 'no transcript build');
      expect(tester.widget(answer), same(row));

      session.state = session.state.copyWith(agentStatus: AgentStatus.working, streamingTextBlocks: {0: 'Fragment'});
      await tester.pump();
      expect(tester.widget(answer), same(row), reason: 'completed rows are reused while streaming');
      expect(tester.widget(find.byType(PinRailOverlay)), same(rail), reason: 'the rail is reused while streaming');
    });

    testWidgets('switching sessions drops the preview, the highlights and the old rail', (tester) async {
      await _pump(tester);
      await _hover(tester, _tick('u4'));
      expect(_card, findsOneWidget);
      expect(_visible(tester), contains('u19'));
      _shown.value = _other;
      await _frames(tester);
      expect(_card, findsNothing);
      expect(_tick('a5'), findsNothing);
      expect(_visible(tester).where((id) => !id.startsWith('o') && id.length < 4), isEmpty);
      expect(_visible(tester), contains('ou19'));
    });

    testWidgets('a tall viewport opens a long conversation at the true bottom', (tester) async {
      await _pump(tester, height: 1900);
      expect(_position(tester).extentBefore, greaterThan(0));
      expect(_position(tester).extentAfter, lessThan(1));
      expect(
        tester.getBottomLeft(find.byKey(const ValueKey('entry_row_a19'))).dy,
        closeTo(tester.getBottomLeft(_list).dy - 28, 1),
      );
      await tester.pumpWidget(const SizedBox());
    });
  });
}
