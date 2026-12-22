import 'dart:typed_data';

/// What a window drawn above the app tells the view that hosts it.
sealed class NativeSurfaceEvent {
  const NativeSurfaceEvent();
}

/// The keyboard left the window: by Tab ([backwards] with Shift), or by Esc ([backwards] is null).
final class NativeSurfaceFocusLeft extends NativeSurfaceEvent {
  const NativeSurfaceFocusLeft(this.backwards);

  final bool? backwards;
}

/// The wheel turned over the window and its page had no use for it, in logical pixels.
final class NativeSurfaceWheel extends NativeSurfaceEvent {
  const NativeSurfaceWheel(this.delta);

  final double delta;
}

/// A window of another process drawn above the app, which the app can only place and hide.
abstract interface class NativeSurfacePort {
  Stream<NativeSurfaceEvent> get events;

  /// Shows the window at these physical pixels of the app's view, drawing at [scale] pixels per logical one.
  void place({required int x, required int y, required int width, required int height, required double scale});

  void hide();

  /// Gives the window the keyboard, at its first control, or its last with [backwards].
  void focus({required bool backwards});

  /// A still PNG of what the window shows, or null when it cannot be taken.
  Future<Uint8List?> snapshot();
}
