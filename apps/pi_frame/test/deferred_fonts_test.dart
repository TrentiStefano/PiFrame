import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame/data/theme/deferred_fonts.dart';

class _RecordingBundle extends CachingAssetBundle {
  final loaded = <String>[];

  @override
  Future<ByteData> load(String key) async {
    loaded.add(key);
    final bytes = File(key).readAsBytesSync();
    return ByteData.sublistView(bytes);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the italic Inter face is not a launch font, so the web engine does not wait for it (#230)', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    expect(pubspec, isNot(contains('- asset: $kInterItalicAsset')));
    expect(pubspec, contains('- $kInterItalicAsset'));
  });

  // One test: font registration lasts for the whole test process, so "before" must be drawn before anything loads it.
  testWidgets('italic Inter text draws with the real italic face once the deferred fonts load', (tester) async {
    final boundary = GlobalKey();
    Future<List<int>> drawItalic() async {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: RepaintBoundary(
              key: boundary,
              child: const Text(
                'Italic glyphs: affig 0123',
                style: TextStyle(
                  fontFamily: 'Inter',
                  fontStyle: FontStyle.italic,
                  fontSize: 24,
                  color: Color(0xFF000000),
                ),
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

    await tester.runAsync(
      () => (FontLoader(
        'Inter',
      )..addFont(Future.value(ByteData.sublistView(File('assets/fonts/InterVariable.ttf').readAsBytesSync())))).load(),
    );
    final regularOnly = await drawItalic();

    final bundle = _RecordingBundle();
    await tester.runAsync(() => loadDeferredFonts(bundle: bundle));
    await tester.pump();
    final withItalicFace = await drawItalic();

    expect(bundle.loaded, [kInterRegularAsset, kInterItalicAsset]);
    expect(regularOnly.any((byte) => byte != 0), isTrue, reason: 'the text is drawn');
    expect(withItalicFace, isNot(equals(regularOnly)), reason: 'the italic face changes the drawn glyphs');
  });
}
