import 'dart:convert';

import 'surface_visual.dart';

/// PiFrame's own scripts around a program, as the Windows helper ships them (apps/surface_host_windows/web). The file
/// runs the one of the visual's kind, so a program gets the messages and the input it was written for.
class StandaloneHost {
  const StandaloneHost({required this.canvasPage, required this.canvasScript, required this.documentScript});

  final String canvasPage;
  final String canvasScript;
  final String documentScript;
}

/// What the file says in its own words, in the language of the reader who saved it: [unsupported] in a browser that
/// cannot run a canvas program, [failed] before the message of a program that stopped.
typedef StandaloneNotices = ({String unsupported, String failed});

/// A library the visual named, as text, with the licence notices of what it is built from.
typedef StandaloneLibrary = ({String name, String code, String licence});

/// The libraries that keep a visual from running on its own: a canvas program has no document for them.
List<VisualLibrary> standaloneBlockers(SurfaceVisualPayload visual) => [
  if (visual.kind == VisualKind.canvas)
    for (final library in visual.libraries)
      if (library.needsDocument) library,
];

/// Nothing may be loaded. `about:` lets the file name `about:srcdoc` as the base address of the program's frame, so
/// that the path of the file is not the program's to read and its own `#` links stay in the frame.
const _policy =
    "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; base-uri about:; "
    "form-action 'none'; frame-src 'none'";

/// Runs first in the frame, and is what the host script takes for its `window`: the same scripts as inside PiFrame,
/// talking to this page instead of an app. What the program sends goes nowhere.
String _boot(String hostScript, String failed) =>
    '''
(() => {
  'use strict';
  const real = window;
  const failed = ${jsonEncode(failed)};
  const listeners = [];
  const host = {
    postMessage: (text) => {
      if (typeof text !== 'string' || !text.startsWith('{"type":"error"')) return;
      console.error('The visual failed: ' + text);
      const notice = document.createElement('p');
      notice.setAttribute('role', 'alert');
      notice.style.cssText = 'position:fixed;left:0;right:0;bottom:0;margin:0;padding:8px;font:14px sans-serif';
      notice.style.background = '#fff';
      notice.style.color = '#000';
      notice.textContent = failed + ' ' + JSON.parse(text).message;
      document.body.appendChild(notice);
    },
    addEventListener: (_, listener) => listeners.push(listener),
  };
  real.addEventListener('message', (event) => {
    if (event.source !== real.parent) return;
    event.stopImmediatePropagation();
    for (const listener of listeners) listener({ data: event.data });
  });
  // A link to a place in the program stays in it.
  real.addEventListener('click', (event) => {
    const link = event.target instanceof Element && event.target.closest('a[href^="#"]');
    if (!link || event.defaultPrevented) return;
    event.preventDefault();
    location.hash = link.getAttribute('href');
  });
  const view = {
    chrome: { webview: host },
    set postMessage(value) { real.postMessage = value; },
    dispatchEvent: (event) => real.dispatchEvent(event),
    addEventListener: (...args) => real.addEventListener(...args),
  };
  view.top = view;
  (function (window) {
$hostScript
  })(view);
})();
document.currentScript.remove();
''';

/// The page of the exported file. It reads the visual from its JSON block, puts it in a frame of an opaque origin that
/// may only run script, and gives it the start and resize messages PiFrame would.
const _page = r'''
(() => {
  'use strict';
  const file = JSON.parse(document.getElementById('piframe-visual').textContent);
  const canvas = file.kind === 'canvas';
  document.body.style.background = file.theme.background;
  if (canvas && !HTMLCanvasElement.prototype.transferControlToOffscreen) {
    const notice = document.createElement('p');
    notice.setAttribute('role', 'alert');
    notice.style.cssText = 'margin:0;padding:16px;font:14px sans-serif';
    notice.style.color = file.theme.text;
    notice.textContent = file.unsupported;
    document.body.appendChild(notice);
    return;
  }
  const literal = (value) => JSON.stringify(value).replace(/</g, '\\u003c');
  const script = (text) => '<' + 'script>' + text + '</' + 'script>';
  let head = script(file.boot);
  if (!canvas && file.libraries.length) {
    head += script(
      'for (const text of ' + literal(file.libraries) + ") { const element = document.createElement('script'); " +
      'element.textContent = text; document.head.appendChild(element); element.remove(); } ' +
      'document.currentScript.remove();'
    );
  }
  // After the program's doctype, if it has one, so that it is read in the same mode as inside PiFrame.
  const doctype = /^(?:\s|<\!--[\s\S]*?--\>)*<!doctype[^>]*>/i.exec(file.source);
  const start = doctype ? doctype[0].length : 0;
  const frame = document.createElement('iframe');
  frame.setAttribute('sandbox', 'allow-scripts');
  frame.title = file.title;
  const send = (message) => frame.contentWindow.postMessage(message, '*');
  const size = () => ({ width: frame.clientWidth, height: frame.clientHeight });
  frame.addEventListener('load', () => {
    if (canvas) send({ type: 'load-worker', source: file.source, libraries: file.libraries });
    send({ type: 'start', ...size(), theme: { ...file.theme, reducedMotion: matchMedia('(prefers-reduced-motion: reduce)').matches }, data: file.data });
    addEventListener('resize', () => send({ type: 'resize', ...size() }));
    frame.focus();
  }, { once: true });
  frame.srcdoc = canvas
    ? file.page.replace('</head>', () => head + '</head>')
    : file.source.slice(0, start) + head + file.source.slice(start);
  document.body.appendChild(frame);
})();
''';

/// One self-contained document that runs [visual] with nothing of PiFrame and no network. It holds what is given here
/// and nothing else: no session, call, path or model. Every text of the model sits in one JSON block in which no
/// character can end it.
String standaloneVisualHtml({
  required String title,
  required String alternative,
  required SurfaceVisualPayload visual,
  required Map<String, Object> theme,
  required StandaloneHost host,
  required StandaloneNotices notices,
  List<StandaloneLibrary> libraries = const [],
}) {
  final canvas = visual.kind == VisualKind.canvas;
  final payload = jsonEncode({
    'title': title,
    'kind': visual.kind.name,
    'theme': theme,
    'boot': _boot(canvas ? host.canvasScript : host.documentScript, notices.failed),
    if (canvas) 'unsupported': notices.unsupported,
    if (canvas) 'page': host.canvasPage,
    'libraries': [for (final library in libraries) library.code],
    'source': visual.source,
    'data': visual.data,
  }).replaceAll('<', r'\u003c').replaceAll('\u2028', r'\u2028').replaceAll('\u2029', r'\u2029');
  const escape = HtmlEscape(HtmlEscapeMode.attribute);
  // A comment ends at these two, and nowhere else.
  String commented(String text) => text.replaceAll('-->', '-- >').replaceAll('--!>', '--! >');
  final licences = libraries.isEmpty
      ? ''
      : '<!-- Libraries in this file and their licences\n\n'
            '${[for (final library in libraries) commented('${library.name}\n\n${library.licence}')].join('\n\n')}\n-->\n';
  return '''
<!doctype html>
<html>
<head>
<meta charset="utf-8">
<meta http-equiv="Content-Security-Policy" content="$_policy${canvas ? '; worker-src blob:' : ''}">
<meta name="referrer" content="no-referrer">
<meta name="viewport" content="width=device-width, initial-scale=1">
<base href="about:srcdoc">
<title>${escape.convert(title)}</title>
<style>html, body { margin: 0; height: 100%; overflow: hidden; } iframe { display: block; border: 0; width: 100%; height: 100%; }</style>
</head>
<body>
<noscript>${escape.convert(alternative)}</noscript>
$licences<script type="application/json" id="piframe-visual">$payload</script>
<script>$_page</script>
</body>
</html>
''';
}
