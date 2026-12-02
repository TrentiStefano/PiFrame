import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Ticket #154 of the Phosphor migration (spec #149): the shared widgets, the
/// app shell and window chrome, the command palette, the dialogs, the
/// welcome, the updates banner, the changelog and the sessions sidebar draw
/// every icon from `FrameIcons`. A Material or Cupertino icon in these places
/// fails this test, so the migration cannot quietly regress.
const _sharedChromePaths = <String>[
  'lib/ui',
  'lib/app',
  'lib/features/command_palette',
  'lib/features/dialogs',
  'lib/features/welcome',
  'lib/features/updates',
  'lib/features/changelog',
  'lib/features/sessions_sidebar',
];

final _materialOrCupertinoIcon = RegExp(r'\b(Icons|CupertinoIcons)\.\w+');

void main() {
  test('shared chrome draws every icon from FrameIcons, not Material or Cupertino', () {
    final offenders = <String>[];
    for (final path in _sharedChromePaths) {
      final entries = FileSystemEntity.isDirectorySync(path)
          ? Directory(path).listSync(recursive: true).whereType<File>()
          : [File(path)];
      for (final file in entries) {
        if (!file.path.endsWith('.dart')) continue;
        final lines = file.readAsLinesSync();
        for (var i = 0; i < lines.length; i++) {
          final match = _materialOrCupertinoIcon.firstMatch(lines[i]);
          if (match != null) {
            offenders.add('${file.path.replaceAll('\\', '/')}:${i + 1}: ${match.group(0)}');
          }
        }
      }
    }
    expect(offenders, isEmpty, reason: 'Replace these with FrameIcons entries:\n${offenders.join('\n')}');
  });
}
