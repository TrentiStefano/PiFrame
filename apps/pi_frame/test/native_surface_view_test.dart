// The window of another process is drawn above Flutter (#324): it is shown only where nothing of the app's would
// be, which the view reads off the app's own pixels.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame/data/surfaces/native_surface_view.dart';
import 'package:pi_frame/data/surfaces/surface_scene.dart';
import 'package:pi_frame/domain/session/native_surface_port.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

class _Port implements NativeSurfacePort {
  final calls = <String>[];
  final _events = StreamController<NativeSurfaceEvent>.broadcast(sync: true);

  String get last =>
      calls.isEmpty ? 'hide' : calls.lastWhere((call) => !call.startsWith('focus'), orElse: () => 'hide');

  void say(NativeSurfaceEvent event) => _events.add(event);

  @override
  Stream<NativeSurfaceEvent> get events => _events.stream;

  @override
  void place({required int x, required int y, required int width, required int height, required double scale}) =>
      calls.add('place $x $y $width $height $scale');

  @override
  void hide() => calls.add('hide');

  @override
  void focus({required bool backwards}) => calls.add('focus ${backwards ? 'previous' : 'next'}');

  Uint8List? picture;

  @override
  Future<Uint8List?> snapshot() async => picture;
}

/// A transparent pixel.
final _picture = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
);

/// Lets the view compare pixels, which the engine does outside the test's fake time.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
    await tester.pump(const Duration(milliseconds: 60));
  }
}

void main() {
  late _Port port;
  final scroll = ScrollController();

  Future<void> show(
    WidgetTester tester, {
    double ratio = 1,
    ValueNotifier<ThemeMode>? mode,
    Uint8List? picture,
    double top = 100,
  }) async {
    port = _Port()..picture = picture;
    tester.view.devicePixelRatio = ratio;
    tester.view.physicalSize = Size(800 * ratio, 600 * ratio);
    addTearDown(tester.view.reset);
    final themes = mode ?? ValueNotifier(ThemeMode.light);
    await tester.pumpWidget(
      ValueListenableBuilder<ThemeMode>(
        valueListenable: themes,
        builder: (context, themeMode, _) => MaterialApp(
          themeMode: themeMode,
          theme: ThemeData(extensions: const [FrameTokens.light]),
          darkTheme: ThemeData.dark().copyWith(extensions: const [FrameTokens.dark]),
          builder: (context, child) => SurfaceScene(key: surfaceSceneKey, child: child),
          home: Scaffold(
            body: ListView(
              controller: scroll,
              children: [
                SizedBox(height: top),
                Align(
                  alignment: Alignment.topLeft,
                  child: SizedBox(
                    width: 400,
                    height: 300,
                    child: NativeSurfaceView(port: port, label: 'Orbit'),
                  ),
                ),
                TextButton(onPressed: () {}, child: const Text('after')),
                const SizedBox(height: 900),
              ],
            ),
          ),
        ),
      ),
    );
    await _settle(tester);
  }

  for (final ratio in [1.0, 1.25, 1.5, 2.0]) {
    testWidgets('the window takes the view\'s physical pixels at ${(ratio * 100).round()}% scaling', (tester) async {
      await show(tester, ratio: ratio);
      expect(port.last, 'place 0 ${(100 * ratio).round()} ${(400 * ratio).round()} ${(300 * ratio).round()} $ratio');
    });
  }

  testWidgets('it hides under a dialog and comes back when the dialog closes', (tester) async {
    await show(tester);
    final context = tester.element(find.byType(ListView));
    unawaited(
      showDialog<void>(
        context: context,
        builder: (_) => const AlertDialog(title: Text('Confirm')),
      ),
    );
    await _settle(tester);
    expect(port.last, 'hide');
    Navigator.of(context).pop();
    await _settle(tester);
    expect(port.last, startsWith('place'));
  });

  testWidgets('anything painted over a corner hides it, also what takes no pointer', (tester) async {
    await show(tester);
    final overlay = Overlay.of(tester.element(find.byType(ListView)), rootOverlay: true);
    final tooltip = OverlayEntry(
      builder: (_) => const Positioned(
        left: 390,
        top: 90,
        child: IgnorePointer(
          child: ColoredBox(color: Color(0xff202020), child: SizedBox(width: 60, height: 20)),
        ),
      ),
    );
    overlay.insert(tooltip);
    await _settle(tester);
    expect(port.last, 'hide');
    tooltip
      ..remove()
      ..dispose();
    await _settle(tester);
    expect(port.last, startsWith('place'));
  });

  testWidgets('it hides while it moves and while an edge clips it', (tester) async {
    await show(tester);
    scroll.jumpTo(40);
    await tester.pump();
    expect(port.last, 'hide');
    await _settle(tester);
    expect(port.last, 'place 0 60 400 300 1.0');
    scroll.jumpTo(150);
    await _settle(tester);
    expect(port.last, 'hide');
  });

  testWidgets('a still image in the old theme is not kept when the theme changes', (tester) async {
    final brightness = ValueNotifier(ThemeMode.light);
    addTearDown(brightness.dispose);
    await show(tester, mode: brightness);
    port.picture = _picture;
    scroll.jumpTo(150);
    await _settle(tester);
    expect(find.byType(Image), findsOneWidget);
    port.picture = null;
    brightness.value = ThemeMode.dark;
    await tester.pumpAndSettle();
    expect(find.byType(Image), findsNothing);
  });

  testWidgets('a still image is there before the window first hides', (tester) async {
    await show(tester, picture: _picture);
    expect(port.last, startsWith('place 0 100 '));
    expect(find.byType(Image), findsOneWidget);
  });

  testWidgets('a view never wholly visible shows a still image, drawn out of sight at its real size', (tester) async {
    await show(tester, picture: _picture, top: 450, ratio: 1.5);
    expect(find.byType(Image), findsOneWidget);
    expect(port.calls, ['place -32000 -32000 600 450 1.5']);
  });

  testWidgets('a plain panel in either color of the pattern hides it', (tester) async {
    await show(tester);
    final base = FrameTokens.light.surface;
    final step = base.withValues(red: base.r - 10 / 255, green: base.g - 10 / 255, blue: base.b - 10 / 255);
    final overlay = Overlay.of(tester.element(find.byType(ListView)), rootOverlay: true);
    for (final color in [base, step, Color.lerp(base, step, 0.5)!]) {
      expect(port.last, startsWith('place'));
      final panel = OverlayEntry(
        builder: (_) => Positioned(
          left: 100,
          top: 200,
          child: IgnorePointer(
            child: ColoredBox(color: color, child: const SizedBox(width: 40, height: 40)),
          ),
        ),
      );
      overlay.insert(panel);
      await _settle(tester);
      expect(port.last, 'hide', reason: '$color');
      panel
        ..remove()
        ..dispose();
      await _settle(tester);
    }
  });

  testWidgets('it is named to assistive technology, and Tab goes into it and out again', (tester) async {
    final handle = tester.ensureSemantics();
    await show(tester);
    expect(find.bySemanticsLabel('Orbit'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(port.calls.last, 'focus next');
    final inside = FocusManager.instance.primaryFocus;
    port.say(const NativeSurfaceFocusLeft(null));
    await tester.pump();
    expect(FocusManager.instance.primaryFocus, inside);
    port.say(const NativeSurfaceFocusLeft(false));
    await tester.pump();
    expect(FocusManager.instance.primaryFocus, isNot(inside));
    handle.dispose();
  });

  testWidgets('a wheel its page had no use for scrolls the chat', (tester) async {
    await show(tester);
    port.say(const NativeSurfaceWheel(30));
    await tester.pump();
    expect(scroll.offset, 30);
  });
}
