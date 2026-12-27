// Writes real exported files for tools/visual-export/check.mjs to open in browsers: the programs of
// tools/visual-export/examples through the app's own export code and assets. Not part of the test suite:
// `flutter test tool/visual_export/examples_test.dart`, with PF_VISUAL_EXPORT set by that check.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame/data/surfaces/visual_export_assets.dart';
import 'package:pi_frame/domain/session/surface_html_export.dart';
import 'package:pi_frame/domain/session/surface_visual.dart';
import 'package:pi_frame/features/transcript/visual_theme.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

const _values = [3, 9, 5];
const _breakout = ['</script>', '<!--', '<script>', '\u2028\u2029', '-->'];
const _hostileTitle = '</title><script>alert("title")</script> <img src=x onerror=alert(1)> & \u2028';

void main() {
  testWidgets('writes the examples', (tester) async {
    final settings = jsonDecode(Platform.environment['PF_VISUAL_EXPORT']!) as Map<String, dynamic>;
    final out = settings['out'] as String;
    final addresses = settings['addresses'] as Map<String, dynamic>;
    final sources = Directory('../../tools/visual-export/examples').absolute.path;
    Future<void> write(
      String name,
      String file, {
      Map<String, dynamic> data = const {},
      List<VisualLibrary> libraries = const [],
      String? title,
    }) async {
      final read = (await tester.runAsync(() => loadVisualExportAssets(libraries)))!;
      final visual = SurfaceVisualPayload(
        file.endsWith('.js') ? VisualKind.canvas : VisualKind.document,
        File('$sources/$file').readAsStringSync(),
        data,
        libraries: libraries,
      );
      for (final (suffix, tokens) in [('dark', FrameTokens.dark), ('light', FrameTokens.light)]) {
        File('$out/$name-$suffix.html').writeAsStringSync(
          standaloneVisualHtml(
            title: title ?? name,
            alternative: 'The $name example.',
            visual: visual,
            theme: visualThemeOf(tokens, reducedMotion: false),
            host: read.host,
            notices: (unsupported: 'This browser cannot run this program.', failed: 'The program stopped:'),
            libraries: read.libraries,
          ),
        );
      }
    }

    await write('canvas', 'canvas.js', data: {'colour': '#ff0000'});
    await write('html', 'page.html', data: {'colour': '#ff0000'});
    await write('svg', 'drawing.html', data: {'colour': '#ff0000', 'label': 'svg'});
    await write('d3', 'd3.js', data: {'values': _values}, libraries: [VisualLibrary.d3]);
    await write('chartjs', 'chartjs.js', data: {'values': _values}, libraries: [VisualLibrary.chartjs]);
    await write('three', 'three.js', libraries: [VisualLibrary.three]);
    await write('mermaid', 'mermaid.html', libraries: [VisualLibrary.mermaid]);
    await write('katex', 'katex.html', libraries: [VisualLibrary.katex]);
    await write('broken', 'broken.js');
    await write('hostile-canvas', 'hostile-canvas.js', data: addresses, title: _hostileTitle);
    await write('hostile-page', 'hostile-page.html', data: addresses);
    await write('breakout', 'breakout.html', data: {'hostile': _breakout}, title: _hostileTitle);
  });
}
