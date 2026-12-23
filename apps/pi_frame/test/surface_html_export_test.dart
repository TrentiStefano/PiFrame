// The standalone HTML file of a custom visual (#334): what it holds, what it leaves out, and that no text of the
// model can leave its place. Browsers open real exported files in tools/visual-export/check.mjs.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame/domain/session/surface_html_export.dart';
import 'package:pi_frame/domain/session/surface_visual.dart';

const _theme = {
  'dark': true,
  'background': '#101010',
  'text': '#eeeeee',
  'muted': '#999999',
  'accent': '#33aaff',
  'border': '#333333',
};

const _hostileTitle = '</title><script>alert(1)</script> & "q"';
const _hostile = '</script><!--<script>\u2028\u2029</SCRIPT >';

String _page(
  VisualKind kind, {
  String source = 'postMessage({type:"ready"});',
  Map<String, dynamic> data = const {},
  String title = 'Queue',
  List<StandaloneLibrary> libraries = const [],
}) => standaloneVisualHtml(
  title: title,
  alternative: 'A queue.',
  visual: SurfaceVisualPayload(kind, source, data),
  theme: _theme,
  host: const StandaloneHost(canvasPage: '<head></head>', canvasScript: 'canvasHost();', documentScript: 'docHost();'),
  notices: (unsupported: 'No canvas here.', failed: 'Stopped:'),
  libraries: libraries,
);

Map<String, dynamic> _payload(String page) {
  const open = '<script type="application/json" id="piframe-visual">';
  final start = page.indexOf(open) + open.length;
  return jsonDecode(page.substring(start, page.indexOf('</script>', start))) as Map<String, dynamic>;
}

int _count(String text, Pattern pattern) => pattern.allMatches(text).length;

void main() {
  for (final kind in VisualKind.values) {
    test('hostile title, data and source of a ${kind.name} visual stay inside their places', () {
      final data = {
        _hostile: [_hostile],
      };
      final page = _page(kind, title: _hostileTitle, source: _hostile, data: data);
      // The two scripts of PiFrame's own, and nothing of the model's that a parser would read as markup.
      expect(_count(page, RegExp('<script', caseSensitive: false)), 2);
      expect(_count(page, RegExp('</script', caseSensitive: false)), 2);
      expect(page, isNot(contains('<!--<')));
      expect(page, isNot(contains('\u2028')));
      expect(page, isNot(contains('\u2029')));
      expect(page, contains('<title>&lt;/title&gt;&lt;script&gt;alert(1)&lt;/script&gt; &amp; &quot;q&quot;</title>'));
      final payload = _payload(page);
      expect(payload['source'], _hostile);
      expect(payload['data'], data);
      expect(payload['title'], _hostileTitle);
      expect(payload['theme'], _theme);
    });
  }

  test('the policy lets the file load nothing, and only a canvas program gets a worker', () {
    String policy(VisualKind kind) =>
        RegExp('http-equiv="Content-Security-Policy" content="([^"]*)"').firstMatch(_page(kind))!.group(1)!;
    const shared =
        "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; base-uri about:; "
        "form-action 'none'; frame-src 'none'";
    expect(policy(VisualKind.document), shared);
    expect(policy(VisualKind.canvas), '$shared; worker-src blob:');
  });

  test('the program runs in a frame with no right but to run script, behind the host script of its kind', () {
    for (final (kind, host) in [(VisualKind.canvas, 'canvasHost();'), (VisualKind.document, 'docHost();')]) {
      final page = _page(kind);
      expect(page, contains("setAttribute('sandbox', 'allow-scripts')"));
      expect(page, isNot(contains('allow-same-origin')));
      expect(_payload(page)['boot'], contains(host));
    }
    expect(_payload(_page(VisualKind.canvas))['page'], '<head></head>');
  });

  test('only the given libraries are in the file, each with its licence notice that cannot end its comment', () {
    final page = _page(
      VisualKind.document,
      libraries: const [(name: 'Three.js', code: 'globalThis.THREE={x:"</script>"};', licence: 'MIT --> <b> --!> end')],
    );
    expect(_payload(page)['libraries'], ['globalThis.THREE={x:"</script>"};']);
    expect(_count(page, '-->'), 1);
    expect(page, isNot(contains('--!>')));
    expect(page, contains('Three.js'));
    expect(page, contains('MIT -- > <b> --! > end'));
    expect(_payload(_page(VisualKind.document))['libraries'], isEmpty);
    expect(_page(VisualKind.document), isNot(contains('<!--')));
  });

  test('a canvas program that names a library that needs a document cannot run on its own', () {
    SurfaceVisualPayload visual(VisualKind kind, List<VisualLibrary> libraries) =>
        SurfaceVisualPayload(kind, '', const {}, libraries: libraries);
    expect(
      standaloneBlockers(visual(VisualKind.canvas, [VisualLibrary.d3, VisualLibrary.mermaid, VisualLibrary.katex])),
      [VisualLibrary.mermaid, VisualLibrary.katex],
    );
    expect(standaloneBlockers(visual(VisualKind.document, [VisualLibrary.mermaid])), isEmpty);
    expect(standaloneBlockers(visual(VisualKind.canvas, [VisualLibrary.three])), isEmpty);
  });
}
