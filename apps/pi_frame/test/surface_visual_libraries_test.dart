// The libraries a custom visual may name (#326): a closed list, read from the app's own assets when asked for, and
// shipped with every build.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame/data/surfaces/visual_libraries.dart';
import 'package:pi_frame/domain/session/surface_visual.dart';

Map<String, dynamic> _definition(Object? libraries) => {
  'schemaVersion': 1,
  'title': 'Orbit',
  'alternative': 'One planet circles a star.',
  'visual': {
    'surfaceId': 'orbit',
    'kind': 'document',
    'source': '<p></p>',
    'data': <String, Object>{},
    'libraries': ?libraries,
  },
};

class _Bundle extends CachingAssetBundle {
  final asked = <String>[];

  @override
  Future<ByteData> load(String key) async {
    asked.add(key);
    return ByteData.sublistView(utf8.encode('// $key'));
  }
}

void main() {
  test('a definition names libraries of the list only, once each; one without the field has none', () {
    expect(decodeSurfaceVisual(_definition(null))!.payload.libraries, isEmpty);
    expect(decodeSurfaceVisual(_definition(['three', 'katex']))!.payload.libraries, [
      VisualLibrary.three,
      VisualLibrary.katex,
    ]);
    for (final wrong in [
      ['lodash'],
      ['https://cdn.example/d3.js'],
      ['d3', 'd3'],
      'd3',
    ]) {
      expect(decodeSurfaceVisual(_definition(wrong)), isNull, reason: '$wrong');
    }
  });

  test('only the libraries asked for are read, from fixed assets of the app', () async {
    final bundle = _Bundle();
    expect(await loadVisualLibraries([VisualLibrary.katex, VisualLibrary.d3], bundle), [
      '// assets/visual_libraries/katex.js',
      '// assets/visual_libraries/d3.js',
    ]);
    expect(bundle.asked, ['assets/visual_libraries/katex.js', 'assets/visual_libraries/d3.js']);
  });

  test('every build ships the folder, and both packaging paths refuse a bundle without a library', () {
    String read(String path) => File(path).readAsStringSync();
    expect(read('pubspec.yaml'), contains('- assets/visual_libraries/'));
    for (final path in ['../../.github/workflows/release.yml', '../../tools/scripts/package-windows-installer.ps1']) {
      final text = read(path);
      for (final library in VisualLibrary.values) {
        expect(text, contains("'data/flutter_assets/assets/visual_libraries/${library.name}.js'"), reason: path);
      }
    }
    // The web bundle of a release is checked too.
    for (final library in VisualLibrary.values) {
      expect(
        read('../../.github/workflows/release.yml'),
        contains('build/web/assets/assets/visual_libraries/${library.name}.js'),
      );
    }
  });
}
