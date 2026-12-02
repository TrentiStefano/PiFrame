import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Settings and the composer draw every icon from `FrameIcons` (Phosphor), not
/// from Material or Cupertino (spec #149, ticket #153). The scan reads the
/// source of those two folders, so a new `Icons.` reference fails the build.
const _folders = ['lib/features/settings', 'lib/features/composer'];

final _materialOrCupertino = RegExp(r'\b(?:Icons|CupertinoIcons)\.[a-zA-Z_]');

void main() {
  test('Settings and the composer use only FrameIcons, no Material or Cupertino icons', () {
    final hits = <String>[];
    for (final folder in _folders) {
      final dir = Directory(folder);
      expect(dir.existsSync(), isTrue, reason: '$folder must exist');
      for (final file in dir.listSync(recursive: true).whereType<File>()) {
        if (!file.path.endsWith('.dart')) continue;
        final rel = file.path.replaceAll('\\', '/').replaceFirst(RegExp(r'^.*?lib/'), 'lib/');
        final lines = file.readAsLinesSync();
        for (var i = 0; i < lines.length; i++) {
          final line = lines[i];
          if (line.trim().startsWith('//')) continue;
          if (_materialOrCupertino.hasMatch(line)) hits.add('$rel:${i + 1}: ${line.trim()}');
        }
      }
    }

    expect(
      hits,
      isEmpty,
      reason: 'Use FrameIcons (packages/pi_frame_theme) instead of Material or Cupertino icons:\n${hits.join('\n')}',
    );
  });
}
