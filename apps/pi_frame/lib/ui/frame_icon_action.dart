import 'package:material_ui/material_ui.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import 'frame_anchored_menu.dart';
import 'frame_control_scale.dart';
import 'frame_focus.dart';

export 'frame_anchored_menu.dart' show FrameMenuEntry, FrameMenuItem, FrameMenuDivider;

/// Opacity of the hover tint, drawn in the text colour over whatever surface
/// the button sits on, so it shows on a pane, a pane header and the terminal
/// alike (#167). Pressed and focused states use [_pressedTintAlpha].
const double _hoverTintAlpha = 0.08;
const double _pressedTintAlpha = 0.14;

/// The look every icon-only button shares: a 28 x 28 target (grown with the
/// text scale), a rounded `radiusSm` shape and a translucent tint on hover,
/// press and keyboard focus. [FrameIconAction] and [FrameIconMenu] both use it,
/// so a button that opens a menu matches the buttons next to it. Focus reached by
/// a pointer, such as a trigger refocused after its menu closes, gets no tint
/// (#276; see [FrameKeyboardModality]).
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
    // [FrameFocusRing] draws the one keyboard outline outside the button; the
    // theme's focused side would add a second, inner one (#276).
    side: const WidgetStatePropertyAll(BorderSide.none),
    visualDensity: VisualDensity.compact,
    overlayColor: WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.disabled)) return none;
      if (states.contains(WidgetState.pressed)) return pressed;
      if (frameShowsFocus(states)) return pressed;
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
        // Rebuilds re-resolve the focus tint when the input changes.
        child: ValueListenableBuilder<bool>(
          valueListenable: FrameKeyboardModality.active,
          builder: (context, _, _) => IconButton(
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
      ),
    );
  }
}

/// Lets a hover-revealed action strip stay painted while its menu owns focus.
class FrameMenuVisibility extends Notification {
  const FrameMenuVisibility(this.open);
  final bool open;
}

/// An icon button that opens an anchored action menu.
class FrameIconMenu<T> extends StatefulWidget {
  final FrameIcon icon;
  final String tooltip;
  final List<FrameMenuEntry<T>> Function(BuildContext) itemBuilder;
  final ValueChanged<T>? onSelected;
  final VoidCallback? onOpened;
  final VoidCallback? onCanceled;

  /// When false the route restores the previous focus, so pointer dismissal
  /// does not move keyboard focus away from an editor.
  final bool focusTriggerOnClose;
  final T? initialValue;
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
    this.focusTriggerOnClose = true,
    this.initialValue,
    this.enabled = true,
    this.selected = false,
    this.color,
  });

  @override
  State<FrameIconMenu<T>> createState() => _FrameIconMenuState<T>();
}

class _FrameIconMenuState<T> extends State<FrameIconMenu<T>> {
  final _buttonKey = GlobalKey();
  final _buttonFocus = FocusNode();
  bool _open = false;

  Future<void> _showMenu() async {
    if (_open) return;
    final entries = widget.itemBuilder(context);
    if (entries.isEmpty) return;
    final navigator = Navigator.of(context);
    final overlay = navigator.overlay!.context;
    _open = true;
    const FrameMenuVisibility(true).dispatch(context);
    widget.onOpened?.call();
    final value = await navigator.push(
      FrameAnchoredMenuRoute<T>(
        name: widget.tooltip,
        entries: entries,
        initialValue: widget.initialValue,
        anchorRect: () => frameMenuAnchorRect(_buttonKey.currentContext, overlay),
        reducedMotion: MediaQuery.disableAnimationsOf(context),
        barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
        themes: InheritedTheme.capture(from: context, to: navigator.context),
      ),
    );
    _open = false;
    if (!mounted) return;
    const FrameMenuVisibility(false).dispatch(context);
    if (widget.focusTriggerOnClose) _buttonFocus.requestFocus();
    // The route result arrives at pop, before the exit animation finishes.
    // Browser file dialogs still have the user's activation at this point.
    if (value == null) {
      widget.onCanceled?.call();
    } else {
      widget.onSelected?.call(value);
    }
  }

  @override
  void dispose() {
    _buttonFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final glyph = frameIconGlyphSize(context);

    return Semantics(
      label: widget.tooltip,
      child: FrameFocusRing(
        // Rebuilds re-resolve the focus tint when the input changes.
        child: ValueListenableBuilder<bool>(
          valueListenable: FrameKeyboardModality.active,
          builder: (context, _, _) => IconButton(
            key: _buttonKey,
            focusNode: _buttonFocus,
            tooltip: widget.tooltip,
            onPressed: widget.enabled ? _showMenu : null,
            icon: Icon(
              widget.icon.resolve(selected: widget.selected),
              size: glyph,
              color: _glyphColor(tokens, enabled: widget.enabled, selected: widget.selected, color: widget.color),
            ),
            iconSize: glyph,
            padding: EdgeInsets.zero,
            style: frameIconButtonStyle(context),
          ),
        ),
      ),
    );
  }
}
