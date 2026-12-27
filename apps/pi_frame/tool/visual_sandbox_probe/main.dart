// The product's web sandbox on a page of its own, for the browser checks (tools/generated-surface-web/product-check.mjs,
// through `window.pfProbe`) and for the check on an iPhone, by hand. It bypasses the registry, which never runs a
// visual on an iPhone: nothing here is part of PiFrame.
import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame/data/surfaces/visual_sandbox.dart';
import 'package:pi_frame/data/surfaces/web_visual_sandbox_html.dart';
import 'package:pi_frame/domain/session/surface_visual.dart';
import 'package:pi_frame/features/transcript/visual_canvas_input.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

const _settle = Duration(seconds: 1);
const _height = 240.0;
const _width = 320.0;

/// A dot circling in a worker: it shows that drawing from the worker works, and follows the theme.
const _orbit = '''
onmessage = ({ data: message }) => {
  if (message.type === 'theme') return void (self.theme = message.theme);
  if (message.type !== 'start') return;
  const context = message.canvas.getContext('2d');
  self.theme = message.theme;
  let frames = 0;
  const draw = (time) => {
    const angle = time / 600;
    context.clearRect(0, 0, message.width, message.height);
    context.fillStyle = self.theme.accent;
    context.beginPath();
    context.arc(message.width / 2 + 70 * Math.cos(angle), message.height / 2 + 70 * Math.sin(angle), 14, 0, 7);
    context.fill();
    context.fillStyle = self.theme.text;
    context.font = '16px system-ui';
    context.fillText('frame ' + ++frames + ' drawn by the worker', 8, 20);
    requestAnimationFrame(draw);
  };
  requestAnimationFrame(draw);
  postMessage({ type: 'ready' });
};
''';

/// Draws where the finger or mouse was, names what arrived, and suggests an action on a tap: the check of a canvas's
/// input by hand (README of the web prototype).
const _touch = '''
onmessage = ({ data: message }) => {
  if (message.type !== 'start') return;
  const context = message.canvas.getContext('2d');
  const count = { down: 0, move: 0, up: 0, cancel: 0 };
  let at = null;
  const draw = (last) => {
    context.clearRect(0, 0, message.width, message.height);
    context.fillStyle = message.theme.text;
    context.font = '16px system-ui';
    context.fillText('Tap or drag here. Last: ' + last, 8, 20);
    context.fillText(Object.entries(count).map(([k, v]) => k + ' ' + v).join(', '), 8, 44);
    context.strokeStyle = message.theme.accent;
    context.strokeRect(1, 1, message.width - 2, message.height - 2);
    if (at) {
      context.fillStyle = message.theme.accent;
      context.fillRect(at.x - 5, at.y - 5, 10, 10);
    }
  };
  onmessage = ({ data: input }) => {
    if (input.type === 'key') return draw('key ' + input.key);
    if (input.type !== 'pointer') return;
    count[input.phase]++;
    at = input;
    draw(input.phase + ' ' + input.x + ',' + input.y);
    if (input.phase === 'up')
      postMessage({ type: 'propose', label: 'Tapped point', message: 'Look at this point.', values: { x: input.x, y: input.y } });
  };
  draw('nothing yet');
  postMessage({ type: 'ready' });
};
''';

/// Scripts that go wrong once they are running.
const _runaways = {
  'Endless loop': 'setTimeout(() => { for (;;) {} }, 500);',
  'Message flood': 'setTimeout(() => { for (;;) postMessage({ type: "ready" }); }, 500);',
  'Allocation loop': '''
setTimeout(() => {
  const held = [];
  for (let used = 0; used < 300; used += 20) held.push(new Uint8Array(20 * 1048576).fill(1));
  for (;;) {}
}, 500);''',
};

/// One visual per library a canvas may name, to check by hand that each loads and draws in a browser or on a phone.
/// Each reports ready only after its first drawing, so "running" means the library worked.
const _libraryVisuals = <String, (VisualLibrary, String)>{
  'Run D3': (
    VisualLibrary.d3,
    """
onmessage = ({ data: message }) => {
  if (message.type !== 'start') return;
  const context = message.canvas.getContext('2d');
  const values = [3, 5, 9, 14, 22, 17, 26];
  const x = d3.scaleLinear([0, values.length - 1], [20, message.width - 20]);
  const y = d3.scaleLinear([0, d3.max(values)], [message.height - 20, 40]);
  context.strokeStyle = message.theme.accent;
  context.lineWidth = 3;
  context.beginPath();
  d3.line((value, i) => x(i), (value) => y(value)).context(context)(values);
  context.stroke();
  context.fillStyle = message.theme.text;
  context.font = '16px system-ui';
  context.fillText('a rising line drawn with D3', 8, 20);
  postMessage({ type: 'ready' });
};
""",
  ),
  'Run Chart.js': (
    VisualLibrary.chartjs,
    """
onmessage = ({ data: message }) => {
  if (message.type !== 'start') return;
  Chart.defaults.color = message.theme.text;
  new Chart(message.canvas, {
    type: 'bar',
    data: { labels: ['Mon', 'Tue', 'Wed'], datasets: [{ label: 'Chart.js bars', data: [12, 19, 31],
      backgroundColor: message.theme.accent }] },
    options: { responsive: false, animation: false, devicePixelRatio: 1 }
  });
  postMessage({ type: 'ready' });
};
""",
  ),
  'Run Three.js': (
    VisualLibrary.three,
    """
onmessage = ({ data: message }) => {
  if (message.type !== 'start') return;
  const renderer = new THREE.WebGLRenderer({ canvas: message.canvas, antialias: true });
  renderer.setSize(message.width, message.height, false);
  renderer.setClearColor(message.theme.background);
  const scene = new THREE.Scene();
  const camera = new THREE.PerspectiveCamera(50, message.width / message.height);
  camera.position.z = 5;
  const cube = new THREE.Mesh(new THREE.BoxGeometry(2, 2, 2), new THREE.MeshNormalMaterial());
  scene.add(cube);
  // It turns by itself until a drag takes over.
  let held = false;
  let last = null;
  onmessage = ({ data: input }) => {
    if (input.type !== 'pointer') return;
    if (input.phase === 'down') last = input;
    else if (input.phase !== 'move') last = null;
    else if (last) {
      held = true;
      cube.rotation.x += (input.y - last.y) / 100;
      cube.rotation.y += (input.x - last.x) / 100;
      last = input;
    }
  };
  renderer.setAnimationLoop((time) => {
    if (!held) cube.rotation.set(time / 1500, time / 1000, 0);
    renderer.render(scene, camera);
  });
  renderer.render(scene, camera);
  postMessage({ type: 'ready' });
};
""",
  ),
};

const _theme = {
  false: {'dark': false, 'background': '#ffffff', 'text': '#111111', 'accent': '#14597a'},
  true: {'dark': true, 'background': '#111111', 'text': '#eeeeee', 'accent': '#8ed4f3'},
};

/// Keeps what the frame said, which the session does not.
class _Recording implements VisualSandboxBackend, VisualSandboxChannel, InputFromPiFrame {
  final said = <String>[];
  late VisualSandboxChannel _channel;

  @override
  Future<VisualSandboxChannel> start(VisualStart start) async {
    _channel = await const WebVisualSandbox().start(start);
    return this;
  }

  @override
  Stream<String> get messages => _channel.messages.map((message) {
    if (said.length < 100) said.add(message);
    return message;
  });

  @override
  void send(String message) => _channel.send(message);

  @override
  Widget get view => _channel.view;

  @override
  Future<void> stop() => _channel.stop();
}

void main() => runApp(
  MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: ThemeData(extensions: [FrameTokens.light]),
    home: const Scaffold(body: SafeArea(child: _Probe())),
  ),
);

class _Probe extends StatefulWidget {
  const _Probe();

  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> with SingleTickerProviderStateMixin {
  VisualSandboxSession? _session;
  _Recording? _recording;
  var _dark = false;
  var _check = 'not checked';
  final _clock = Stopwatch()..start();
  var _startedAt = 0;
  int? _failedAfter;
  Duration? _lastFrame;
  var _longestGap = 0;

  Timer? _quiet;

  /// While a visual runs, and a moment longer, frames are drawn all the time, so that a gap between two shows that
  /// something held the page's thread. Then the page is idle, and whatever still uses the processor is left over.
  late final Ticker _ticker = createTicker((elapsed) {
    final last = _lastFrame;
    _lastFrame = elapsed;
    if (last == null) return;
    final gap = (elapsed - last).inMilliseconds;
    if (gap > _longestGap) setState(() => _longestGap = gap);
  });

  @override
  void initState() {
    super.initState();
    final probe = JSObject()
      ..['run'] = ((JSString source, JSString data, JSString libraries) {
        final names = [for (final name in jsonDecode(libraries.toDart) as List) name as String];
        _run(source.toDart, data.toDart, [for (final name in names) VisualLibrary.values.byName(name)]);
      }).toJS
      ..['stop'] = (() => _stop()).toJS
      ..['pause'] = ((JSBoolean paused) => _session?.paused = paused.toDart).toJS
      ..['status'] = (() => jsonEncode(_status()).toJS).toJS
      ..['inspect'] = (() => _inspect().then((found) => found.toJS).toJS).toJS;
    globalContext['pfProbe'] = probe;
  }

  @override
  void dispose() {
    _quiet?.cancel();
    _ticker.dispose();
    _session?.dispose();
    super.dispose();
  }

  Map<String, Object?> _status() => {
    'phase': _session?.phase.name,
    'failure': _session?.failure?.name,
    'failedAfterMs': _failedAfter,
    'longestGapMs': _longestGap,
    'said': _recording?.said ?? const <String>[],
  };

  Future<String> _inspect() async {
    final found = await inspectWebVisualSandbox();
    final result = {'engine': found.engine, 'policy': found.policy, 'worker': found.worker};
    setState(() => _check = result.entries.map((e) => '${e.key}: ${e.value ? 'yes' : 'NO'}').join(', '));
    return jsonEncode(result);
  }

  void _stop() {
    _quiet?.cancel();
    _ticker.stop();
    _session?.dispose();
    setState(() {
      _session = null;
      _recording = null;
    });
  }

  void _run(String source, String data, [List<VisualLibrary> libraries = const []]) {
    _stop();
    final recording = _Recording();
    final session = VisualSandboxSession(
      recording,
      VisualStart(
        kind: VisualKind.canvas,
        source: source,
        data: jsonDecode(data) as Map<String, dynamic>,
        theme: _theme[_dark]!,
        width: _width,
        height: _height,
        libraries: libraries,
      ),
    );
    session.addListener(() {
      if (session.failure != null) {
        _failedAfter ??= _clock.elapsedMilliseconds - _startedAt;
        _quiet ??= Timer(_settle, () {
          _ticker.stop();
          setState(() {});
        });
      }
      setState(() {});
    });
    _startedAt = _clock.elapsedMilliseconds;
    _failedAfter = null;
    _longestGap = 0;
    _lastFrame = null;
    _quiet = null;
    unawaited(_ticker.start());
    setState(() {
      _recording = recording;
      _session = session;
    });
    unawaited(session.open());
  }

  @override
  Widget build(BuildContext context) {
    Widget button(String label, VoidCallback onPressed) => FilledButton(onPressed: onPressed, child: Text(label));
    final session = _session;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text('PiFrame custom visual: sandbox check'),
        Text('Browser check: $_check'),
        Text(
          'Visual: ${session?.phase.name ?? 'none'}'
          '${session?.failure == null ? '' : ' (${session!.failure!.name} after $_failedAfter ms)'}',
        ),
        Text('Longest gap between page frames: $_longestGap ms'),
        // PiFrame shows a proposal in its own row and only its confirmation sends; this page only shows it arrived.
        Text(
          'Proposal: ${switch (session?.proposal) {
            null => 'none',
            final p => '${p.label} ${jsonEncode(p.values)}',
          }}',
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            button('Check browser', () => unawaited(_inspect())),
            button('Run orbit', () => _run(_orbit, '{}')),
            button('Run touch and proposal', () => _run(_touch, '{}')),
            for (final MapEntry(:key, value: (library, source)) in _libraryVisuals.entries)
              button(key, () => _run(source, '{}', [library])),
            button('Switch theme', () {
              setState(() => _dark = !_dark);
              _session?.updateTheme(_theme[_dark]!);
            }),
            for (final MapEntry(:key, :value) in _runaways.entries)
              button(key, () => _run('$value\npostMessage({ type: "ready" });', '{}')),
            button('Stop', _stop),
          ],
        ),
        const SizedBox(height: 16),
        if (session?.view case final view?)
          SizedBox(
            height: _height,
            width: _width,
            // As the card does: PiFrame relays the input of the canvas. The view must not move in the tree, or the
            // frame loads again.
            child: VisualCanvasInput(session: session!, label: 'probe', child: view),
          ),
        const SizedBox(height: 16),
        if (_ticker.isActive) const LinearProgressIndicator(),
        // Room to scroll, to see where the wheel and a finger go.
        const SizedBox(height: 1000),
      ],
    );
  }
}
