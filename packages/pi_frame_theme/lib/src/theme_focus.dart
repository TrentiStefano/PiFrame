import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Whether the user's last input was a key press, the rule a browser's
/// `:focus-visible` follows. Focus indicators (the app's focus ring and the
/// theme's focused button side and wash) appear only while it is true.
///
/// On desktop a mouse click leaves the framework in
/// `FocusHighlightMode.traditional`, the same mode as the keyboard, so the mode
/// alone cannot tell a menu trigger refocused after a click from one reached
/// with Tab (#276). Any key press turns it on, any pointer press turns it off.
class FrameKeyboardModality {
  FrameKeyboardModality._();

  static final ValueNotifier<bool> _active = ValueNotifier<bool>(true);
  static bool _pointerRouted = false;

  /// True after a key press, false after a pointer press. Starts true, so focus
  /// placed before any input keeps its indicator. Updates after
  /// [ensureListening].
  static ValueListenable<bool> get active => _active;

  /// Starts tracking input; the app calls it from every focus ring. Tests reset
  /// `HardwareKeyboard` handlers (`clearState`), so the key handler is
  /// registered again each time; removing it first keeps a single copy.
  static void ensureListening() {
    HardwareKeyboard.instance
      ..removeHandler(_onKey)
      ..addHandler(_onKey);
    if (!_pointerRouted) {
      _pointerRouted = true;
      GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
    }
  }

  static bool _onKey(KeyEvent event) {
    if (event is KeyDownEvent) _active.value = true;
    return false;
  }

  static void _onPointer(PointerEvent event) {
    if (event is PointerDownEvent) _active.value = false;
  }
}

/// Whether [states] should paint a focus indicator: focused, by keyboard.
bool frameShowsFocus(Set<WidgetState> states) =>
    states.contains(WidgetState.focused) && FrameKeyboardModality.active.value;
