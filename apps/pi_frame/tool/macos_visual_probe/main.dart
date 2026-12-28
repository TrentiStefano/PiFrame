// The WKWebView prototype of tools/surface_macos inside the running macOS app, behind the app's own sandbox interface.
// tools/surface_macos/preview.sh builds it with the prototype's native code added; nothing here is part of PiFrame.
// It writes where its controls are and what happened to standard output, for tools/surface_macos/test/preview.mjs.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame/data/surfaces/visual_sandbox.dart';
import 'package:pi_frame/domain/session/surface_visual.dart';
import 'package:window_manager/window_manager.dart';

const _channel = MethodChannel('piframe/macos_visual_probe');
const _width = 520.0;
const _height = 220.0;
const _theme = {
  true: {
    'dark': true,
    'background': '#1c2432',
    'text': '#f8fafc',
    'muted': '#94a3b8',
    'accent': '#5f9fc5',
    'border': '#2e3c53',
  },
  false: {
    'dark': false,
    'background': '#ffffff',
    'text': '#0f172a',
    'muted': '#64748b',
    'accent': '#2f6f95',
    'border': '#d3dae4',
  },
};
const _fallback =
    '20 incoming requests. The worker processes 4 per step, leaving 16 waiting. '
    'Raising capacity lowers the backlog.';

/// A document: what the reader does in it stays in it. What it keeps shows here that the input and the theme arrived.
const _queue = '''
<!doctype html>
<style>body { margin: 20px; font: 16px system-ui } input { width: 100%; margin: 8px 0 16px; box-sizing: border-box }
#note { float: right; width: 160px; margin: 0 }</style>
<input id="note" aria-label="Note">
<label>Requests processed <output id="done">4</output><input id="capacity" type="range" min="0" max="20" value="4"></label>
<output id="waiting">16</output> requests waiting
<script>
  const keep = () => postMessage({ type: 'state', state: {
    value: capacity.valueAsNumber, note: note.value, background: getComputedStyle(document.documentElement).backgroundColor } });
  note.oninput = keep;
  capacity.oninput = () => {
    done.value = capacity.value;
    waiting.value = 20 - capacity.valueAsNumber;
    keep();
  };
  onmessage = ({ data: message }) => {
    if (message.type === 'theme') return void requestAnimationFrame(keep);
    if (message.type !== 'start') return;
    capacity.style.accentColor = message.theme.accent;
    postMessage({ type: 'ready' });
  };
</script>''';

/// A drawing in a worker, which counts its frames.
const _orbit = '''
onmessage = ({ data: message }) => {
  if (message.type !== 'start') return;
  const context = message.canvas.getContext('2d');
  let frames = 0;
  const draw = (time) => {
    const angle = time / 600;
    context.clearRect(0, 0, message.canvas.width, message.canvas.height);
    context.fillStyle = message.theme.accent;
    context.beginPath();
    context.arc(message.width / 2 + 70 * Math.cos(angle), message.height / 2 + 70 * Math.sin(angle), 14, 0, 7);
    context.fill();
    if (++frames % 60 === 0) postMessage({ type: 'state', state: { frames } });
    requestAnimationFrame(draw);
  };
  requestAnimationFrame(draw);
  postMessage({ type: 'ready' });
};''';

const _hang =
    "<!doctype html><script>onmessage = () => { postMessage({ type: 'ready' }); setTimeout(() => { for (;;); }, 300); };</script>";

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await windowManager.ensureInitialized();
  await windowManager.setTitle('PiFrame macOS surface prototype');
  await windowManager.setSize(const Size(700, 520));
  await windowManager.center();
  runApp(const _Preview());
}

void _tell(String event, Map<String, Object?> more) => stdout.writeln('PROBE ${jsonEncode({'event': event, ...more})}');

/// The prototype as a backend of the shared interface: the visual runs in a view of the app's own window.
class _MacVisualSandbox implements VisualSandboxBackend {
  _MacVisualSandbox() {
    _channel.setMethodCallHandler((call) async {
      final values = (call.arguments as Map).cast<String, Object?>();
      final channel = _running[values['id']];
      switch (call.method) {
        case 'message':
          channel?._messages.add(values['text']! as String);
        case 'gone':
          _tell('gone', {'reason': values['reason']});
          await channel?._messages.close();
      }
    });
  }

  final _running = <int, _MacVisualChannel>{};
  var _last = 0;

  @override
  Future<VisualSandboxChannel> start(VisualStart start) async {
    final id = ++_last;
    final channel = _running[id] = _MacVisualChannel(id, () => _running.remove(id));
    await _channel.invokeMethod<void>('start', {
      'id': id,
      'kind': start.kind.name,
      'source': start.source,
      'width': start.width,
      'height': start.height,
    });
    channel.send(
      jsonEncode({
        'type': 'start',
        'width': start.width,
        'height': start.height,
        'theme': start.theme,
        'data': start.data,
      }),
    );
    return channel;
  }
}

class _MacVisualChannel implements VisualSandboxChannel {
  _MacVisualChannel(this._id, this._forget);

  final int _id;
  final VoidCallback _forget;
  final _messages = StreamController<String>();

  @override
  Stream<String> get messages => _messages.stream;

  @override
  void send(String message) => unawaited(_channel.invokeMethod<void>('send', {'id': _id, 'message': message}));

  @override
  late final Widget view = AppKitView(
    key: ValueKey(_id),
    viewType: 'piframe/macos_visual_probe',
    creationParams: _id,
    creationParamsCodec: const StandardMessageCodec(),
  );

  @override
  Future<void> stop() async {
    _forget();
    await _channel.invokeMethod<void>('stop', {'id': _id});
  }
}

class _Preview extends StatefulWidget {
  const _Preview();

  @override
  State<_Preview> createState() => _PreviewState();
}

class _PreviewState extends State<_Preview> with SingleTickerProviderStateMixin {
  final _backend = _MacVisualSandbox();
  final _keys = {
    for (final name in ['visual', 'simulation', 'drawing', 'hang', 'stop', 'theme', 'cover', 'covered'])
      name: GlobalKey(),
  };
  VisualSandboxSession? _session;
  Map<String, dynamic>? _kept;
  var _dark = true;
  var _cover = false;
  var _pressed = 0;
  Duration? _lastFrame;
  var _longestGap = 0;
  late final Ticker _ticker;

  @override
  void initState() {
    super.initState();
    // Frames are drawn all the time, so that a gap shows that a visual held the app.
    _ticker = createTicker((elapsed) {
      final last = _lastFrame;
      _lastFrame = elapsed;
      if (last != null && (elapsed - last).inMilliseconds > _longestGap) _longestGap = (elapsed - last).inMilliseconds;
    });
    unawaited(_ticker.start());
  }

  @override
  void dispose() {
    _ticker.dispose();
    _session?.dispose();
    super.dispose();
  }

  void _run(VisualKind kind, String source) {
    _session?.dispose();
    _kept = null;
    _longestGap = 0;
    final session = VisualSandboxSession(
      _backend,
      VisualStart(kind: kind, source: source, data: const {}, theme: _theme[_dark]!, width: _width, height: _height),
      onState: (state) => setState(() => _kept = state),
    );
    session.addListener(() => setState(() {}));
    setState(() => _session = session);
    unawaited(session.open());
  }

  Future<void> _report() async {
    final window = await windowManager.getPosition();
    final places = <String, List<double>>{};
    for (final MapEntry(:key, :value) in _keys.entries) {
      final box = value.currentContext?.findRenderObject();
      if (box is! RenderBox || !box.hasSize) continue;
      final at = box.localToGlobal(Offset.zero) + window;
      places[key] = [at.dx, at.dy, box.size.width, box.size.height];
    }
    _tell('state', {
      'phase': _session?.phase.name,
      'failure': _session?.failure?.name,
      'kept': _kept,
      'pressed': _pressed,
      'longestGapMs': _longestGap,
      'places': places,
    });
  }

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_report()));
    final session = _session;
    Widget button(String name, String label, VoidCallback onPressed) =>
        FilledButton(key: _keys[name], onPressed: onPressed, child: Text(label));
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(brightness: _dark ? Brightness.dark : Brightness.light),
      home: Scaffold(
        body: Padding(
          padding: const EdgeInsets.fromLTRB(24, 56, 24, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 16,
            children: [
              const Text('Generated surface prototype'),
              SizedBox(
                key: _keys['visual'],
                width: _width,
                height: _height,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (session?.view case final view?) view else const Center(child: Text(_fallback)),
                    if (_cover)
                      Align(
                        alignment: Alignment.centerRight,
                        child: Card(
                          child: TextButton(
                            key: _keys['covered'],
                            onPressed: () => setState(() => _pressed++),
                            child: Text('A PiFrame menu above the visual, pressed $_pressed times'),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Text(
                'Visual: ${session?.phase.name ?? 'none'} ${session?.failure?.name ?? ''}  Keeps: ${jsonEncode(_kept)}',
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  button('simulation', 'Run simulation', () => _run(VisualKind.document, _queue)),
                  button('drawing', 'Run drawing', () => _run(VisualKind.canvas, _orbit)),
                  button('hang', 'Endless loop', () => _run(VisualKind.document, _hang)),
                  button('stop', 'Stop', () => setState(() => _session?.stop())),
                  button('theme', _dark ? 'Light theme' : 'Dark theme', () {
                    setState(() => _dark = !_dark);
                    _session?.updateTheme(_theme[_dark]!);
                  }),
                  button('cover', _cover ? 'Hide menu' : 'Show menu', () => setState(() => _cover = !_cover)),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
