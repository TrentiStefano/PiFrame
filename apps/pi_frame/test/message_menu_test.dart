// A user prompt and a final answer have a menu, on secondary click and on a long press on a touch screen (which also
// selects a word): Copy (with a selection), Copy message, and Pin message or Unpin message. Other transcript items keep the plain text-selection
// menu, and a message still waiting for its session-file id offers no pin (#248).
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/gestures.dart' show kSecondaryButton;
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
import 'package:pi_frame/features/transcript/transcript_view.dart';
import 'package:pi_frame_protocol/pi_frame_protocol.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

const _sid = 'pins';
const _prompt = 'Why is the build red?';
const _between = 'Checking the test output now.';
const _answer = 'One acceptance test is failing.';

/// A daemon that keeps the pins of [_sid] in memory.
class _PinsClient extends PcpClient {
  _PinsClient() : super(port: 1, token: 'test');

  final pinned = <String>{};
  final commands = <String>[];

  @override
  Stream<PcpEvent> events(String sessionId) => const Stream.empty();

  @override
  Stream<PcpSnapshot> snapshots(String sessionId) => const Stream.empty();

  Map<String, dynamic> _rail() => {
    'data': {
      'messageCount': 3,
      'marks': [
        for (final id in pinned) {'entryId': id, 'role': 'user', 'position': 0, 'excerpt': '', 'pinned': true},
      ],
    },
  };

  @override
  Future<Map<String, dynamic>> getPins(String sessionId) async => _rail();

  @override
  Future<Map<String, dynamic>> setMessagePinned(String sessionId, String entryId, {required bool pinned}) async {
    commands.add('${pinned ? 'pin' : 'unpin'} $entryId');
    pinned ? this.pinned.add(entryId) : this.pinned.remove(entryId);
    return _rail();
  }
}

const _tool = ToolExecutionState(
  toolCallId: 't1',
  toolName: 'bash',
  args: {'command': 'pnpm test'},
  output: 'ok',
  isRunning: false,
  startedAt: 1500,
  durationMs: 20,
);

List<SessionEntry> _settledTurn({String promptId = 'u1'}) => [
  SessionEntry(id: promptId, role: 'user', text: _prompt, timestamp: 1000),
  const SessionEntry(
    id: 'a0',
    role: 'assistant',
    text: _between,
    timestamp: 1500,
    metadata: {toolsBeforeTextKey: 0},
    toolCalls: [_tool],
  ),
  const SessionEntry(id: 'a1', role: 'assistant', text: _answer, timestamp: 2000),
];

Future<_PinsClient> _pump(
  WidgetTester tester, {
  List<SessionEntry>? entries,
  AgentStatus status = AgentStatus.settled,
  RemoteAccessMode mode = RemoteAccessMode.local,
}) async {
  tester.view.physicalSize = const Size(1200, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final client = _PinsClient();
  final notifier = SessionStateNotifier(_sid, null)
    ..state = SessionState(sessionId: _sid, cwd: '/repo', agentStatus: status, entries: entries ?? _settledTurn());
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        daemonEndpointProvider.overrideWith((ref) async => null),
        sessionStateFamily(_sid).overrideWith((ref) => notifier),
        pinRailFamily(_sid).overrideWith((ref) => PinRailNotifier(_sid, client)),
        remoteModeProvider.overrideWith((ref) => RemoteModeNotifier(null)..state = mode),
        stepGroupingSettingsProvider.overrideWith(
          (ref) => StepGroupingSettingsNotifier()..setMode(StepGroupingMode.always),
        ),
      ],
      child: MaterialApp(
        theme: ThemeData.dark().copyWith(extensions: const [FrameTokens.dark]),
        home: const MediaQuery(
          data: MediaQueryData(size: Size(1200, 900), disableAnimations: true),
          child: Scaffold(body: TranscriptView(sessionId: _sid)),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
  return client;
}

Finder _text(String text) => find.text(text, findRichText: true);

Future<void> _rightClick(WidgetTester tester, Finder target) async {
  await tester.tap(target, buttons: kSecondaryButton, kind: PointerDeviceKind.mouse);
  await tester.pump();
}

Future<void> _closeMenu(WidgetTester tester) async {
  ContextMenuController.removeAny();
  await tester.pump();
}

void main() {
  testWidgets('a right-click opens the menu on a prompt and on a final answer', (tester) async {
    await _pump(tester);
    for (final message in [_prompt, _answer]) {
      await _rightClick(tester, _text(message));
      expect(find.text('Copy message'), findsOneWidget, reason: message);
      expect(find.text('Pin message'), findsOneWidget, reason: message);
      await _closeMenu(tester);
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('text between steps keeps the plain text-selection menu', (tester) async {
    await _pump(tester);
    await _rightClick(tester, _text(_between));
    expect(find.text('Pin message'), findsNothing);
    expect(find.text('Copy message'), findsNothing);
    await _closeMenu(tester);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a long press on a touch screen selects a word and opens the menu', (tester) async {
    await _pump(tester);
    for (final message in [_prompt, _answer]) {
      await tester.longPress(_text(message));
      await tester.pump();
      expect(find.text('Pin message'), findsOneWidget, reason: message);
      expect(find.text('Copy'), findsOneWidget, reason: 'the long press selected a word: $message');
      await _closeMenu(tester);
    }
    await tester.longPress(_text(_between));
    await tester.pump();
    expect(find.text('Pin message'), findsNothing);
    await _closeMenu(tester);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Pin sends the command and shows the marker; Unpin removes it', (tester) async {
    final client = await _pump(tester);
    expect(find.byKey(const ValueKey('pin-marker-u1')), findsNothing);

    await _rightClick(tester, _text(_prompt));
    await tester.tap(find.text('Pin message'));
    await tester.pump();
    await tester.pump();
    expect(client.commands, ['pin u1']);
    expect(find.byKey(const ValueKey('pin-marker-u1')), findsOneWidget);
    expect(find.text('Pin message'), findsNothing, reason: 'the menu closes');

    await _rightClick(tester, _text(_prompt));
    expect(find.text('Pin message'), findsNothing);
    await tester.tap(find.text('Unpin message'));
    await tester.pump();
    await tester.pump();
    expect(client.commands, ['pin u1', 'unpin u1']);
    expect(find.byKey(const ValueKey('pin-marker-u1')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a pinned final answer shows the marker in its meta line', (tester) async {
    final client = await _pump(tester);
    await _rightClick(tester, _text(_answer));
    await tester.tap(find.text('Pin message'));
    await tester.pump();
    await tester.pump();
    expect(client.commands, ['pin a1']);
    expect(find.byKey(const ValueKey('pin-marker-a1')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Copy appears only with a selection, and Copy message copies the whole message', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map<Object?, Object?>)['text'] as String?;
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await _pump(tester);

    await _rightClick(tester, _text(_prompt));
    expect(find.text('Copy'), findsNothing, reason: 'nothing is selected');
    await tester.tap(find.text('Copy message'));
    await tester.pump();
    expect(copied, _prompt);
    await tester.pump(const Duration(seconds: 2));

    // The right-click focused the prompt's selection area: select all of it, then right-click on the selection.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.control);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.control);
    await tester.pump();
    await _rightClick(tester, _text(_prompt));
    expect(find.text('Copy'), findsOneWidget);
    expect(find.text('Copy message'), findsOneWidget);
    await _closeMenu(tester);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a message still waiting for its session-file id offers no pin', (tester) async {
    await _pump(
      tester,
      status: AgentStatus.working,
      entries: const [SessionEntry(id: 'usr_1700000000000', role: 'user', text: _prompt, timestamp: 1000)],
    );
    await _rightClick(tester, _text(_prompt));
    expect(find.text('Copy message'), findsOneWidget);
    expect(find.text('Pin message'), findsNothing);
    await _closeMenu(tester);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a paired device in view mode is offered no pin', (tester) async {
    await _pump(tester, mode: RemoteAccessMode.view);
    await _rightClick(tester, _text(_prompt));
    expect(find.text('Copy message'), findsOneWidget);
    expect(find.text('Pin message'), findsNothing);
    await _closeMenu(tester);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a refused pin on a view-mode device says control mode is needed', (tester) async {
    final client = _RefusingClient();
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final notifier = SessionStateNotifier(_sid, null)
      ..state = SessionState(sessionId: _sid, cwd: '/repo', agentStatus: AgentStatus.settled, entries: _settledTurn());
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          daemonEndpointProvider.overrideWith((ref) async => null),
          sessionStateFamily(_sid).overrideWith((ref) => notifier),
          pinRailFamily(_sid).overrideWith((ref) => PinRailNotifier(_sid, client)),
        ],
        child: MaterialApp(
          theme: ThemeData.dark().copyWith(extensions: const [FrameTokens.dark]),
          home: const Scaffold(body: TranscriptView(sessionId: _sid)),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    await _rightClick(tester, _text(_prompt));
    await tester.tap(find.text('Pin message'));
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('control mode'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpWidget(const SizedBox());
  });
}

class _RefusingClient extends _PinsClient {
  @override
  Future<Map<String, dynamic>> setMessagePinned(String sessionId, String entryId, {required bool pinned}) =>
      Future.error(PcpException('Pin needs control mode', code: 'REMOTE_FORBIDDEN'));
}
