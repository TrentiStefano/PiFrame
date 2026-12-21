import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

const _helper = String.fromEnvironment('SURFACE_PROBE_EXE');
const _stopDeadline = Duration(seconds: 2);
const _fallback =
    '20 incoming requests. The worker processes 4 per step, leaving 16 '
    'waiting. Raising capacity lowers the backlog.';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await windowManager.ensureInitialized();
  await windowManager.setTitle('PiFrame Windows surface prototype');
  await windowManager.setMinimumSize(const Size(540, 420));
  await windowManager.setSize(const Size(660, 480));
  runApp(const _Preview());
}

class _Preview extends StatefulWidget {
  const _Preview();

  @override
  State<_Preview> createState() => _PreviewState();
}

class _PreviewState extends State<_Preview> with WindowListener {
  final _canvas = GlobalKey();
  Process? _renderer;
  bool _starting = false;
  bool _ready = false;
  bool _light = false;
  String? _summary;

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    final renderer = _renderer;
    if (renderer != null) unawaited(_stop(renderer));
    super.dispose();
  }

  @override
  void onWindowResize() => _positionSurface();

  @override
  void onWindowClose() {
    final renderer = _renderer;
    if (renderer != null) unawaited(_stop(renderer));
  }

  Future<void> _open() async {
    setState(() {
      _starting = true;
      _summary = null;
    });
    try {
      final renderer = await Process.start(
        _helper,
        ['--flutter-parent', '$pid', if (_light) '--light'],
        includeParentEnvironment: false,
        environment: {
          for (final name in [
            'SystemRoot',
            'SystemDrive',
            'TEMP',
            'TMP',
            'USERPROFILE',
            'LOCALAPPDATA',
            'APPDATA',
            'ProgramFiles',
            'ProgramFiles(x86)',
          ])
            if (Platform.environment[name] case final String value) name: value,
        },
      );
      unawaited(renderer.stderr.drain<void>());
      if (!mounted) {
        await _stop(renderer);
        return;
      }
      _renderer = renderer;
      unawaited(renderer.stdin.done.then<void>((_) {}, onError: (Object _) {}));
      renderer.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(_receive);
      unawaited(
        renderer.exitCode.then((_) {
          if (mounted && identical(_renderer, renderer)) {
            setState(() {
              _renderer = null;
              _starting = false;
              _ready = false;
              _summary = null;
            });
          }
        }),
      );
    } on ProcessException {
      if (mounted) setState(() => _starting = false);
    }
  }

  void _receive(String line) {
    if (!mounted || _renderer == null) return;
    if (line == 'status=ready') {
      setState(() {
        _ready = true;
        _starting = false;
      });
      _positionSurface();
      return;
    }
    final value = RegExp(r'^value=(\d{1,2}) backlog=(\d{1,2})$')
        .firstMatch(line);
    if (value != null) {
      setState(() {
        _summary = '${value[1]} processed · ${value[2]} waiting';
      });
    }
  }

  void _positionSurface() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final canvasContext = _canvas.currentContext;
      final canvas = canvasContext?.findRenderObject();
      final renderer = _renderer;
      if (!_ready ||
          renderer == null ||
          canvasContext == null ||
          canvas is! RenderBox ||
          !canvas.hasSize) {
        return;
      }
      final scale = View.of(canvasContext).devicePixelRatio;
      final origin = canvas.localToGlobal(Offset.zero) * scale;
      final size = canvas.size * scale;
      renderer.stdin.writeln(
        'bounds ${origin.dx.round()} ${origin.dy.round()} '
        '${size.width.round()} ${size.height.round()}',
      );
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> _stop(Process renderer) async {
    await renderer.stdin.close();
    try {
      await renderer.exitCode.timeout(_stopDeadline);
    } on TimeoutException {
      renderer.kill(ProcessSignal.sigkill);
    }
  }

  void _toggleTheme() {
    setState(() => _light = !_light);
    _renderer?.stdin.writeln(_light ? 'theme light' : 'theme dark');
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      colorSchemeSeed: const Color(0xff5f9fc5),
      brightness: _light ? Brightness.light : Brightness.dark,
      fontFamily: 'Inter',
    ),
    home: Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 524),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Generated surface prototype',
                  style: (_light ? ThemeData.light() : ThemeData.dark())
                      .textTheme
                      .headlineSmall,
                ),
                const SizedBox(height: 12),
                Container(
                  key: _canvas,
                  padding: const EdgeInsets.all(20),
                  height: 224,
                  alignment: Alignment.centerLeft,
                  decoration: BoxDecoration(
                    border: Border.all(
                      color: _light
                          ? const Color(0xffd3dae4)
                          : const Color(0xff2e3c53),
                    ),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(_starting ? 'Starting WebView2…' : _fallback),
                ),
                const SizedBox(height: 12),
                Text(
                  _summary ??
                      (_ready
                          ? 'Use the slider to adjust capacity.'
                          : 'Text fallback'),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 12,
                  children: [
                    FilledButton(
                      onPressed: _starting || _renderer != null ? null : _open,
                      child: const Text('Run local simulation'),
                    ),
                    OutlinedButton(
                      onPressed: _ready
                          ? () => unawaited(_stop(_renderer!))
                          : null,
                      child: const Text('Stop simulation'),
                    ),
                    TextButton(
                      onPressed: _toggleTheme,
                      child: Text(_light ? 'Dark theme' : 'Light theme'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
