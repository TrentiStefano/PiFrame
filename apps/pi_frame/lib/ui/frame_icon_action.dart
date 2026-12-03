import 'package:material_ui/material_ui.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import 'frame_control_scale.dart';
import 'frame_focus.dart';

/// Opacity of the hover tint, drawn in the text colour over whatever surface
/// the button sits on, so it shows on a pane, a pane header and the terminal
/// alike (#167). Pressed and focused states use [_pressedTintAlpha].
const double _hoverTintAlpha = 0.08;
const double _pressedTintAlpha = 0.14;

/// The look every icon-only button shares: a 28 x 28 target (grown with the
/// text scale), a rounded `radiusSm` shape and a translucent tint on hover,
/// press and focus. [FrameIconAction] and [FrameIconMenu] both use it, so a
/// button that opens a menu matches the buttons next to it.
ButtonStyle frameIconButtonStyle(BuildContext context) {
  final tokens = context.tokens;
  final target = FrameSize.hitMin * frameControlScale(context);
  final hover = tokens.textPrimary.withValues(alpha: _hoverTintAlpha);
  final pressed = tokens.textPrimary.withValues(alpha: _pressedTintAlpha);
  final none = tokens.textPrimary.withValues(alpha: 0);
  return ButtonStyle(
    fixedSize: WidgetStatePropertyAll(Size.square(target)),
    minimumSize: WidgetStatePropertyAll(Size.square(target)),
    maximumSize: WidgetStatePropertyAll(Size.square(target)),
    padding: const WidgetStatePropertyAll(EdgeInsets.zero),
    shape: WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: BorderRadius.circular(tokens.radiusSm))),
    // Keep the 28 px target: the default padded tap target would enlarge it
    // to 48 px.
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    visualDensity: VisualDensity.compact,
    overlayColor: WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.disabled)) return none;
      if (states.contains(WidgetState.pressed) || states.contains(WidgetState.focused)) return pressed;
      if (states.contains(WidgetState.hovered)) return hover;
      return none;
    }),
  );
}

/// The glyph size of a shared icon button: [FrameSize.icon], grown with the
/// text scale (see [frameControlScale]).
double frameIconGlyphSize(BuildContext context) => FrameSize.icon * frameControlScale(context);

/// The colour of a shared icon button's glyph.
Color _glyphColor(FrameTokens tokens, {required bool enabled, required bool selected, Color? color}) {
  if (!enabled) return tokens.textMuted;
  if (selected) return tokens.accent;
  return color ?? tokens.textSecondary;
}

/// A 16 px icon button inside a 28 x 28 target.
///
/// [tooltip] is required: it is the accessible name as well as the hover
/// label. [shortcut], when given, is appended to the tooltip and the semantic
/// label: `Aggiorna (Ctrl+R)`. The button is focusable by keyboard, and its
/// hover, pressed and focus states come from [frameIconButtonStyle]. Passing a
/// null [onPressed] disables it.
///
/// [icon] takes its weight from [selected]: Regular at rest, Fill when selected.
/// [color] replaces the resting glyph colour (`textSecondary`) where the
/// surface or the meaning needs another one, such as the terminal's display
/// text or `danger` for a delete.
class FrameIconAction extends StatelessWidget {
  final FrameIcon icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final String? shortcut;
  final bool selected;
  final Color? color;

  const FrameIconAction({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.shortcut,
    this.selected = false,
    this.color,
  });

  /// The tooltip text, with the shortcut in parentheses when there is one.
  String get message => shortcut == null ? tooltip : '$tooltip ($shortcut)';

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final glyph = frameIconGlyphSize(context);

    return Semantics(
      label: message,
      child: FrameFocusRing(
        child: IconButton(
          onPressed: onPressed,
          tooltip: message,
          icon: Icon(
            icon.resolve(selected: selected),
            size: glyph,
            color: _glyphColor(tokens, enabled: onPressed != null, selected: selected, color: color),
          ),
          isSelected: selected,
          iconSize: glyph,
          style: frameIconButtonStyle(context),
        ),
      ),
    );
  }
}

/// An icon button that opens a menu: the same size, shape and hover tint as
/// [FrameIconAction], on a `surfaceElevated` menu with a `borderStrong` edge.
///
/// The menu arguments are those of [PopupMenuButton]. Passing
/// `enabled: false` disables the button.
class FrameIconMenu<T> extends StatelessWidget {
  final FrameIcon icon;
  final String tooltip;
  final PopupMenuItemBuilder<T> itemBuilder;
  final PopupMenuItemSelected<T>? onSelected;
  final VoidCallback? onOpened;
  final PopupMenuCanceled? onCanceled;
  final T? initialValue;
  final Offset offset;
  final bool enabled;
  final bool selected;
  final Color? color;

  const FrameIconMenu({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.itemBuilder,
    this.onSelected,
    this.onOpened,
    this.onCanceled,
    this.initialValue,
    this.offset = Offset.zero,
    this.enabled = true,
    this.selected = false,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final glyph = frameIconGlyphSize(context);

    return Semantics(
      label: tooltip,
      child: FrameFocusRing(
        child: PopupMenuButton<T>(
          tooltip: tooltip,
          enabled: enabled,
          initialValue: initialValue,
          offset: offset,
          onSelected: onSelected,
          onOpened: onOpened,
          onCanceled: onCanceled,
          itemBuilder: itemBuilder,
          icon: Icon(
            icon.resolve(selected: selected),
            size: glyph,
            color: _glyphColor(tokens, enabled: enabled, selected: selected, color: color),
          ),
          iconSize: glyph,
          padding: EdgeInsets.zero,
          style: frameIconButtonStyle(context),
          color: tokens.surfaceElevated,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(tokens.radiusSm),
            side: BorderSide(color: tokens.borderStrong),
          ),
        ),
      ),
    );
  }
}
