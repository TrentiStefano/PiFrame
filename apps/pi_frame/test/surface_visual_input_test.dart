// Input of a canvas visual where its renderer takes none of its own (#327): PiFrame captures it, sends small bounded
// messages, keeps Esc and Tab, and leaves the wheel and touch scrolling to the chat.
import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame/data/surfaces/visual_sandbox.dart';
import 'package:pi_frame/data/surfaces/visual_sandbox_registry.dart';
import 'package:pi_frame/domain/session/session_state.dart';
import 'package:pi_frame/features/transcript/native_surface.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import 'support/fake_visual_sandbox.dart';

final _call = ToolExecutionState(
  toolCallId: 'call',
  toolName: 'ui_visualize',
  output: 'Dots',
  surfaceRevision: 1,
  args: {
    'schemaVersion': 1,
    'title': 'Dots',
    'alternative': 'Dots that can be dragged.',
    'visual': {'surfaceId': 'dots', 'kind': 'canvas', 'source': 'x', 'data': <String, dynamic>{}},
  },
);

void main() {
  late FakeVisualSandbox backend;
  late ScrollController scroll;
  final renderer = find.text('fake renderer');

  Future<FakeVisualChannel> show(WidgetTester tester, {bool wheel = false}) async {
    backend = _Relayed();
    scroll = ScrollController();
    addTearDown(scroll.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          visualPlatformProvider.overrideWithValue(VisualPlatform.web),
          verifiedVisualBackendsProvider.overrideWithValue({VisualPlatform.web: backend}),
          visualExecutionAllowedProvider.overrideWithValue(true),
        ],
        child: MaterialApp(
          theme: ThemeData(extensions: [FrameTokens.dark]),
          home: Scaffold(
            body: SingleChildScrollView(
              controller: scroll,
              child: Column(children: [NativeSurface.fromTool(_call, 's')!, const SizedBox(height: 2000)]),
            ),
          ),
        ),
      ),
    );
    for (var i = 0; i < 4; i++) {
      await tester.pump();
    }
    final channel = backend.channels.single;
    channel.say(wheel ? '{"type":"ready","wheel":true}' : '{"type":"ready"}');
    await tester.pump();
    channel.sent.clear();
    return channel;
  }

  List<Map<String, dynamic>> heard(FakeVisualChannel channel) => [
    for (final line in channel.sent) jsonDecode(line) as Map<String, dynamic>,
  ];

  testWidgets('a canvas that has the keys shows the focus ring until Esc', (tester) async {
    await show(tester);
    Border? ring() {
      final box = tester.widget<DecoratedBox>(find.ancestor(of: renderer, matching: find.byType(DecoratedBox)).first);
      return (box.decoration as BoxDecoration).border as Border?;
    }

    expect(ring(), isNull);
    await tester.tap(renderer);
    await tester.pump();
    expect((ring()?.top.color, ring()?.top.width), (FrameTokens.dark.focusRing, 2));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(ring(), isNull);
  });

  testWidgets('a visual hears nothing of a finger that was lifted', (tester) async {
    final channel = await show(tester);
    final at = tester.getTopLeft(renderer) + const Offset(10, 20);
    await tester.tapAt(at);
    // On the web Flutter reports a hover where the finger was.
    tester.binding.handlePointerEvent(PointerHoverEvent(position: at));
    await tester.pump();
    expect(heard(channel).map((message) => message['phase']), ['down', 'up']);

    // A mouse still hovers.
    tester.binding.handlePointerEvent(PointerHoverEvent(position: at, kind: PointerDeviceKind.mouse));
    await tester.pump();
    expect(heard(channel).last['phase'], 'move');
  });

  testWidgets('a drag is down, one move a frame and up, inside the canvas', (tester) async {
    final channel = await show(tester);
    final corner = tester.getTopLeft(renderer);
    final gesture = await tester.startGesture(corner + const Offset(10, 20), kind: PointerDeviceKind.mouse);
    await gesture.moveTo(corner + const Offset(30, 40));
    await gesture.moveTo(corner + const Offset(50, 60));
    await tester.pump();
    await gesture.moveTo(corner + const Offset(-500, -500));
    await gesture.up();
    await tester.pump();
    expect(heard(channel).map((m) => '${m['phase']}:${m['x']},${m['y']}'), [
      'down:10,20',
      'move:50,60',
      'move:0,0',
      'up:0,0',
    ]);
    expect(heard(channel).first.keys, ['type', 'phase', 'x', 'y', 'button', 'buttons']);
  });

  testWidgets('keys reach a focused canvas only, and Esc and Tab stay PiFrame\'s', (tester) async {
    final channel = await show(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    expect(channel.sent, isEmpty);
    await tester.tapAt(tester.getTopLeft(renderer) + const Offset(5, 5), kind: PointerDeviceKind.mouse);
    await tester.pump();
    channel.sent.clear();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    expect(heard(channel).map((m) => '${m['phase']}:${m['key']}'), [
      'down:a',
      'up:a',
      'down:ArrowLeft',
      'up:ArrowLeft',
    ]);
    channel.sent.clear();
    final canvas = FocusManager.instance.primaryFocus;
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus, isNot(canvas));
    await tester.tapAt(tester.getTopLeft(renderer) + const Offset(5, 5), kind: PointerDeviceKind.mouse);
    await tester.pump();
    channel.sent.clear();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus, isNot(canvas));
    expect(heard(channel).where((m) => m['type'] == 'key'), isEmpty);
  });

  Future<void> wheelOver(WidgetTester tester) async {
    final pointer = TestPointer(1, PointerDeviceKind.mouse);
    pointer.hover(tester.getTopLeft(renderer) + const Offset(20, 20));
    await tester.sendEventToBinding(pointer.scroll(const Offset(0, 100)));
    await tester.pump();
  }

  testWidgets('the wheel scrolls the chat over a visual that did not ask for it', (tester) async {
    final channel = await show(tester);
    await tester.tapAt(tester.getTopLeft(renderer) + const Offset(5, 5), kind: PointerDeviceKind.mouse);
    channel.sent.clear();
    await wheelOver(tester);
    expect(scroll.offset, 100);
    expect(heard(channel).where((m) => m['type'] == 'wheel'), isEmpty);
  });

  testWidgets('a visual that asked gets the wheel only while it has the focus', (tester) async {
    final channel = await show(tester, wheel: true);
    await wheelOver(tester);
    expect(scroll.offset, 100);
    scroll.jumpTo(0);
    await tester.pump();
    await tester.tapAt(tester.getTopLeft(renderer) + const Offset(5, 5), kind: PointerDeviceKind.mouse);
    await tester.pump();
    channel.sent.clear();
    await wheelOver(tester);
    expect(scroll.offset, 0);
    expect(heard(channel).last, {'type': 'wheel', 'x': 20, 'y': 20, 'deltaX': 0, 'deltaY': 100});
  });

  testWidgets('a touch drag scrolls the chat, and the visual hears it was cancelled', (tester) async {
    final channel = await show(tester);
    await tester.dragFrom(tester.getTopLeft(renderer) + const Offset(50, 200), const Offset(0, -150));
    await tester.pumpAndSettle();
    expect(scroll.offset, greaterThan(0));
    expect(heard(channel).where((m) => m['type'] == 'pointer').map((m) => m['phase']).toList().last, 'cancel');
  });
}

class _Relayed extends FakeVisualSandbox {
  @override
  Future<VisualSandboxChannel> start(VisualStart start) async {
    final channel = _RelayedChannel(start);
    channels.add(channel);
    return channel;
  }
}

class _RelayedChannel extends FakeVisualChannel implements InputFromPiFrame {
  _RelayedChannel(super.start);
}
