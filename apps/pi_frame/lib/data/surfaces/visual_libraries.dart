import 'package:flutter/services.dart';

import '../../domain/session/surface_visual.dart';

/// Reads the text of the libraries a visual named. A renderer is given these texts and nothing else to load.
typedef VisualLibraryLoader = Future<List<String>> Function(List<VisualLibrary> libraries);

/// From the app's own assets, built from the pinned packages by tools/scripts/build-visual-libraries.mjs: the file
/// name is the name in the closed list, so nothing a model writes reaches a path. Read only when asked for.
Future<List<String>> loadVisualLibraries(List<VisualLibrary> libraries, [AssetBundle? bundle]) async => [
  for (final library in libraries)
    await (bundle ?? rootBundle).loadString('assets/visual_libraries/${library.name}.js', cache: false),
];
