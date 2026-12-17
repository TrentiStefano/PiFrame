// The web build the app hands its daemon (PI_FRAME_WEB_DIR). A development app runs from deep inside
// apps/pi_frame/build, and the fixed relative paths it used missed the repository's build/web by one level, so the
// daemon served a stale ~/.piframe/web copy to phones.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:pi_frame/data/daemon/web_build_dir.dart';

late Directory _root;

/// Creates a web build at [relative] under the temp root, its main.dart.js last written at [builtAt].
String _webBuild(String relative, DateTime builtAt) {
  final dir = Directory(p.join(_root.path, relative))..createSync(recursive: true);
  File(p.join(dir.path, 'index.html')).writeAsStringSync('<html></html>');
  File(p.join(dir.path, 'main.dart.js'))
    ..writeAsStringSync('main();')
    ..setLastModifiedSync(builtAt);
  return dir.path;
}

String _exeDir(String relative) => (Directory(p.join(_root.path, relative))..createSync(recursive: true)).path;

void main() {
  final november = DateTime(2026, 11, 8, 21, 4);
  final today = DateTime(2026, 12, 17, 10, 59);

  setUp(() => _root = Directory.systemTemp.createTempSync('web_build_dir_test'));
  tearDown(() => _root.deleteSync(recursive: true));

  final devLayouts = {
    'Windows': 'repo/apps/pi_frame/build/windows/x64/runner/Debug',
    'Linux': 'repo/apps/pi_frame/build/linux/x64/debug/bundle',
    'macOS': 'repo/apps/pi_frame/build/macos/Build/Products/Debug/pi_frame.app/Contents/MacOS',
  };

  for (final MapEntry(key: platform, value: exe) in devLayouts.entries) {
    test('a $platform development app finds the repository build, newer than a synced ~/.piframe/web', () {
      final fresh = _webBuild('repo/apps/pi_frame/build/web', today);
      final synced = _webBuild('home/.piframe/web', november);
      expect(newestWebBuildDir(exeDir: _exeDir(exe), homeDirs: [p.join(_root.path, 'home')]), p.normalize(fresh));
      expect(synced, isNot(fresh));
    });
  }

  test('a synced ~/.piframe/web that is newer than the repository build wins', () {
    _webBuild('repo/apps/pi_frame/build/web', november);
    final synced = _webBuild('home/.piframe/web', today);
    final exe = _exeDir(devLayouts['Windows']!);
    expect(newestWebBuildDir(exeDir: exe, homeDirs: [p.join(_root.path, 'home')]), p.normalize(synced));
  });

  test('an installed app uses the web build next to its executable', () {
    final bundled = _webBuild('Program Files/PiFrame/web', today);
    final exe = _exeDir('Program Files/PiFrame');
    expect(newestWebBuildDir(exeDir: exe, homeDirs: [p.join(_root.path, 'home')]), p.normalize(bundled));
  });

  test('a folder without index.html is not a web build, and with none there is no answer', () {
    Directory(p.join(_root.path, 'repo/apps/pi_frame/build/web')).createSync(recursive: true);
    final exe = _exeDir(devLayouts['Windows']!);
    expect(newestWebBuildDir(exeDir: exe, homeDirs: [p.join(_root.path, 'home')]), isNull);
  });
}
