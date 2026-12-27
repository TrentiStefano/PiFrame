import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import '../../data/surfaces/visual_sandbox.dart';
import '../../ui/frame_focus.dart';

/// The largest step of the wheel one message carries.
const _maxWheelStep = 1000.0;

/// The input of a canvas visual whose renderer takes none of its own: PiFrame captures pointer, wheel and keys over it
/// and sends each as a small message with coordinates inside the canvas. Esc and Tab stay PiFrame's. The wheel goes to
/// the chat unless the visual asked for it and the user put the focus in it, and a touch that scrolls the chat is
/// cancelled for the visual.
class VisualCanvasInput extends StatefulWidget {
  const VisualCanvasInput({super.key, required this.session, required this.label, required this.child});

  final VisualSandboxSession session;
  final String label;
  final Widget child;

  @override
  State<VisualCanvasInput> createState() => _VisualCanvasInputState();
}

class _VisualCanvasInputState extends State<VisualCanvasInput> {
  final _focus = FocusNode(debugLabel: 'visual canvas');
  final _held = <PhysicalKeyboardKey, String>{};
  int? _pointer;
  var _button = 0;

  /// Where the scrolled areas around the canvas were when a touch began.
  List<(ScrollPosition, double)> _touched = const [];
  Map<String, Object>? _move;
  var _flushing = false;

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _send(Map<String, Object> message) {
    _flush();
    widget.session.sendInput(message);
  }

  void _flush() {
    final move = _move;
    _move = null;
    if (move != null) widget.session.sendInput(move);
  }

  /// The newest move of a frame stands for all of them.
  void _queueMove(Map<String, Object> move) {
    _move = move;
    if (_flushing) return;
    _flushing = true;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        _flushing = false;
        if (mounted) _flush();
      })
      ..scheduleFrame();
  }

  Map<String, Object> _at(Offset position) {
    final size = context.size!;
    return {'x': position.dx.clamp(0, size.width).round(), 'y': position.dy.clamp(0, size.height).round()};
  }

  Map<String, Object> _pointerMessage(String phase, PointerEvent event) => {
    'type': 'pointer',
    'phase': phase,
    ..._at(event.localPosition),
    'button': _button,
    'buttons': phase == 'cancel' ? 0 : event.buttons & 7,
  };

  /// A touch that moved a scrolled area is that area's, not the visual's.
  bool _scrolledAway(PointerEvent event) {
    if (!_touched.any((entry) => entry.$1.pixels != entry.$2)) return false;
    _move = null;
    widget.session.sendInput(_pointerMessage('cancel', event));
    _pointer = null;
    return true;
  }

  void _down(PointerDownEvent event) {
    if (_pointer != null) return;
    _pointer = event.pointer;
    _button = event.buttons & kSecondaryButton != 0
        ? 2
        : event.buttons & kMiddleMouseButton != 0
        ? 1
        : 0;
    _touched = [];
    if (event.kind == PointerDeviceKind.touch) {
      var scrollable = Scrollable.maybeOf(context);
      while (scrollable != null) {
        _touched.add((scrollable.position, scrollable.position.pixels));
        scrollable = scrollable.context.findAncestorStateOfType<ScrollableState>();
      }
    }
    _focus.requestFocus();
    _send(_pointerMessage('down', event));
  }

  void _moved(PointerEvent event) {
    if (event is PointerMoveEvent && (event.pointer != _pointer || _scrolledAway(event))) return;
    if (event is PointerHoverEvent) {
      // On the web Flutter reports a hover where a finger was lifted. A finger does not hover.
      if (event.kind == PointerDeviceKind.touch) return;
      _button = 0;
    }
    _queueMove(_pointerMessage('move', event));
  }

  void _released(PointerEvent event) {
    if (event.pointer != _pointer) return;
    if (event is PointerUpEvent && _scrolledAway(event)) return;
    _pointer = null;
    _send(_pointerMessage(event is PointerUpEvent ? 'up' : 'cancel', event));
  }

  void _signal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || !widget.session.wantsWheel || !_focus.hasFocus) return;
    // Claimed, so that the chat does not scroll as well.
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      int step(double delta) => delta.clamp(-_maxWheelStep, _maxWheelStep).round();
      _send({
        'type': 'wheel',
        ..._at(event.localPosition),
        'deltaX': step(event.scrollDelta.dx),
        'deltaY': step(event.scrollDelta.dy),
      });
    });
  }

  Map<String, Object> _keyMessage(String phase, String key, {bool repeat = false}) => {
    'type': 'key',
    'phase': phase,
    'key': key,
    'shift': HardwareKeyboard.instance.isShiftPressed,
    'alt': HardwareKeyboard.instance.isAltPressed,
    'repeat': repeat,
  };

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      if (event is KeyDownEvent) node.unfocus();
      return KeyEventResult.handled;
    }
    if (event is KeyUpEvent) {
      final key = _held.remove(event.physicalKey);
      if (key == null) return KeyEventResult.ignored;
      _send(_keyMessage('up', key));
      return KeyEventResult.handled;
    }
    final keyboard = HardwareKeyboard.instance;
    if (event.logicalKey == LogicalKeyboardKey.tab || keyboard.isControlPressed || keyboard.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    final key = _keyName(event);
    if (key == null) return KeyEventResult.ignored;
    _held[event.physicalKey] = key;
    _send(_keyMessage('down', key, repeat: event is KeyRepeatEvent));
    return KeyEventResult.handled;
  }

  /// The name a browser gives the key, for the keys a drawing can use.
  String? _keyName(KeyEvent event) {
    final named = _namedKeys[event.logicalKey];
    if (named != null) return named;
    final character = event.character;
    if (character != null && character.runes.length == 1 && character.codeUnitAt(0) >= 0x20) return character;
    return null;
  }

  void _focusChanged(bool focused) {
    if (!focused) {
      for (final key in _held.values) {
        _send(_keyMessage('up', key));
      }
      _held.clear();
    }
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Focus(
      focusNode: _focus,
      onKeyEvent: _key,
      onFocusChange: _focusChanged,
      child: Semantics(
        container: true,
        label: widget.label,
        child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: _down,
          onPointerMove: _moved,
          onPointerHover: _moved,
          onPointerUp: _released,
          onPointerCancel: _released,
          onPointerSignal: _signal,
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              // Also after a click: it shows that the keys go to the visual until Esc.
              border: _focus.hasFocus ? Border.all(color: tokens.focusRing, width: FrameFocusRing.ringWidth) : null,
            ),
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

final _namedKeys = {
  LogicalKeyboardKey.arrowUp: 'ArrowUp',
  LogicalKeyboardKey.arrowDown: 'ArrowDown',
  LogicalKeyboardKey.arrowLeft: 'ArrowLeft',
  LogicalKeyboardKey.arrowRight: 'ArrowRight',
  LogicalKeyboardKey.enter: 'Enter',
  LogicalKeyboardKey.space: ' ',
  LogicalKeyboardKey.backspace: 'Backspace',
  LogicalKeyboardKey.delete: 'Delete',
  LogicalKeyboardKey.home: 'Home',
  LogicalKeyboardKey.end: 'End',
  LogicalKeyboardKey.pageUp: 'PageUp',
  LogicalKeyboardKey.pageDown: 'PageDown',
};
