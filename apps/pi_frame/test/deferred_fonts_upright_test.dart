// #290 registered the italic Inter file alone under the family 'Inter' after the first frame. FontLoader carries no
// style, and a family it loads overrides the one pubspec.yaml declares, so the engine drew every Inter text, upright
// text included, with the italic face (seen on Windows).
import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame/data/theme/deferred_fonts.dart';

class _FileBundle extends CachingAssetBundle {
  final loaded = <String>[];

  @override
  Future<ByteData> load(String key) async {
    loaded.add(key);
    return ByteData.sublistView(File(key).readAsBytesSync());
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('once the deferred fonts load, upright Inter text is drawn upright, not with the italic face', (
    tester,
  ) async {
    final boundary = GlobalKey();
    Future<List<int>> draw(FontStyle style) async {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: RepaintBoundary(
              key: boundary,
              child: Text(
                'Glyphs: affig 0123',
                style: TextStyle(fontFamily: 'Inter', fontStyle: style, fontSize: 24, color: const Color(0xFF000000)),
              ),
            ),
          ),
        ),
      );
      return (await tester.runAsync(() async {
        final render = boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await render.toImage();
        final bytes = await image.toByteData();
        return bytes!.buffer.asUint8List().toList();
      }))!;
    }

    final bundle = _FileBundle();
    await tester.runAsync(() => loadDeferredFonts(bundle: bundle));
    await tester.pump();

    final upright = await draw(FontStyle.normal);
    final italic = await draw(FontStyle.italic);
    expect(upright.any((byte) => byte != 0), isTrue, reason: 'the text is drawn');
    expect(upright, isNot(equals(italic)), reason: 'upright text keeps the regular face');
    expect(bundle.loaded, contains(kInterItalicAsset));
  });
}
