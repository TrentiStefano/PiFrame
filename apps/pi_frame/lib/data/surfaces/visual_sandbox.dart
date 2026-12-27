import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';

import '../../domain/session/native_surface_port.dart';
import '../../domain/session/surface_visual.dart';
import '../../domain/session/visual_proposal.dart';

/// How long a renderer has to say `ready` before the fallback takes its place.
const visualReadyTimeout = Duration(seconds: 5);
const maxVisualMessageBytes = 16 * 1024;
const maxVisualMessagesPerSecond = 30;
const _messageWindow = Duration(seconds: 1);
const _maxErrorLength = 500;

/// The row of a proposal changes at most this often, however fast the visual proposes.
const visualProposalInterval = Duration(seconds: 1);

/// How long after the row changed its button still ignores a press, so that nothing is pressed unread.
const visualProposalArmDelay = Duration(seconds: 1);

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
    this.state,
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

  /// What an earlier renderer of the same program last asked to keep. Only ever given back to that program.
  final Map<String, dynamic>? state;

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

/// A channel whose renderer takes no input of its own: PiFrame relays the pointer and keys to it.
abstract interface class InputFromPiFrame implements VisualSandboxChannel {}

/// An isolation backend of one platform. It is registered only once its isolation is verified there.
abstract interface class VisualSandboxBackend {
  Future<VisualSandboxChannel> start(VisualStart start);
}

enum VisualFailure { startFailed, noResponse, badMessage, messageTooLarge, tooManyMessages, reportedError, exited }

enum VisualSandboxPhase { starting, running, failed, stopped }

/// The restricted bridge of one visual. It accepts only `ready`, `error`, `propose` and `state`, within a size and rate budget.
/// A proposal is only shown: no message makes Pi or PiFrame do anything. Anything else stops the renderer for good.
class VisualSandboxSession extends ChangeNotifier {
  VisualSandboxSession(this._backend, this._start, {this.onState});

  /// Hears what the program asks to keep for its next renderer.
  final ValueChanged<Map<String, dynamic>>? onState;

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

  bool get takesInput => _channel is InputFromPiFrame;

  /// Takes a picture of what the running renderer shows, where its backend can. Null otherwise.
  Future<Uint8List?> Function()? get stillPicture => switch (_channel) {
    final NativeSurfacePort port when _phase == VisualSandboxPhase.running => port.snapshot,
    _ => null,
  };

  VisualProposal? _proposal;
  VisualProposal? _pending;
  Timer? _hold;

  /// What this running instance proposes to send; gone with it.
  VisualProposal? get proposal => _phase == VisualSandboxPhase.running ? _proposal : null;

  var _wantsWheel = false;

  /// Whether the visual asked for the wheel when it said it was ready.
  bool get wantsWheel => _wantsWheel;

  var _paused = false;

  /// Whether PiFrame holds the timers and frames of the program. One paused while starting still draws its first frame.
  bool get paused => _paused;

  set paused(bool value) {
    if (value == _paused) return;
    _paused = value;
    if (_phase == VisualSandboxPhase.running) _sendPaused();
  }

  void _sendPaused() => _send({'type': _paused ? 'pause' : 'resume'});

  /// One pointer, wheel or key message of PiFrame's own relay. A paused visual gets none.
  void sendInput(Map<String, Object> message) {
    if (_phase == VisualSandboxPhase.running && !_paused) _send(message);
  }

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
      case {'type': 'ready', 'wheel': final bool wheel} when (decoded as Map).length == 2:
        if (_phase == VisualSandboxPhase.starting) _wantsWheel = wheel;
        _ready();
      case {'type': 'propose'} when _phase == VisualSandboxPhase.running:
        final proposal = VisualProposal.parse(decoded);
        if (proposal == null) return _fail(VisualFailure.badMessage);
        _offer(proposal);
      case {'type': 'state', 'state': final Map<String, dynamic> state}
          when _phase == VisualSandboxPhase.running && (decoded as Map).length == 2:
        onState?.call(state);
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
    if (_paused) _sendPaused();
    notifyListeners();
  }

  void _offer(VisualProposal next) {
    if (_hold != null) {
      _pending = next;
      return;
    }
    if (next == _proposal) return;
    _proposal = next;
    _hold = Timer(visualProposalInterval, () {
      _hold = null;
      final pending = _pending;
      _pending = null;
      if (pending != null) _offer(pending);
    });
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
    _hold?.cancel();
    _proposal = _pending = null;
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
