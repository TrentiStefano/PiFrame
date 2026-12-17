import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Color;

import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

/// The home-screen app's name, description and splash colours come from `web/manifest.json` (#230).
void main() {
  final manifest = jsonDecode(File('web/manifest.json').readAsStringSync()) as Map<String, Object?>;

  String hex(Color c) => '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

  test('names the app PiFrame', () {
    expect(manifest['name'], 'PiFrame');
    expect(manifest['short_name'], 'PiFrame');
  });

  test('has a real description, not the Flutter placeholder', () {
    final description = manifest['description'] as String? ?? '';
    expect(description, isNot(contains('Flutter')));
    expect(description, contains('PiFrame'));
  });

  test("uses PiFrame's background colour for the splash and the status bar", () {
    final background = hex(FrameTokens.dark.background);
    expect(manifest['background_color'], background);
    expect(manifest['theme_color'], background);
  });
}
