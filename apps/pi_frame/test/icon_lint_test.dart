import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Every icon in the app comes from `FrameIcons` in the theme package
/// (DESIGN.md, Icons; ADR 0027). A Material or Cupertino icon, a Phosphor
/// class, or a raw `IconData(...)` in apps/pi_frame/lib fails this test, so the
/// icon set cannot drift back.
final _forbidden = RegExp(r'(?<![A-Za-z_])(Icons\.|CupertinoIcons\.|PhosphorIcons|IconData\()');

void main() {
  test('icons in apps/pi_frame/lib come only from FrameIcons', () {
    final libDir = Directory('lib');
    expect(libDir.existsSync(), isTrue, reason: 'lib directory must exist');

    final violations = <String>[];
    for (final file in libDir.listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      final lines = file.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        final trimmed = lines[i].trim();
        if (trimmed.startsWith('//') || trimmed.startsWith('/*') || trimmed.startsWith('*')) continue;
        if (_forbidden.hasMatch(lines[i])) violations.add('${file.path}:${i + 1}: $trimmed');
      }
    }

    expect(
      violations,
      isEmpty,
      reason:
          'Take icons from FrameIcons (packages/pi_frame_theme) and add a new entry there when one is missing. '
          'Found:\n${violations.join('\n')}',
    );
  });

  test('the pattern catches what it should and spares FrameIcons', () {
    expect(_forbidden.hasMatch('Icon(Icons.close)'), isTrue);
    expect(_forbidden.hasMatch('CupertinoIcons.add'), isTrue);
    expect(_forbidden.hasMatch('PhosphorIconsLight.x'), isTrue);
    expect(_forbidden.hasMatch('const IconData(0xe036)'), isTrue);
    expect(_forbidden.hasMatch('FrameIcons.close.regular'), isFalse);
    expect(_forbidden.hasMatch('final IconData icon;'), isFalse);
  });
}
