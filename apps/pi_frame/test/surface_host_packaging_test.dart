// The Windows helper of custom visuals (#324) is built with the app and checked before it is packaged.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame/data/surfaces/windows_visual_sandbox.dart';

void main() {
  String read(String path) {
    final file = File(path);
    // Windows opens a file whatever the case of its name; CI runs on Linux, which does not.
    expect(file.parent.listSync().map((entry) => entry.uri.pathSegments.last), contains(path.split('/').last));
    return file.readAsStringSync();
  }

  test('the Windows build ships the helper, and both packaging paths refuse a bundle without it', () {
    final build = read('windows/CMakeLists.txt');
    expect(build, contains('surface_host_windows/build.ps1'));
    expect(build, contains('DESTINATION "\${CMAKE_INSTALL_PREFIX}/$surfaceHostFolder"'));
    for (final path in ['../../.github/workflows/release.yml', '../../tools/scripts/package-windows-installer.ps1']) {
      expect(read(path), contains("'$surfaceHostFolder/$surfaceHostExecutable'"), reason: path);
    }
    // The installer takes the whole bundle, folders included.
    expect(read('../../packaging/windows/PiFrame.iss'), contains('recursesubdirs'));
  });

  test('the helper is built from a WebView2 SDK pinned by version and hash, without the probe switches', () {
    final script = read('../surface_host_windows/build.ps1');
    expect(script, matches(RegExp(r"\$sdkVersion = '\d+\.\d+\.\d+\.\d+'")));
    expect(script, matches(RegExp(r"\$sdkSha256 = '[0-9a-f]{64}'")));
    // The switches that lift a protection exist only in a build with -Probe.
    expect(script, contains(r"if ($Probe) { '/define:PROBE' }"));
    expect(read('windows/CMakeLists.txt'), isNot(contains('-Probe')));
  });

  test('the helper compiles without the C++ library folders, one of which may not exist', () {
    final script = read('../surface_host_windows/build.ps1');
    final cleared = script.indexOf(r'$env:LIB = $null');
    expect(cleared, isNonNegative);
    expect(cleared, lessThan(script.indexOf(r'& $csc')));
  });
}
