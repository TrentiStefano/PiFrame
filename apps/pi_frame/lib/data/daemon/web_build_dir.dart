import 'dart:io';

import 'package:path/path.dart' as p;

/// How many folders above the executable the search looks. A development app sits up to nine
/// below the repository (macOS: apps/pi_frame/build/macos/Build/Products/Debug/pi_frame.app/Contents/MacOS).
const kWebBuildSearchDepth = 12;

/// The web build for the daemon to serve (PI_FRAME_WEB_DIR): the most recently built of the copies
/// that can coexist, so a phone never loads a stale app against a newer daemon. It looks next to the
/// executable (an installed app), in every folder above it for `web`, `build/web` and
/// `apps/pi_frame/build/web` (a development app inside the repository), and in each home folder's
/// synced `.piframe/web`. A copy counts only with an index.html; its age is that of main.dart.js,
/// which every build rewrites.
String? newestWebBuildDir({required String exeDir, required List<String> homeDirs}) {
  final candidates = <String>[p.join(exeDir, 'data', 'flutter_assets', 'web')];
  var dir = p.normalize(p.absolute(exeDir));
  for (var i = 0; i < kWebBuildSearchDepth; i++) {
    candidates
      ..add(p.join(dir, 'web'))
      ..add(p.join(dir, 'build', 'web'))
      ..add(p.join(dir, 'apps', 'pi_frame', 'build', 'web'));
    final parent = p.dirname(dir);
    if (parent == dir) break;
    dir = parent;
  }
  for (final home in homeDirs) {
    if (home.isNotEmpty) candidates.add(p.join(home, '.piframe', 'web'));
  }

  String? best;
  var newest = DateTime.fromMillisecondsSinceEpoch(0);
  for (final candidate in {for (final c in candidates) p.normalize(p.absolute(c))}) {
    if (!File(p.join(candidate, 'index.html')).existsSync()) continue;
    final main = File(p.join(candidate, 'main.dart.js'));
    final builtAt = (main.existsSync() ? main : File(p.join(candidate, 'index.html'))).lastModifiedSync();
    if (best == null || builtAt.isAfter(newest)) {
      best = candidate;
      newest = builtAt;
    }
  }
  return best;
}
