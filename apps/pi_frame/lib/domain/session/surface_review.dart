import 'package:pi_frame_protocol/pi_frame_protocol.dart';

final _hunkHeader = RegExp(r'^@@ -\d+(,\d+)? \+\d+(,\d+)? @@');

/// The hunks of a single file's unified diff, each as its header line followed by its lines.
/// Null when the text is something else.
List<List<String>>? splitDiffHunks(String diff) {
  final text = diff.endsWith('\n') ? diff.substring(0, diff.length - 1) : diff;
  final hunks = <List<String>>[];
  for (final line in text.split('\n')) {
    if (_hunkHeader.hasMatch(line)) {
      hunks.add([line]);
    } else if (hunks.isEmpty || (line.isNotEmpty && !' +-\\'.contains(line[0]))) {
      return null;
    } else {
      hunks.last.add(line);
    }
  }
  return hunks;
}

/// The rules of review components that the schema cannot express. The worker checks the same ones.
bool isValidSurfaceReview(SurfaceComponent node) {
  switch (node) {
    case SurfaceFileTree(:final files):
      // A path is the identity of a file, so a tree names each once and never also as a folder.
      final paths = {for (final file in files) file.path};
      if (paths.length != files.length) return false;
      for (final path in paths) {
        for (var end = path.lastIndexOf('/'); end > 0; end = path.lastIndexOf('/', end - 1)) {
          if (paths.contains(path.substring(0, end))) return false;
        }
      }
      return true;
    case SurfaceDiff(:final diff):
      final hunks = splitDiffHunks(diff);
      return hunks != null && hunks.length <= 50;
    default:
      return true;
  }
}
