import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

/// Ratchet for design literals (root DESIGN.md, section "Do's and Don'ts", plan task 2.5).
///
/// Each pattern has a baseline. The test fails when a count goes UP, so the
/// number can only fall over time. When a migration lowers a count, lower the
/// matching baseline in the same commit. The test prints every current count
/// so the new value is easy to read off.
///
/// Allow-listed files (theme tokens and the startup animation) are not counted:
/// they are where the literals are meant to live.
const _allowList = <String>{'lib/ui/motion.dart', 'lib/ui/startup_assemble_animation.dart'};

/// Non-visual timers that may stay numeric (daemon retry and readiness, the
/// window-save I/O debounce, harness touch pacing). Each one is a named
/// `const` declaration, and the entry is `file#constantName`. Anything else
/// with a numeric `Duration(milliseconds: …)` counts against the ratchet.
const _allowedTimerConstants = <String>{
  // lib/data/daemon/daemon_locator.dart: daemon start and shutdown timings.
  'lib/data/daemon/daemon_locator.dart#_daemonHandleReleaseDelay',
  'lib/data/daemon/daemon_locator.dart#_daemonReadinessPollInterval',
  'lib/data/daemon/daemon_locator.dart#_daemonStaleFilesSettleDelay',
  // lib/data/window/window_state_service.dart: I/O debounce of window geometry.
  'lib/data/window/window_state_service.dart#_saveDebounceDelay',
  // lib/harness/harness_extensions.dart: synthetic touch pacing (harness only).
  'lib/harness/harness_extensions.dart#_harnessDoubleTapGap',
  'lib/harness/harness_extensions.dart#_harnessLongPressHold',
  // lib/features/notifications/session_notification_watcher.dart: how long a
  // run must stay settled before its answer counts as final.
  'lib/features/notifications/session_notification_watcher.dart#finalAnswerQuietPeriod',
  // lib/harness/harness_window.dart: polling the view size after a resize.
  'lib/harness/harness_window.dart#_resizePollInterval',
  'lib/harness/harness_window.dart#_resizeSettleDelay',
  // lib/data/metrics/launch_timings.dart: how long a frame summary collects frames (#227).
  'lib/data/metrics/launch_timings.dart#kFrameSummaryWindow',
  // lib/data/metrics/launch_timings.dart: how often a summary asks for a frame while it waits for its timings (#228).
  'lib/data/metrics/launch_timings.dart#kFrameTimingsFlushInterval',
};

final _fontSizeLiteral = RegExp(r'fontSize:\s*(\d+(?:\.\d+)?)');
final _radiusLiteral = RegExp(r'BorderRadius\.circular\(\s*\d');
final _durationLiteral = RegExp(r'Duration\(\s*milliseconds:\s*\d');
final _timerConstantDecl = RegExp(r'\b(\w+)\s*=\s*(?:const\s+)?Duration\(\s*milliseconds:');
final _curvesLiteral = RegExp(r'\bCurves\.');
final _boxShadow = RegExp(r'\bBoxShadow\(');
final _gestureDetector = RegExp(r'\bGestureDetector\(');

/// Baselines are today's counts. Lower them as literals are migrated.
const _baselines = <String, int>{
  'fontSize numeric literal': 26,
  'fontSize below 11': 0,
  'BorderRadius.circular numeric': 4,
  'Duration(milliseconds:) numeric': 0,
  'Curves.': 2,
  'BoxShadow(': 9,
  'GestureDetector(': 4,
};

typedef _Hit = ({String file, int line});

void main() {
  test("Design literal ratchet: counts may only go down (DESIGN.md Do's and Don'ts)", () {
    final libDir = Directory('lib');
    expect(libDir.existsSync(), isTrue, reason: 'lib directory must exist');

    final hits = <String, List<_Hit>>{for (final key in _baselines.keys) key: <_Hit>[]};

    final dartFiles = libDir.listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'));

    for (final file in dartFiles) {
      final rel = file.path.replaceAll('\\', '/').replaceFirst(RegExp(r'^.*?lib/'), 'lib/');
      if (_allowList.contains(rel)) continue;

      final lines = file.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        final line = lines[i];
        final trimmed = line.trim();
        if (trimmed.startsWith('//') || trimmed.startsWith('/*')) continue;

        final lineNo = i + 1;
        final fontSize = _fontSizeLiteral.firstMatch(line);
        if (fontSize != null) {
          hits['fontSize numeric literal']!.add((file: rel, line: lineNo));
          if (double.parse(fontSize.group(1)!) < 11) {
            hits['fontSize below 11']!.add((file: rel, line: lineNo));
          }
        }
        if (_radiusLiteral.hasMatch(line)) {
          hits['BorderRadius.circular numeric']!.add((file: rel, line: lineNo));
        }
        if (_durationLiteral.hasMatch(line)) {
          final decl = _timerConstantDecl.firstMatch(line);
          final allowed = decl != null && _allowedTimerConstants.contains('$rel#${decl.group(1)}');
          if (!allowed) {
            hits['Duration(milliseconds:) numeric']!.add((file: rel, line: lineNo));
          }
        }
        if (_curvesLiteral.hasMatch(line)) {
          hits['Curves.']!.add((file: rel, line: lineNo));
        }
        if (_boxShadow.hasMatch(line)) {
          hits['BoxShadow(']!.add((file: rel, line: lineNo));
        }
        if (_gestureDetector.hasMatch(line)) {
          hits['GestureDetector(']!.add((file: rel, line: lineNo));
        }
      }
    }

    final report = StringBuffer('\nDesign literal counts (count / baseline):\n');
    for (final entry in _baselines.entries) {
      report.writeln('  ${entry.key.padRight(34)} ${hits[entry.key]!.length} / ${entry.value}');
    }
    debugPrint(report.toString());

    final failures = <String>[];
    for (final entry in _baselines.entries) {
      final found = hits[entry.key]!;
      if (found.length <= entry.value) continue;
      final byFile = <String, List<int>>{};
      for (final h in found) {
        byFile.putIfAbsent(h.file, () => <int>[]).add(h.line);
      }
      final files = byFile.entries.map((e) => '    ${e.key}: lines ${e.value.join(', ')}').join('\n');
      failures.add('${entry.key}: ${found.length} hits, baseline ${entry.value}\n$files');
    }

    expect(
      failures,
      isEmpty,
      reason:
          'Design literals went up. Use FrameText / FrameSpace / radius tokens / '
          'FrameMotion instead. Over baseline:\n${failures.join('\n')}',
    );
  });
}
