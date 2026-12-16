import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame/features/transcript/rich_content.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

/// #280: a clickable file path and inline code carry their own background.
/// Painted with the glyphs, that background covered the selection highlight,
/// which the paragraph paints first, so selected paths looked unselected.
void main() {
  // Widget tests draw glyphs as solid boxes, so only the spaces inside a span
  // can show what is painted beneath the text.
  const message = 'See [the main file](lib/main.dart), run `melos run build` and so on.';

  testWidgets('selecting a message highlights its clickable file path and inline code', (tester) async {
    tester.view.physicalSize = const Size(1600, 300);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final boundary = GlobalKey();
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: ThemeData.dark().copyWith(extensions: const [FrameTokens.dark]),
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: RepaintBoundary(
                key: boundary,
                child: const SizedBox(width: 1500, child: RichContent(text: message)),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final paragraph = tester.renderObject<RenderParagraph>(
      find.byWidgetPredicate((widget) => widget is RichText && widget.text.toPlainText().contains('melos run build')),
    );
    final origin = tester.getTopLeft(find.byKey(boundary));
    Rect spanRect(String text) {
      final start = paragraph.text.toPlainText().indexOf(text);
      final box = paragraph.getBoxesForSelection(TextSelection(baseOffset: start, extentOffset: start + text.length));
      return box.single.toRect().shift(paragraph.localToGlobal(Offset.zero) - origin);
    }

    Future<List<int>> pixels(Rect rect) async => (await tester.runAsync(() async {
      final repaint = boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final ui.Image image = await repaint.toImage();
      final bytes = (await image.toByteData())!;
      final values = <int>[
        for (var y = rect.top.ceil(); y < rect.bottom.floor(); y++)
          for (var x = rect.left.ceil(); x < rect.right.floor(); x++) bytes.getUint32((y * image.width + x) * 4),
      ];
      image.dispose();
      return values;
    }))!;

    final path = spanRect('the main file');
    final code = spanRect('melos run build');
    final pathBefore = await pixels(path);
    final codeBefore = await pixels(code);
    final plain = spanRect('and so on');
    final plainBefore = await pixels(plain);

    final textRect = tester.getRect(
      find.byWidget(
        tester.widget(find.byWidgetPredicate((w) => w is RichText && w.text.toPlainText().contains('melos run build'))),
      ),
    );
    final mouse = await tester.startGesture(textRect.centerLeft + const Offset(1, 0), kind: PointerDeviceKind.mouse);
    await tester.pump();
    await mouse.moveTo(textRect.center);
    await tester.pump();
    await mouse.moveTo(textRect.centerRight - const Offset(1, 0));
    await tester.pump();
    await mouse.up();
    await tester.pumpAndSettle();

    int changed(List<int> before, List<int> after) => [
      for (var i = 0; i < before.length; i++)
        if (before[i] != after[i]) i,
    ].length;
    final pathAfter = await pixels(path);
    final codeAfter = await pixels(code);
    // Plain text proves the drag selected the paragraph: its spaces take the
    // highlight. The spaces of the path and the code must take it as well.
    final plainChanged = changed(plainBefore, await pixels(plain));
    expect(plainChanged, greaterThan(50), reason: 'plain text');
    expect(changed(pathBefore, pathAfter), greaterThan(50), reason: 'file path');
    expect(changed(codeBefore, codeAfter), greaterThan(50), reason: 'inline code');
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}
