import 'package:material_ui/material_ui.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

/// Desktop mouse focus also uses traditional mode. A menu can suppress its
/// focus indicators until the user navigates with the keyboard.
class FrameFocusVisibility extends InheritedWidget {
  const FrameFocusVisibility({super.key, required this.visible, required super.child});
  final bool visible;

  @override
  bool updateShouldNotify(FrameFocusVisibility oldWidget) => visible != oldWidget.visible;
}

/// Draws a keyboard focus ring around [child].
///
/// The ring is a 2 px `focusRing` outline, drawn 2 px outside the child, with
/// the child's corner radius grown to match by default. It is shown only while the
/// subtree has focus AND the last input was the keyboard
/// (`FocusHighlightMode.traditional` and [FrameKeyboardModality]). Pointer and
/// touch interaction never shows it, even when a menu gives focus back to its
/// trigger after a click.
class FrameFocusRing extends StatefulWidget {
  const FrameFocusRing({super.key, required this.child, this.borderRadius, this.enabled = true, this.inset = false});

  final Widget child;
  final bool enabled;

  /// Corner radius of [child]. Defaults to the theme's `radiusSm`.
  final BorderRadius? borderRadius;

  /// Draws the ring inside the child when the parent clips its contents.
  final bool inset;

  static const double ringWidth = 2;
  static const double ringOffset = 2;

  @override
  State<FrameFocusRing> createState() => _FrameFocusRingState();
}

class _FrameFocusRingState extends State<FrameFocusRing> {
  bool _hasFocus = false;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addHighlightModeListener(_onHighlightModeChanged);
    FrameKeyboardModality.ensureListening();
    FrameKeyboardModality.active.addListener(_onModalityChanged);
  }

  @override
  void dispose() {
    FocusManager.instance.removeHighlightModeListener(_onHighlightModeChanged);
    FrameKeyboardModality.active.removeListener(_onModalityChanged);
    super.dispose();
  }

  void _onHighlightModeChanged(FocusHighlightMode mode) {
    if (mounted) setState(() {});
  }

  void _onModalityChanged() {
    if (mounted && _hasFocus) setState(() {});
  }

  bool get _showRing =>
      _hasFocus &&
      FocusManager.instance.highlightMode == FocusHighlightMode.traditional &&
      FrameKeyboardModality.active.value &&
      (context.dependOnInheritedWidgetOfExactType<FrameFocusVisibility>()?.visible ?? true);

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final radius = widget.borderRadius ?? BorderRadius.circular(tokens.radiusSm);
    const outside = FrameFocusRing.ringOffset + FrameFocusRing.ringWidth;

    final edge = widget.inset ? FrameFocusRing.ringOffset : -outside;
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (hasFocus) {
        if (hasFocus != _hasFocus) setState(() => _hasFocus = hasFocus);
      },
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          widget.child,
          if (widget.enabled && _showRing)
            Positioned(
              left: edge,
              top: edge,
              right: edge,
              bottom: edge,
              child: IgnorePointer(
                child: DecoratedBox(
                  key: const ValueKey<String>('frame-focus-ring'),
                  decoration: BoxDecoration(
                    borderRadius: widget.inset ? radius : _grow(radius, outside),
                    border: Border.all(color: tokens.focusRing, width: FrameFocusRing.ringWidth),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  static BorderRadius _grow(BorderRadius radius, double delta) {
    Radius grow(Radius r) => Radius.elliptical(r.x + delta, r.y + delta);
    return BorderRadius.only(
      topLeft: grow(radius.topLeft),
      topRight: grow(radius.topRight),
      bottomLeft: grow(radius.bottomLeft),
      bottomRight: grow(radius.bottomRight),
    );
  }
}
