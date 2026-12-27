import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';

import '../../domain/session/native_surface_port.dart';
import 'visual_libraries.dart';
import 'visual_sandbox.dart';

/// How long the helper has to end by itself before it is killed; its Job Object takes the browser with it either way.
const _closeTimeout = Duration(seconds: 3);
const _snapshotTimeout = Duration(seconds: 1);

/// The helper's own folder next to the app, so that its WebView2 files never mix with a plugin's.
const surfaceHostFolder = 'surface_host';
const surfaceHostExecutable = 'PiFrameSurfaceHost.exe';

/// One helper process: a command per line in, an event per line out.
abstract interface class SurfaceHostProcess {
  /// Ends when the process does.
  Stream<String> get lines;

  void send(String line);

  /// Ends the process and everything it started.
  Future<void> close();
}

typedef SurfaceHostLauncher = Future<SurfaceHostProcess> Function(List<String> args);

/// Starts the shipped helper with a minimal environment, so that no `WEBVIEW2_*` variable or secret of the app's
/// reaches the browser that runs a visual.
SurfaceHostLauncher surfaceHostLauncher(String executable) => (args) async {
  final process = await Process.start(
    executable,
    args,
    includeParentEnvironment: false,
    environment: {
      for (final name in const [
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
  return _SystemHostProcess(process);
};

class _SystemHostProcess implements SurfaceHostProcess {
  _SystemHostProcess(this._process) {
    unawaited(_process.stderr.drain<void>());
    // Writing to a process that already ended is not an error here: its lines end too.
    unawaited(_process.stdin.done.then<void>((_) {}, onError: (Object _) {}));
  }

  final Process _process;

  @override
  late final Stream<String> lines = _process.stdout
      .transform(const Utf8Decoder(allowMalformed: true))
      .transform(const LineSplitter());

  @override
  void send(String line) => _process.stdin.add(utf8.encode('$line\n'));

  @override
  Future<void> close() async {
    try {
      await _process.stdin.close().timeout(_closeTimeout);
      await _process.exitCode.timeout(_closeTimeout);
    } catch (_) {
      _process.kill(ProcessSignal.sigkill);
    }
  }
}

/// Runs a visual in a WebView2 window of its own helper process (ADR 0032). It is registered only after the self-test
/// passed for [runtime].
class WindowsVisualSandbox implements VisualSandboxBackend {
  WindowsVisualSandbox({
    required this.launch,
    required this.runtime,
    required this.parentPid,
    required this.view,
    required this.onRuntimeChanged,
    this.loadLibraries = loadVisualLibraries,
  });

  final VisualLibraryLoader loadLibraries;

  final SurfaceHostLauncher launch;
  final String runtime;
  final int parentPid;
  final Widget Function(NativeSurfacePort surface, String label) view;

  /// The WebView2 Runtime is no longer the one the self-test passed on.
  final VoidCallback onRuntimeChanged;

  @override
  Future<VisualSandboxChannel> start(VisualStart start) async {
    final libraries = await loadLibraries(start.libraries);
    if (start.abandoned?.call() ?? false) throw StateError('The visual was left before it started.');
    final process = await launch(['--flutter-parent', '$parentPid', '--expect-runtime', runtime]);
    return _WindowsVisualChannel(this, process, start, libraries);
  }
}

class _WindowsVisualChannel implements VisualSandboxChannel, NativeSurfacePort {
  _WindowsVisualChannel(this._backend, this._process, this._start, List<String> libraries) {
    _subscription = _process.lines.listen(_receive, onError: (Object _) => _end(), onDone: _end);
    final program = {
      'kind': _start.kind.name,
      'source': _start.source,
      'title': _start.label,
      if (libraries.isNotEmpty) 'libraries': libraries,
    };
    _process.send('load ${jsonEncode(program)}');
  }

  final WindowsVisualSandbox _backend;
  final SurfaceHostProcess _process;
  final VisualStart _start;
  late final StreamSubscription<String> _subscription;
  final _messages = StreamController<String>();
  final _events = StreamController<NativeSurfaceEvent>.broadcast();
  final _queued = <String>[];
  Completer<Uint8List?>? _snapshot;
  var _loaded = false;
  var _over = false;

  @override
  Stream<String> get messages => _messages.stream;

  @override
  Stream<NativeSurfaceEvent> get events => _events.stream;

  @override
  late final Widget view = _backend.view(this, _start.label);

  @override
  void send(String message) {
    if (_loaded) return _command('post $message');
    _queued.add(message);
  }

  @override
  void place({required int x, required int y, required int width, required int height, required double scale}) =>
      _command('bounds $x $y $width $height $scale');

  @override
  void hide() => _command('hide');

  @override
  void focus({required bool backwards}) => _command('focus ${backwards ? 'previous' : 'next'}');

  @override
  Future<Uint8List?> snapshot() async {
    if (_over || !_loaded) return null;
    final pending = _snapshot ??= Completer<Uint8List?>();
    _command('snapshot');
    return pending.future.timeout(_snapshotTimeout, onTimeout: () => null);
  }

  void _command(String line) {
    if (!_over) _process.send(line);
  }

  /// The helper's lines. Only `message` carries the visual's own words.
  void _receive(String line) {
    if (_over) return;
    final split = line.indexOf(RegExp('[ =]'));
    final name = split < 0 ? line : line.substring(0, split);
    final value = split < 0 ? '' : line.substring(split + 1);
    switch (name) {
      case 'loaded':
        _loaded = true;
        _command(
          'post ${jsonEncode({'type': 'start', 'width': _start.width, 'height': _start.height, 'theme': _start.theme, 'data': _start.data, 'state': ?_start.state})}',
        );
        _queued.forEach(send);
        _queued.clear();
      case 'message':
        _messages.add(_text(value));
      case 'focus':
        _events.add(NativeSurfaceFocusLeft(value == 'escape' ? null : value == 'previous'));
      case 'wheel':
        final delta = double.tryParse(value);
        if (delta != null && delta.isFinite) _events.add(NativeSurfaceWheel(delta));
      case 'snapshot':
        _finishSnapshot(value);
      case 'gone':
        if (value == 'runtime-changed') _backend.onRuntimeChanged();
        _end();
    }
  }

  /// The visual's message, or the empty text, which the session refuses.
  String _text(String encoded) {
    try {
      final decoded = jsonDecode(encoded);
      return decoded is String ? decoded : '';
    } on FormatException {
      return '';
    }
  }

  void _finishSnapshot(String? value) {
    Uint8List? image;
    try {
      if (value != null) image = base64Decode(value);
    } on FormatException {
      image = null;
    }
    _snapshot?.complete(image);
    _snapshot = null;
  }

  void _end() {
    if (_over) return;
    _over = true;
    _finishSnapshot(null);
    unawaited(_messages.close());
  }

  @override
  Future<void> stop() async {
    _end();
    await _subscription.cancel();
    await _events.close();
    await _process.close();
  }
}
