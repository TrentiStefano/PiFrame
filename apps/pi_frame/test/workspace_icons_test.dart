import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The workspace area (repository and git panes, the integrated terminal, the
/// session changes pane, the session tree and the browser pane) draws every
/// icon from `FrameIcons` in `pi_frame_theme`, so it shows Phosphor Light and
/// Fill for selected controls (ADR 0027). A Material or Cupertino icon here
/// would put the old set back on screen in the area this ticket migrated.
const _workspaceFolders = <String>[
  'lib/features/workspace',
  'lib/features/session_changes',
  'lib/features/session_tree',
  'lib/features/browser',
  'lib/ui/code',
];

final _materialOrCupertinoIcon = RegExp(r'\b(?:Icons|CupertinoIcons)\.\w+');

void main() {
  test('workspace area uses FrameIcons, not Material or Cupertino icons', () {
    final violations = <String>[];

    for (final folder in _workspaceFolders) {
      final dir = Directory(folder);
      expect(dir.existsSync(), isTrue, reason: '$folder must exist');

      final dartFiles = dir.listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'));
      for (final file in dartFiles) {
        final rel = file.path.replaceAll('\\', '/').replaceFirst(RegExp(r'^.*?lib/'), 'lib/');
        final lines = file.readAsLinesSync();
        for (var i = 0; i < lines.length; i++) {
          final trimmed = lines[i].trim();
          if (trimmed.startsWith('//')) continue;
          final match = _materialOrCupertinoIcon.firstMatch(lines[i]);
          if (match != null) {
            violations.add('$rel:${i + 1} ${match.group(0)}');
          }
        }
      }
    }

    expect(
      violations,
      isEmpty,
      reason: 'Use FrameIcons (packages/pi_frame_theme) instead of:\n${violations.join('\n')}',
    );
  });
}
