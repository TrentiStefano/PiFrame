import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/session/surface_html_export.dart';
import '../../domain/session/surface_visual.dart';
import 'visual_libraries.dart';

/// What a standalone file is written from, read from the app's own assets (tools/scripts/build-visual-libraries.mjs).
typedef VisualExportAssets = ({StandaloneHost host, List<StandaloneLibrary> libraries});

/// Reads the host scripts and the libraries [libraries] names, each with its licence notices.
Future<VisualExportAssets> loadVisualExportAssets(List<VisualLibrary> libraries, [AssetBundle? bundle]) async {
  final assets = bundle ?? rootBundle;
  Future<String> read(String path) => assets.loadString('assets/$path', cache: false);
  final code = await loadVisualLibraries(libraries, assets);
  return (
    host: StandaloneHost(
      canvasPage: await read('visual_export/canvas.html'),
      canvasScript: await read('visual_export/canvas.js'),
      documentScript: await read('visual_export/document.js'),
    ),
    libraries: [
      for (final (index, library) in libraries.indexed)
        (name: library.label, code: code[index], licence: await read('visual_libraries/${library.name}.LICENSE.txt')),
    ],
  );
}

final visualExportAssetsProvider = Provider<Future<VisualExportAssets> Function(List<VisualLibrary>)>(
  (ref) => loadVisualExportAssets,
);
