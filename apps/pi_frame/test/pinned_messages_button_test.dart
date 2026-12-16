// Below 900 px the single-pane layout has no pin rail. When the current branch has a pinned message, a pin button
// in the chat pane header opens an anchored menu of the pinned messages in transcript order, and choosing one jumps
// to it, loading older history if needed, with the rail's highlight (#250).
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
import 'package:pi_frame/features/transcript/transcript_view.dart';
import 'package:pi_frame_protocol/pi_frame_protocol.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

const _sid = 'narrow';
const _turns = 20;

/// The iPhone sizes the single-pane layout must fit (#250).
const _phones = [Size(390, 844), Size(402, 874), Size(440, 956)];

List<SessionEntry> _turnEntries(int from, int to) => [
  for (var i = from; i < to; i++) ...[
    SessionEntry(id: 'u$i', role: 'user', text: 'Prompt number $i', timestamp: 1000 + i * 10),
    SessionEntry(id: 'a$i', role: 'assistant', text: 'Answer number $i', timestamp: 1005 + i * 10),
  ],
];

Map<String, dynamic> _mark(String id, {bool pinned = false}) {
  final turn = int.parse(id.substring(1));
  final user = id.startsWith('u');
  return {
    'entryId': id,
    'role': user ? 'user' : 'assistant',
    'position': turn * 2 + (user ? 0 : 1),
    'excerpt': user ? 'Prompt number $turn' : 'Answer number $turn',
    'timestamp': 1000 + turn * 10,
    'pinned': pinned,
  };
}

/// A rail with every prompt, and [pinned] pinned; the pinned answers come first, out of transcript order.
Map<String, dynamic> _rail({Set<String> pinned = const {}}) => {
  'messageCount': _turns * 2,
  'marks': [
    for (final id in pinned)
      if (id.startsWith('a')) _mark(id, pinned: true),
    for (var i = 0; i < _turns; i++) _mark('u$i', pinned: pinned.contains('u$i')),
  ],
};

class _RailClient extends PcpClient {
  _RailClient(this.rail) : super(port: 1, token: 'test');

  final Map<String, dynamic> rail;

  @override
  Stream<PcpEvent> events(String sessionId) => const Stream.empty();

  @override
  Stream<PcpSnapshot> snapshots(String sessionId) => const Stream.empty();

  @override
  Future<Map<String, dynamic>> getPins(String sessionId) async => {'data': rail};
}

/// A session whose older history arrives in one page when asked for.
class _PagedSession extends SessionStateNotifier {
  _PagedSession(this.older) : super(_sid, null);

  final List<SessionEntry> older;
  int loads = 0;

  @override
  Future<int> loadOlderHistory({int limit = 20}) async {
    loads++;
    state = state.copyWith(entries: [...older, ...state.entries], hasMoreHistory: false);
    return older.length;
  }
}

Future<_PagedSession> _pump(
  WidgetTester tester, {
  required Map<String, dynamic> rail,
  Size size = const Size(390, 844),
  List<SessionEntry>? loaded,
  List<SessionEntry> older = const [],
  double textScale = 1,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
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
        pinRailFamily(_sid).overrideWith((ref) => PinRailNotifier(_sid, _RailClient(rail))),
        stepGroupingSettingsProvider.overrideWith(
          (ref) => StepGroupingSettingsNotifier()..setMode(StepGroupingMode.always),
        ),
      ],
      child: MaterialApp(
        theme: ThemeData.dark().copyWith(extensions: const [FrameTokens.dark]),
        home: MediaQuery(
          data: MediaQueryData(size: size, disableAnimations: true, textScaler: TextScaler.linear(textScale)),
          child: const Scaffold(body: TranscriptView(sessionId: _sid)),
        ),
      ),
    ),
  );
  for (var i = 0; i < 4; i++) {
    await tester.pump();
  }
  return session;
}

final _button = find.byKey(const ValueKey('pinned-messages-button'));
Finder _item(String id) => find.byKey(ValueKey('pinned-messages-item-$id'));
Finder _highlight(String id) => find.byKey(ValueKey('jump-highlight-$id'));

void main() {
  testWidgets('at 390 px there is no rail, and the header button appears only with a pin on the branch', (
    tester,
  ) async {
    await _pump(tester, rail: _rail());
    expect(find.byKey(const ValueKey('pin-rail-tick-u0')), findsNothing, reason: 'no rail in the single-pane layout');
    expect(_button, findsNothing, reason: 'prompts alone are not pins');
    await tester.pumpWidget(const SizedBox());

    await _pump(tester, rail: _rail(pinned: {'a5'}));
    expect(find.byKey(const ValueKey('pin-rail-tick-a5')), findsNothing);
    expect(_button, findsOneWidget);
    expect(find.descendant(of: _button, matching: find.byType(IconButton)), findsOneWidget);
    expect(find.bySemanticsLabel('Pinned messages (1)'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('from 900 px the rail lists the pins and the header has no button', (tester) async {
    await _pump(
      tester,
      rail: _rail(pinned: {'a5'}),
      size: const Size(1200, 900),
    );
    expect(find.byKey(const ValueKey('pin-rail-tick-a5')), findsOneWidget);
    expect(_button, findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the menu lists the pinned messages in transcript order with role, excerpt and time', (tester) async {
    await _pump(tester, rail: _rail(pinned: {'a5', 'u2', 'a12'}));
    await tester.tap(_button);
    await tester.pumpAndSettle();

    final tops = [
      for (final id in ['u2', 'a5', 'a12']) tester.getTopLeft(_item(id)).dy,
    ];
    expect(tops, orderedEquals([...tops]..sort()), reason: 'transcript order, not the order the daemon sent');
    expect(_item('u3'), findsNothing, reason: 'an unpinned prompt is not listed');
    for (final (id, role, excerpt) in [('u2', 'You', 'Prompt number 2'), ('a5', 'Assistant', 'Answer number 5')]) {
      expect(
        find.descendant(of: _item(id), matching: find.text(role)),
        findsOneWidget,
        reason: id,
      );
      expect(
        find.descendant(of: _item(id), matching: find.text(excerpt)),
        findsOneWidget,
        reason: id,
      );
    }
    expect(
      find.descendant(of: _item('a5'), matching: find.textContaining(RegExp(r'\d:\d\d'))),
      findsOneWidget,
      reason: 'the time',
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('choosing a pin loads older history, jumps to it and highlights it', (tester) async {
    final session = await _pump(
      tester,
      rail: _rail(pinned: {'u1'}),
      loaded: _turnEntries(10, _turns),
      older: _turnEntries(0, 10),
    );
    await tester.tap(_button);
    await tester.pumpAndSettle();
    await tester.tap(_item('u1'));
    for (var i = 0; i < 6; i++) {
      await tester.pump();
    }
    expect(session.loads, 1);
    expect(_highlight('u1'), findsOneWidget);
    final row = tester.getRect(_highlight('u1'));
    expect(row.top, greaterThanOrEqualTo(0));
    expect(row.bottom, lessThanOrEqualTo(844), reason: 'the message is scrolled into view');

    await tester.pump(FrameMotionTokens.jumpHighlight);
    await tester.pump();
    expect(_highlight('u1'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  // Larger text stands in for wider fonts too: CI's Linux test font overflowed a row that fit on Windows.
  for (final size in _phones) {
    testWidgets('the button and the menu fit at ${size.width.toInt()}×${size.height.toInt()}, also with 1.5× text', (
      tester,
    ) async {
      final pinned = {for (var i = 0; i < 8; i++) 'a$i'};
      await _pump(
        tester,
        rail: _rail(pinned: pinned),
        size: size,
        textScale: 1.5,
      );
      final header = tester.getRect(_button);
      expect(header.left, greaterThanOrEqualTo(0));
      expect(header.right, lessThanOrEqualTo(size.width));

      await tester.tap(_button);
      await tester.pumpAndSettle();
      for (final id in pinned) {
        final rect = tester.getRect(_item(id));
        expect(rect.left, greaterThanOrEqualTo(0), reason: id);
        expect(rect.right, lessThanOrEqualTo(size.width), reason: id);
      }
      expect(tester.takeException(), isNull, reason: 'no overflow');
      await tester.pumpWidget(const SizedBox());
    });
  }
}
