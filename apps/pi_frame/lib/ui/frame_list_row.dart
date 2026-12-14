import 'package:material_ui/material_ui.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import 'frame_focus.dart';
import 'frame_icon_action.dart';
import 'frame_middle_ellipsis.dart';

/// A compact list row: optional leading icon, [name] in primary text, an
/// optional [secondary] line (a path, truncated in the middle), an optional
/// [trailing] badge, and [actions].
///
/// Height is at least [minHeight] (default `FrameSize.rowList`) and grows with
/// text scale.
/// [actions] are always in the tree and stay focusable with Tab. They are
/// visible on hover or while focus is inside the row, and otherwise only
/// their opacity changes, so the row does not shift.
///
/// [onTap] runs on click, Enter or Space when the row has focus. [onSecondaryTap]
/// receives the global pointer position, for a context menu. A null [onTap]
/// makes the row non-interactive.
///
/// [inlineSecondary] puts [secondary] on the same line as [name], after it, so
/// a row can stay one line high. The name keeps its full width and only the
/// secondary text is shortened. [focusable] false takes the row out of the Tab
/// order, for lists that handle arrow keys themselves. With
/// [revealActionsWhenSelected] the actions also show on the selected row, so a
/// keyboard cursor shows them too. [revealActionsAlways] keeps them visible
/// all the time, for layouts without a hover pointer (touch, compact).
///
/// [overlayActions] stops the hidden actions from reserving width: they are
/// drawn over the end of the name area, on the row's background, so the
/// [trailing] badge stays at the right edge and the text keeps the width.
/// With [revealActionsAlways] they take their own space as usual.
class FrameListRow extends StatefulWidget {
  final String name;
  final String? secondary;
  final Widget? leading;

  /// A leading icon by meaning. It renders Regular, and Fill when [selected],
  /// including when the row is also disabled. Use [leading] for other content.
  final FrameIcon? leadingIcon;
  final Widget? trailing;
  final List<Widget> actions;
  final bool selected;
  final VoidCallback? onTap;
  final ValueChanged<Offset>? onSecondaryTap;
  final bool inlineSecondary;
  final bool focusable;
  final bool revealActionsWhenSelected;
  final bool revealActionsAlways;
  final bool overlayActions;

  /// Smallest row height. Defaults to `FrameSize.rowList`; dense lists such as
  /// the sessions rail pass a smaller value.
  final double minHeight;

  const FrameListRow({
    super.key,
    required this.name,
    this.secondary,
    this.leading,
    this.leadingIcon,
    this.trailing,
    this.actions = const [],
    this.selected = false,
    this.onTap,
    this.onSecondaryTap,
    this.inlineSecondary = false,
    this.focusable = true,
    this.revealActionsWhenSelected = false,
    this.revealActionsAlways = false,
    this.overlayActions = false,
    this.minHeight = FrameSize.rowList,
  });

  @override
  State<FrameListRow> createState() => _FrameListRowState();
}

class _FrameListRowState extends State<FrameListRow> {
  bool _hovered = false;
  bool _focusWithin = false;
  bool _actionFocused = false;
  bool _menuOpen = false;

  /// Name first, at its full width when the row allows it, then the secondary
  /// text in what is left. The name is only cut when it does not fit alone.
  ///
  /// The name is capped by a [ConstrainedBox] at the row width minus the gap,
  /// so layout, not a text measurement, decides its width. The secondary is
  /// an [Expanded] and gets whatever the name leaves.
  Widget _inlineTitle(FrameText text, FrameTokens tokens, bool enabled) {
    final secondary = widget.secondary;
    final gap = secondary == null ? 0.0 : FrameSpace.x2;
    return LayoutBuilder(
      builder: (context, constraints) {
        final cap = constraints.maxWidth - gap;
        return Row(
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: cap < 0 ? 0 : cap),
              child: Text(
                widget.name,
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.ellipsis,
                style: text.body.copyWith(color: enabled ? tokens.textPrimary : tokens.textMuted),
              ),
            ),
            if (secondary != null) ...[
              const SizedBox(width: FrameSpace.x2),
              Expanded(
                child: FrameMiddleEllipsis(
                  text: secondary,
                  style: text.caption.copyWith(color: tokens.textMuted),
                ),
              ),
            ],
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final text = FrameText.of(context);
    final enabled = widget.onTap != null;
    final leadingIcon = widget.leadingIcon;
    final leading = leadingIcon == null
        ? widget.leading
        : Icon(
            leadingIcon.resolve(selected: widget.selected),
            size: FrameSize.icon,
            color: !enabled
                ? tokens.textMuted
                : widget.selected
                ? tokens.accent
                : tokens.textSecondary,
          );
    final revealActions =
        widget.revealActionsAlways ||
        _menuOpen ||
        _hovered ||
        _focusWithin ||
        (widget.revealActionsWhenSelected && widget.selected);
    final transparent = tokens.surface.withValues(alpha: 0);
    final background = widget.selected
        ? tokens.surfaceElevated
        : _hovered
        ? tokens.surface
        : transparent;
    final overlay = widget.overlayActions && !widget.revealActionsAlways && widget.actions.isNotEmpty;
    Widget actions() => Opacity(
      opacity: revealActions ? 1 : 0,
      child: IgnorePointer(
        ignoring: !revealActions,
        child: NotificationListener<FrameMenuVisibility>(
          onNotification: (menu) {
            setState(() => _menuOpen = menu.open);
            return true;
          },
          child: Focus(
            canRequestFocus: false,
            skipTraversal: true,
            onFocusChange: (focused) => setState(() => _actionFocused = focused),
            child: Row(mainAxisSize: MainAxisSize.min, children: widget.actions),
          ),
        ),
      ),
    );
    final title = widget.inlineSecondary
        ? _inlineTitle(text, tokens, enabled)
        : Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: text.body.copyWith(color: enabled ? tokens.textPrimary : tokens.textMuted),
              ),
              if (widget.secondary != null)
                FrameMiddleEllipsis(
                  text: widget.secondary!,
                  style: text.caption.copyWith(color: tokens.textMuted),
                ),
            ],
          );

    return Focus(
      // Only observes focus: the row's InkWell takes focus, actions inside it do too.
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (hasFocus) {
        if (hasFocus != _focusWithin) setState(() => _focusWithin = hasFocus);
      },
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: Semantics(
          selected: widget.selected,
          child: FrameFocusRing(
            enabled: !_actionFocused,
            child: InkWell(
              canRequestFocus: widget.focusable,
              onTap: widget.onTap,
              onSecondaryTapUp: widget.onSecondaryTap == null
                  ? null
                  : (details) => widget.onSecondaryTap!(details.globalPosition),
              highlightColor: tokens.surfaceElevated,
              hoverColor: transparent,
              borderRadius: BorderRadius.circular(tokens.radiusSm),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: widget.minHeight),
                child: Container(
                  // No vertical padding: the 28 px minimum height and the
                  // 28 px action targets set the row height.
                  padding: const EdgeInsets.symmetric(horizontal: FrameSpace.x2),
                  decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(tokens.radiusSm)),
                  child: Row(
                    children: [
                      if (leading != null) ...[
                        SizedBox(width: FrameSize.icon, child: leading),
                        const SizedBox(width: FrameSpace.x2),
                      ],
                      Expanded(
                        child: overlay
                            ? Stack(
                                alignment: AlignmentDirectional.centerEnd,
                                children: [
                                  SizedBox(width: double.infinity, child: title),
                                  // Covers the end of the text while shown;
                                  // a focused row without hover still needs
                                  // an opaque backing, hence surface.
                                  DecoratedBox(
                                    decoration: BoxDecoration(
                                      color: revealActions
                                          ? (widget.selected ? tokens.surfaceElevated : tokens.surface)
                                          : transparent,
                                    ),
                                    child: Padding(
                                      padding: const EdgeInsetsDirectional.only(start: FrameSpace.x1),
                                      child: actions(),
                                    ),
                                  ),
                                ],
                              )
                            : title,
                      ),
                      if (widget.trailing != null) ...[const SizedBox(width: FrameSpace.x2), widget.trailing!],
                      if (!overlay && widget.actions.isNotEmpty) ...[const SizedBox(width: FrameSpace.x1), actions()],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
