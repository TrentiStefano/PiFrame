import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';

import '../../domain/session/surface_visual.dart';

/// How long a renderer has to say `ready` before the fallback takes its place.
const visualReadyTimeout = Duration(seconds: 5);
const maxVisualMessageBytes = 16 * 1024;
const maxVisualMessagesPerSecond = 30;
const _messageWindow = Duration(seconds: 1);
const _maxErrorLength = 500;

/// Everything a visual is given: no session, file, credential or other surface.
class VisualStart {
  const VisualStart({
    required this.kind,
    required this.source,
    required this.data,
    required this.theme,
    required this.width,
    required this.height,
    this.label = '',
    this.libraries = const [],
    this.abandoned,
  });

  final VisualKind kind;
  final String source;
  final Map<String, dynamic> data;
  final Map<String, Object> theme;
  final double width;
  final double height;

  /// What the renderer loads before the program, from the app's own assets (visual_libraries.dart).
  final List<VisualLibrary> libraries;

  /// Whether nobody waits for this renderer any more, for a backend that prepares before it starts a process.
  final bool Function()? abandoned;

  /// The visual's title, which names it to assistive technology. The visual is not given it.
  final String label;
}

/// One running renderer. It owns isolation, resource limits and termination; [VisualSandboxSession] owns the bridge.
abstract interface class VisualSandboxChannel {
  /// Text from the untrusted visual. The end of the stream means the renderer is gone.
  Stream<String> get messages;

  /// One JSON message to the visual.
  void send(String message);

  /// What the renderer draws. It is mounted while starting and painted only once ready, unless the channel is
  /// [PaintedWhileStarting].
  Widget get view;

  /// Terminates the renderer, whatever it is doing.
  Future<void> stop();
}

/// A channel whose renderer comes into being only once its view is painted, as a frame in a browser does. Its view
/// is painted while it starts, and shows nothing until the visual draws.
abstract interface class PaintedWhileStarting implements VisualSandboxChannel {}

/// An isolation backend of one platform. It is registered only once its isolation is verified there.
abstract interface class VisualSandboxBackend {
  Future<VisualSandboxChannel> start(VisualStart start);
}

enum VisualFailure { startFailed, noResponse, badMessage, messageTooLarge, tooManyMessages, reportedError, exited }

enum VisualSandboxPhase { starting, running, failed, stopped }

/// The restricted bridge of one visual. It accepts only `{"type":"ready"}` and `{"type":"error","message":...}`,
/// within a size and rate budget: there is no message that asks Pi or PiFrame to do anything. Anything else stops the
/// renderer for good.
class VisualSandboxSession extends ChangeNotifier {
  VisualSandboxSession(this._backend, this._start);

  final VisualSandboxBackend _backend;
  final VisualStart _start;
  VisualSandboxChannel? _channel;
  StreamSubscription<String>? _subscription;
  Timer? _deadline;
  Timer? _window;
  var _messages = 0;
  Map<String, Object>? _theme;
  Map<String, Object>? _size;

  var _phase = VisualSandboxPhase.starting;
  VisualSandboxPhase get phase => _phase;

  VisualFailure? _failure;
  VisualFailure? get failure => _failure;

  String? _diagnosis;

  /// What the program did wrong, as the daemon names it. Null when nothing failed, or when the device failed to
  /// start a renderer, which the program cannot repair.
  String? get diagnosis => _diagnosis;

  String? _errorText;

  /// The visual's own words with [diagnosis] `error`. Untrusted.
  String? get errorText => _errorText;

  /// Null before the backend has started and after the renderer is gone.
  Widget? get view => _channel?.view;

  bool get paintsWhileStarting => _channel is PaintedWhileStarting;

  bool get isOver => _phase == VisualSandboxPhase.failed || _phase == VisualSandboxPhase.stopped;

  Future<void> open() async {
    _deadline = Timer(visualReadyTimeout, () => _fail(VisualFailure.noResponse));
    final VisualSandboxChannel channel;
    try {
      channel = await _backend.start(_start);
    } catch (_) {
      _fail(VisualFailure.startFailed);
      return;
    }
    // Stopped or timed out while the backend was starting: a late renderer is never used.
    if (isOver) {
      unawaited(_close(channel));
      return;
    }
    _channel = channel;
    _subscription = channel.messages.listen(
      _receive,
      onError: (Object error) => _fail(error is VisualFailure ? error : VisualFailure.exited),
      onDone: () => _fail(VisualFailure.exited),
    );
    notifyListeners();
  }

  /// The theme the visual was last given.
  Map<String, Object> get theme => _theme ?? _start.theme;

  void updateTheme(Map<String, Object> theme) {
    _theme = theme;
    if (_phase == VisualSandboxPhase.running) _send({'type': 'theme', 'theme': theme});
  }

  /// A size that changes while starting is sent once the visual is ready.
  void resize(double width, double height) {
    final size = <String, Object>{'type': 'resize', 'width': width, 'height': height};
    if (_phase == VisualSandboxPhase.running) return _send(size);
    _size = size;
  }

  void stop() {
    if (isOver) return;
    _phase = VisualSandboxPhase.stopped;
    _end();
  }

  @override
  void dispose() {
    stop();
    super.dispose();
  }

  void _send(Map<String, Object> message) => _channel?.send(jsonEncode(message));

  void _receive(String message) {
    if (isOver) return;
    _window ??= Timer(_messageWindow, () {
      _window = null;
      _messages = 0;
    });
    if (++_messages > maxVisualMessagesPerSecond) return _fail(VisualFailure.tooManyMessages);
    // The length in UTF-16 units is a lower bound of the UTF-8 size, so a huge message is never encoded.
    if (message.length > maxVisualMessageBytes || utf8.encode(message).length > maxVisualMessageBytes) {
      return _fail(VisualFailure.messageTooLarge);
    }
    Object? decoded;
    try {
      decoded = jsonDecode(message);
    } on FormatException {
      decoded = null;
    }
    switch (decoded) {
      case {'type': 'ready'} when (decoded as Map).length == 1:
        _ready();
      case {'type': 'error', 'message': final String text}
          when (decoded as Map).length == 2 && text.length <= _maxErrorLength:
        _errorText = text;
        _fail(VisualFailure.reportedError);
      default:
        _fail(VisualFailure.badMessage);
    }
  }

  void _ready() {
    if (_phase != VisualSandboxPhase.starting) return;
    _deadline?.cancel();
    _phase = VisualSandboxPhase.running;
    final theme = _theme;
    if (theme != null) _send({'type': 'theme', 'theme': theme});
    final size = _size;
    if (size != null) _send(size);
    notifyListeners();
  }

  void _fail(VisualFailure failure) {
    if (isOver) return;
    _diagnosis = switch (failure) {
      VisualFailure.startFailed => null,
      // Without a renderer the program never ran.
      VisualFailure.noResponse when _channel == null => null,
      VisualFailure.noResponse => _phase == VisualSandboxPhase.running ? 'unresponsive' : 'notReady',
      VisualFailure.reportedError => 'error',
      VisualFailure.exited => 'exited',
      VisualFailure.badMessage || VisualFailure.messageTooLarge || VisualFailure.tooManyMessages => 'badMessage',
    };
    _phase = VisualSandboxPhase.failed;
    _failure = failure;
    _end();
    notifyListeners();
  }

  void _end() {
    _deadline?.cancel();
    _window?.cancel();
    unawaited(_subscription?.cancel());
    final channel = _channel;
    _channel = null;
    if (channel != null) unawaited(_close(channel));
  }

  Future<void> _close(VisualSandboxChannel channel) async {
    try {
      await channel.stop();
    } catch (error, stack) {
      FlutterError.reportError(FlutterErrorDetails(exception: error, stack: stack, library: 'visual sandbox'));
    }
  }
}
