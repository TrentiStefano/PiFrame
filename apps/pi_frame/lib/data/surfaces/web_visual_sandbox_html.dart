import 'dart:async';
import 'dart:js_interop';

import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

import '../../domain/session/surface_visual.dart';
import 'visual_browser.dart';
import 'visual_frame_document.dart';
import 'visual_frame_link.dart';
import 'visual_libraries.dart';
import 'visual_sandbox.dart';

/// How long the page waits for the browser to refuse the navigation of a frame.
const _policyTimeout = Duration(seconds: 1);

/// What the check of a browser runs where the script of a model would: it needs a canvas it can draw on, and it must
/// have no WebRTC, no origin and no way to connect. A `data:` address needs no network, so only the policy refuses it.
const _checkScript = '''
onmessage = async ({ data: message }) => {
  if (message.type !== 'start') return;
  try {
    const context = message.canvas.getContext('2d');
    context.fillStyle = '#ff0000';
    context.fillRect(0, 0, 1, 1);
    const drawn = context.getImageData(0, 0, 1, 1).data[0] === 255;
    const connected = await fetch('data:,').then(() => true, () => false);
    const confined = typeof RTCPeerConnection === 'undefined' && self.origin === 'null' && !connected;
    postMessage(drawn && confined ? { type: 'ready' } : { type: 'error', message: 'unsupported' });
  } catch {
    postMessage({ type: 'error', message: 'unsupported' });
  }
};
''';

/// The web backend: an `iframe` with an opaque origin and its own policy, a worker inside it, and a private port.
class WebVisualSandbox implements VisualSandboxBackend {
  /// [attachTo] mounts the frame there, out of sight, for a check with no widget. Without it the view of the channel
  /// mounts it.
  const WebVisualSandbox({this._attachTo, this.loadLibraries = loadVisualLibraries});

  /// From PiFrame's own web assets, by the page: the frame and its worker can load nothing.
  final VisualLibraryLoader loadLibraries;

  final web.Element? _attachTo;

  @override
  Future<VisualSandboxChannel> start(VisualStart start) async {
    if (start.kind != VisualKind.canvas) throw ArgumentError.value(start.kind, 'kind', 'only canvas runs in a browser');
    final frame = _Frame(start, await loadLibraries(start.libraries));
    final attachTo = _attachTo;
    if (attachTo != null) {
      final element = web.HTMLIFrameElement()..style.visibility = 'hidden';
      frame.attach(element);
      attachTo.append(element);
    }
    return frame.link;
  }
}

/// One frame and its port.
class _Frame {
  _Frame(VisualStart start, List<String> libraries) {
    link = VisualFrameLink(
      start,
      libraries: libraries,
      post: (wire) => _channel?.port1.postMessage(wire.toJS),
      terminate: _terminate,
      view: HtmlElementView.fromTagName(
        key: ObjectKey(this),
        tagName: 'iframe',
        onElementCreated: (element) => attach(element as web.HTMLIFrameElement),
      ),
    );
  }

  late final VisualFrameLink link;
  web.HTMLIFrameElement? _element;
  web.MessageChannel? _channel;
  var _loaded = false;
  var _terminated = false;

  void attach(web.HTMLIFrameElement element) {
    if (_terminated) return;
    _element = element;
    element
      // The sandbox is set before the document, and never allows the same origin.
      ..setAttribute('sandbox', 'allow-scripts')
      ..referrerPolicy = 'no-referrer'
      // The visual takes no input: no focus to be trapped in, and the wheel and the dialogs above it are PiFrame's.
      ..tabIndex = -1
      ..setAttribute('aria-hidden', 'true');
    element.style
      ..border = '0'
      ..display = 'block'
      ..width = '100%'
      ..height = '100%'
      ..pointerEvents = 'none'
      ..colorScheme = 'normal';
    element
      ..addEventListener('load', _load.toJS)
      ..srcdoc = visualFrameDocument.toJS;
  }

  void _load(web.Event _) {
    if (_terminated) return;
    final target = _element?.contentWindow;
    if (_loaded || target == null) return link.exited();
    _loaded = true;
    final channel = _channel = web.MessageChannel();
    channel.port1.onmessage = ((web.MessageEvent event) {
      final data = event.data;
      link.receive(data != null && data.isA<JSString>() ? (data as JSString).toDart : '');
    }).toJS;
    // The origin of the frame is opaque, so no address can name it. Only the port is sent.
    target.postMessage('piframe-visual'.toJS, '*'.toJS, [channel.port2].toJS);
  }

  /// Removing the element ends the worker with it, whatever it is doing.
  Future<void> _terminate() async {
    _terminated = true;
    _channel?.port1.close();
    _element?.remove();
    _element = null;
  }
}

/// What the check of this browser found: whether its engine was tested, whether the page's policy refuses to load a
/// frame, and whether a frame and its worker are confined and can draw.
Future<({bool engine, bool policy, bool worker})> inspectWebVisualSandbox() async {
  final body = web.document.body;
  return (
    engine: isTestedVisualBrowser(web.window.navigator.userAgent),
    policy: body != null && await _refusesFrameNavigation(body),
    worker: body != null && await _passesCheck(body),
  );
}

/// The web backend if this browser is one that was tested and passes its check now, else null.
Future<VisualSandboxBackend?> verifiedWebVisualSandbox() async {
  // Nothing is mounted in an engine nobody tested.
  if (!isTestedVisualBrowser(web.window.navigator.userAgent)) return null;
  final found = await inspectWebVisualSandbox();
  return found.policy && found.worker ? const WebVisualSandbox() : null;
}

/// Whether the page was served with a policy that refuses to load an address in a frame (`frame-src 'none'`).
Future<bool> _refusesFrameNavigation(web.Element body) async {
  final refused = Completer<bool>();
  void answer(bool value) {
    if (!refused.isCompleted) refused.complete(value);
  }

  final listener = ((web.SecurityPolicyViolationEvent event) {
    if (event.effectiveDirective.startsWith('frame-src')) answer(true);
  }).toJS;
  web.document.addEventListener('securitypolicyviolation', listener);
  final frame = web.HTMLIFrameElement()
    ..setAttribute('sandbox', '')
    ..style.visibility = 'hidden'
    ..src = 'data:text/html,';
  final deadline = Timer(_policyTimeout, () => answer(false));
  body.append(frame);
  final result = await refused.future;
  deadline.cancel();
  web.document.removeEventListener('securitypolicyviolation', listener);
  frame.remove();
  return result;
}

Future<bool> _passesCheck(web.Element body) async {
  final session = VisualSandboxSession(
    WebVisualSandbox(attachTo: body),
    const VisualStart(kind: VisualKind.canvas, source: _checkScript, data: {}, theme: {}, width: 8, height: 8),
  );
  final settled = Completer<bool>();
  session.addListener(() {
    if (!settled.isCompleted && session.phase != VisualSandboxPhase.starting) {
      settled.complete(session.phase == VisualSandboxPhase.running);
    }
  });
  unawaited(session.open());
  final passed = await settled.future;
  session.dispose();
  return passed;
}
