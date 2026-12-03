import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame/ui/frame_icon_action.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

Widget _host(Widget child) {
  return MaterialApp(
    theme: ThemeData(extensions: const [FrameTokens.dark]),
    home: Scaffold(body: Center(child: child)),
  );
}

void main() {
  testWidgets('target is 28 x 28 and the glyph is 16 px', (tester) async {
    await tester.pumpWidget(
      _host(
        FrameIconAction(
          key: const ValueKey('refresh'),
          icon: FrameIcons.refresh,
          tooltip: 'Aggiorna',
          onPressed: () {},
        ),
      ),
    );

    final target = tester.getSize(
      find.descendant(of: find.byKey(const ValueKey('refresh')), matching: find.byType(IconButton)),
    );
    expect(target.width, FrameSize.hitMin);
    expect(target.height, FrameSize.hitMin);
    expect(target.width >= 28 && target.height >= 28, isTrue);

    final glyph = tester.widget<Icon>(find.byType(Icon));
    expect(glyph.size, FrameSize.icon);
    expect(glyph.size, 16);
  });

  testWidgets('semantic label equals the tooltip, with shortcut appended', (tester) async {
    await tester.pumpWidget(
      _host(FrameIconAction(icon: FrameIcons.refresh, tooltip: 'Aggiorna', shortcut: 'Ctrl+R', onPressed: () {})),
    );

    expect(find.byTooltip('Aggiorna (Ctrl+R)'), findsOneWidget);
    expect(find.bySemanticsLabel('Aggiorna (Ctrl+R)'), findsOneWidget);
  });

  testWidgets('tooltip without shortcut is the plain label', (tester) async {
    await tester.pumpWidget(_host(FrameIconAction(icon: FrameIcons.close, tooltip: 'Chiudi', onPressed: () {})));

    expect(find.byTooltip('Chiudi'), findsOneWidget);
    expect(find.bySemanticsLabel('Chiudi'), findsOneWidget);
  });

  testWidgets('tap fires onPressed; Enter fires it from the keyboard', (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      _host(FrameIconAction(icon: FrameIcons.refresh, tooltip: 'Aggiorna', onPressed: () => taps++)),
    );

    await tester.tap(find.byType(IconButton));
    expect(taps, 1);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(taps, 2);
  });

  testWidgets('disabled when onPressed is null and selected uses the accent', (tester) async {
    final tokens = FrameTokens.dark;
    await tester.pumpWidget(
      _host(const FrameIconAction(icon: FrameIcons.refresh, tooltip: 'Aggiorna', onPressed: null)),
    );
    expect(tester.widget<IconButton>(find.byType(IconButton)).onPressed, isNull);
    expect(tester.widget<Icon>(find.byType(Icon)).color, tokens.textMuted);

    await tester.pumpWidget(
      _host(FrameIconAction(icon: FrameIcons.refresh, tooltip: 'Aggiorna', selected: true, onPressed: () {})),
    );
    expect(tester.widget<Icon>(find.byType(Icon)).color, tokens.accent);
  });

  group('FrameIcon weight', () {
    IconData glyph(WidgetTester tester) => tester.widget<Icon>(find.byType(Icon)).icon!;

    testWidgets('light glyph at rest, fill glyph when selected', (tester) async {
      await tester.pumpWidget(_host(FrameIconAction(icon: FrameIcons.close, tooltip: 'Chiudi', onPressed: () {})));
      expect(glyph(tester), FrameIcons.close.regular);

      await tester.pumpWidget(
        _host(FrameIconAction(icon: FrameIcons.close, tooltip: 'Chiudi', selected: true, onPressed: () {})),
      );
      expect(glyph(tester), FrameIcons.close.fill);
    });

    testWidgets('selected and disabled keeps the fill glyph', (tester) async {
      await tester.pumpWidget(
        _host(const FrameIconAction(icon: FrameIcons.close, tooltip: 'Chiudi', selected: true, onPressed: null)),
      );
      expect(glyph(tester), FrameIcons.close.fill);
    });

    testWidgets('disabled and not selected keeps the light glyph', (tester) async {
      await tester.pumpWidget(_host(const FrameIconAction(icon: FrameIcons.close, tooltip: 'Chiudi', onPressed: null)));
      expect(glyph(tester), FrameIcons.close.regular);
    });
  });

  // #167: the hover tint was surfaceElevated, the same colour as the
  // workspace pane header, so hovering a header button showed nothing.
  testWidgets('the hover tint shows on the pane header and on the pane', (tester) async {
    await tester.pumpWidget(_host(FrameIconAction(icon: FrameIcons.refresh, tooltip: 'Aggiorna', onPressed: () {})));

    const tokens = FrameTokens.dark;
    final button = tester.widget<IconButton>(find.byType(IconButton));
    final hover = button.style?.overlayColor?.resolve({WidgetState.hovered}) ?? button.hoverColor;
    expect(hover, isNotNull);
    for (final background in [tokens.surfaceElevated, tokens.surface]) {
      expect(Color.alphaBlend(hover!, background), isNot(background));
    }
  });
}
