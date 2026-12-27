import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';

import 'visual_sandbox.dart';

/// How long after an answer the page asks the worker again.
const visualHeartbeat = Duration(seconds: 1);

/// How long the worker has to answer. A script that holds its thread longer is terminated.
const visualHeartbeatDeadline = Duration(seconds: 2);

/// The page's side of one sandboxed frame, whatever carries the text (see `visual_frame_document.dart` for the other
/// side). The deadlines are timers of the page, so nothing the script does can put them off.
class VisualFrameLink implements PaintedWhileStarting, InputFromPiFrame {
  VisualFrameLink(
    this._start, {
    required this._post,
    required this._terminate,
    required this.view,
    this._libraries = const [],
  });

  /// The text of the libraries the visual named.
  final List<String> _libraries;

  final VisualStart _start;
  final void Function(String wire) _post;
  final Future<void> Function() _terminate;

  @override
  final Widget view;

  final _messages = StreamController<String>();
  Timer? _nextPing;
  Timer? _pongDeadline;
  var _pings = 0;
  var _started = false;
  var _stopped = false;

  @override
  Stream<String> get messages => _messages.stream;

  @override
  void send(String message) => _tell({'k': 'msg', 'data': message});

  /// Text from the frame.
  void receive(String wire) {
    if (_stopped) return;
    Object? message;
    try {
      message = jsonDecode(wire);
    } on FormatException {
      message = null;
    }
    switch (message) {
      case {'k': 'hello'} when !_started:
        _started = true;
        _tell({
          'k': 'start',
          'source': _start.source,
          if (_libraries.isNotEmpty) 'libraries': _libraries,
          'data': jsonEncode(_start.data),
          'state': ?_start.state,
          'theme': _start.theme,
          'width': _start.width,
          'height': _start.height,
        });
        _scheduleHeartbeat();
      case {'k': 'msg', 'data': final String data} when _started:
        _messages.add(data);
      case {'k': 'pong', 'n': final int n}:
        if (n != _pings || _pongDeadline == null) return;
        _pongDeadline?.cancel();
        _pongDeadline = null;
        _scheduleHeartbeat();
      case {'k': 'flood'}:
        _fail(VisualFailure.tooManyMessages);
      case {'k': 'oversize'}:
        _fail(VisualFailure.messageTooLarge);
      default:
        _fail(VisualFailure.badMessage);
    }
  }

  /// The frame is no longer the document the page gave it.
  void exited() {
    if (!_stopped) _fail(VisualFailure.exited);
  }

  @override
  Future<void> stop() async {
    if (_stopped) return;
    _stopped = true;
    _nextPing?.cancel();
    _pongDeadline?.cancel();
    if (_started) _tell({'k': 'stop'});
    unawaited(_messages.close());
    await _terminate();
  }

  void _scheduleHeartbeat() {
    _nextPing = Timer(visualHeartbeat, () {
      _pongDeadline = Timer(visualHeartbeatDeadline, () => _fail(VisualFailure.noResponse));
      _tell({'k': 'ping', 'n': ++_pings});
    });
  }

  void _fail(VisualFailure failure) {
    _nextPing?.cancel();
    _pongDeadline?.cancel();
    _messages.addError(failure);
  }

  void _tell(Map<String, Object> message) => _post(jsonEncode(message));
}
