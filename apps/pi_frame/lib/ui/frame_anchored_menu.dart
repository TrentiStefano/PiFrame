import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show SemanticsRole;

import 'package:flutter/rendering.dart' show RenderIndexedStack, RenderObject;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import 'frame_focus.dart';

/// Entries for a button-triggered menu.
sealed class FrameMenuEntry<T> {
  const FrameMenuEntry();
}

/// A selectable action with shared typography, spacing and ink.
sealed class FrameMenuItem<T> extends FrameMenuEntry<T> {
  const FrameMenuItem._({this.key, required this.value, this.enabled = true, this.checked});

  const factory FrameMenuItem({
    Key? key,
    required T value,
    required String label,
    required IconData icon,
    Color? iconColor,
    Color? textColor,
    bool enabled,
    bool? checked,
  }) = _StandardMenuItem<T>;

  const factory FrameMenuItem.custom({Key? key, required T value, required Widget child, bool enabled}) =
      _CustomMenuItem<T>;

  final Key? key;
  final T value;
  final bool enabled;
  final bool? checked;
}

final class _StandardMenuItem<T> extends FrameMenuItem<T> {
  const _StandardMenuItem({
    super.key,
    required super.value,
    required this.label,
    required this.icon,
    this.iconColor,
    this.textColor,
    super.enabled,
    super.checked,
  }) : super._();

  final String label;
  final IconData icon;
  final Color? iconColor;
  final Color? textColor;
}

final class _CustomMenuItem<T> extends FrameMenuItem<T> {
  const _CustomMenuItem({super.key, required super.value, required this.child, super.enabled}) : super._();

  final Widget child;
}

final class FrameMenuDivider<T> extends FrameMenuEntry<T> {
  const FrameMenuDivider();
}

/// Interactive controls (for example a context slider) own their taps and focus.
final class FrameMenuContent<T> extends FrameMenuEntry<T> {
  const FrameMenuContent(this.child);
  final Widget child;
}

/// Opens the same card from a chip or from a global pointer/row rectangle.
Future<T?> showFrameMenu<T>({
  required BuildContext context,
  required String name,
  required List<FrameMenuEntry<T>> entries,
  Rect? anchor,
  T? initialValue,
}) {
  final navigator = Navigator.of(context);
  final overlay = navigator.overlay!.context;
  return navigator.push(
    FrameAnchoredMenuRoute<T>(
      name: name,
      entries: entries,
      initialValue: initialValue,
      anchorRect: () {
        if (anchor == null) return context.mounted ? frameMenuAnchorRect(context, overlay) : null;
        final space = overlay.findRenderObject()! as RenderBox;
        return space.globalToLocal(anchor.topLeft) & anchor.size;
      },
      reducedMotion: MediaQuery.disableAnimationsOf(context),
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      themes: InheritedTheme.capture(from: context, to: navigator.context),
    ),
  );
}

/// Positions an action card against its trigger and resolves with the chosen value.
class FrameAnchoredMenuRoute<T> extends PopupRoute<T> {
  FrameAnchoredMenuRoute({
    required this.name,
    required this.entries,
    required this.initialValue,
    required this.anchorRect,
    required this.reducedMotion,
    required this.barrierLabel,
    required this.themes,
  }) : super(requestFocus: true);

  final String name;
  final List<FrameMenuEntry<T>> entries;
  final T? initialValue;
  final Rect? Function() anchorRect;
  final bool reducedMotion;
  final CapturedThemes themes;
  double? _closingFrom;
  double _closingScale = 1;
  double _closingOpacity = 1;

  @override
  final String barrierLabel;
  @override
  bool get barrierDismissible => true;
  @override
  Color get barrierColor => FrameMenuTokens.scrimColor;
  @override
  Duration get transitionDuration => FrameMotionTokens.anchoredMenu;
  @override
  Duration get reverseTransitionDuration => FrameMotionTokens.anchoredMenuExit;

  @override
  AnimationController createAnimationController() => _MenuAnimationController(
    duration: transitionDuration,
    reverseDuration: reverseTransitionDuration,
    vsync: navigator!,
  );

  double _enterScale(double t) {
    if (reducedMotion) return 1;
    return FrameMotionTokens.anchoredMenuStartScale +
        (1 - FrameMotionTokens.anchoredMenuStartScale) * FrameMotionTokens.anchoredMenuEnterCurve.transform(t);
  }

  double _enterOpacity(double t) => FrameMotionTokens.anchoredMenuFadeIn.transform(t);

  double _exitRemaining(double t, double from) =>
      FrameMotionTokens.anchoredMenuExitCurve.transform(from == 0 ? 0 : (t / from).clamp(0, 1));

  double _scale(double t) {
    if (reducedMotion) return 1;
    final from = _closingFrom;
    if (from == null) return _enterScale(t);
    const start = FrameMotionTokens.anchoredMenuStartScale;
    return start + (_closingScale - start) * _exitRemaining(t, from);
  }

  double _opacity(double t) {
    final from = _closingFrom;
    return from == null ? _enterOpacity(t) : _closingOpacity * _exitRemaining(t, from);
  }

  @override
  bool didPop(T? result) {
    final t = animation!.value;
    _closingFrom = t;
    _closingScale = _enterScale(t);
    _closingOpacity = _enterOpacity(t);
    return super.didPop(result);
  }

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) =>
      themes.wrap(_AnchoredMenu<T>(route: this));
}

/// Keep the exit duration even if the opening animation has only just started.
class _MenuAnimationController extends AnimationController {
  _MenuAnimationController({required super.duration, required super.reverseDuration, required super.vsync})
    : super(animationBehavior: AnimationBehavior.preserve);

  @override
  TickerFuture reverse({double? from}) {
    if (from != null) value = from;
    return animateBack(lowerBound, duration: reverseDuration);
  }
}

class _AnchoredMenu<T> extends StatefulWidget {
  const _AnchoredMenu({required this.route});

  final FrameAnchoredMenuRoute<T> route;

  @override
  State<_AnchoredMenu<T>> createState() => _AnchoredMenuState<T>();
}

class _AnchoredMenuState<T> extends State<_AnchoredMenu<T>> {
  late final _items = widget.route.entries.whereType<FrameMenuItem<T>>().toList();
  late final _enabled = _items.where((item) => item.enabled).toList();
  late final _focus = {
    for (final item in _enabled) item: FocusNode(debugLabel: item is _StandardMenuItem<T> ? item.label : null),
  };
  late final _initial =
      _enabled.where((item) => item.value == widget.route.initialValue).firstOrNull ?? _enabled.firstOrNull;
  Rect? _anchor;
  bool _keyboardNavigation = false;

  void _highlightKeyboard(bool value) {
    if (_keyboardNavigation != value) setState(() => _keyboardNavigation = value);
  }

  @override
  void initState() {
    super.initState();
    _anchor = widget.route.anchorRect();
    _trackAnchor();
  }

  /// Look after layout, including frames where only the underlying pane changes.
  /// Registering the next check does not itself request a frame.
  void _trackAnchor() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !widget.route.isActive) return;
      final anchor = widget.route.anchorRect();
      if (anchor == null) {
        widget.route.navigator!.removeRoute(widget.route);
        return;
      }
      if (_anchor != anchor) setState(() => _anchor = anchor);
      _trackAnchor();
    });
  }

  @override
  void dispose() {
    for (final node in _focus.values) {
      node.dispose();
    }
    super.dispose();
  }

  void _choose(T? value) {
    if (widget.route.isCurrent) widget.route.navigator!.pop(value);
  }

  KeyEventResult _handleKey(FocusNode _, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.tab || key == LogicalKeyboardKey.arrowDown || key == LogicalKeyboardKey.arrowUp) {
      _highlightKeyboard(true);
    }
    if (key == LogicalKeyboardKey.escape) {
      _choose(null);
      return KeyEventResult.handled;
    }
    if (key != LogicalKeyboardKey.arrowDown && key != LogicalKeyboardKey.arrowUp) {
      return KeyEventResult.ignored;
    }
    if (_enabled.isNotEmpty) {
      final current = _enabled.indexWhere((item) => _focus[item]!.hasFocus);
      final step = key == LogicalKeyboardKey.arrowDown ? 1 : -1;
      final next = current == -1 ? (step == 1 ? 0 : _enabled.length - 1) : (current + step) % _enabled.length;
      _focus[_enabled[next]]!.requestFocus();
    }
    return KeyEventResult.handled;
  }

  Widget _row(FrameMenuItem<T> item, FrameTokens tokens) {
    final focused = _focus[item];
    final radius = BorderRadius.circular(FrameMenuTokens.radius - FrameMenuTokens.cardPadding);
    final selected = item.value == widget.route.initialValue;
    final content = switch (item) {
      _StandardMenuItem<T>() => _standardContent(item, tokens),
      _CustomMenuItem<T>(:final child) => child,
    };
    return Semantics(
      key: item.key,
      role: item.checked == null ? SemanticsRole.menuItem : SemanticsRole.menuItemCheckbox,
      checked: item.checked,
      selected: selected ? true : null,
      enabled: item.enabled,
      button: true,
      child: FrameFocusRing(
        inset: true,
        borderRadius: radius,
        child: InkWell(
          borderRadius: radius,
          hoverColor: tokens.textPrimary.withValues(alpha: 0.08),
          focusColor: tokens.surface.withValues(alpha: 0),
          focusNode: focused,
          autofocus: identical(item, _initial),
          splashFactory: InkRipple.splashFactory,
          onTap: item.enabled ? () => _choose(item.value) : null,
          onFocusChange: (hasFocus) {
            if (!hasFocus) return;
            final target = focused?.context;
            if (target != null) {
              unawaited(
                Scrollable.ensureVisible(target, alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd),
              );
              unawaited(
                Scrollable.ensureVisible(target, alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart),
              );
            }
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: FrameMenuTokens.rowHorizontalPadding,
              vertical: FrameMenuTokens.rowVerticalPadding,
            ),
            child: content,
          ),
        ),
      ),
    );
  }

  Widget _standardContent(_StandardMenuItem<T> item, FrameTokens tokens) => Row(
    children: [
      ExcludeSemantics(
        child: Icon(
          item.icon,
          size: FrameMenuTokens.iconSize,
          color: item.enabled ? item.iconColor ?? tokens.textSecondary : tokens.textMuted,
        ),
      ),
      const SizedBox(width: FrameMenuTokens.iconGap),
      Flexible(
        child: Text(
          item.label,
          style: FrameText.of(context).body
              .copyWith(color: item.enabled ? item.textColor ?? tokens.textPrimary : tokens.textMuted),
        ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final anchor = _anchor;
    if (anchor == null) return const SizedBox.shrink();
    final tokens = context.tokens;
    return Focus(
      autofocus: _enabled.isEmpty,
      canRequestFocus: _enabled.isEmpty,
      onKeyEvent: _handleKey,
      child: Flow(
        delegate: _MenuPlacement<T>(anchor, MediaQuery.paddingOf(context), widget.route),
        children: [
          Semantics(
            scopesRoute: true,
            explicitChildNodes: true,
            child: Semantics(
              namesRoute: true,
              label: widget.route.name,
              role: SemanticsRole.menu,
              container: true,
              explicitChildNodes: true,
              child: MouseRegion(
                onHover: (_) => _highlightKeyboard(false),
                child: FrameFocusVisibility(
                  visible: _keyboardNavigation,
                  child: Material(
                    color: tokens.surfaceElevated,
                    surfaceTintColor: FrameMenuTokens.surfaceTint,
                    elevation: FrameMenuTokens.elevation,
                    shadowColor: FrameMenuTokens.shadowColor,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(FrameMenuTokens.radius),
                      side: BorderSide(
                        color: tokens.borderStrong.withValues(alpha: FrameMenuTokens.outlineOpacity),
                        width: FrameMenuTokens.outlineWidth,
                      ),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: SingleChildScrollView(
                      primary: false,
                      padding: const EdgeInsets.all(FrameMenuTokens.cardPadding),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final entry in widget.route.entries)
                            switch (entry) {
                              FrameMenuItem<T>() => _row(entry, tokens),
                              FrameMenuContent<T>() => entry.child,
                              FrameMenuDivider<T>() => Divider(
                                height: FrameMenuTokens.dividerThickness,
                                thickness: FrameMenuTokens.dividerThickness,
                                color: tokens.border,
                              ),
                            },
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Let the scroll view size itself up to the larger vertical space. After
/// layout, the card's actual height determines the side and its paint origin.
class _MenuPlacement<T> extends FlowDelegate {
  _MenuPlacement(this.anchor, this.padding, this.route) : super(repaint: route.animation);

  final Rect anchor;
  final EdgeInsets padding;
  final FrameAnchoredMenuRoute<T> route;

  double get _above => math.max(0, anchor.top - FrameMenuTokens.anchorGap - padding.top);
  double _below(Size size) => math.max(0, size.height - padding.bottom - anchor.bottom - FrameMenuTokens.anchorGap);

  @override
  BoxConstraints getConstraintsForChild(int i, BoxConstraints constraints) {
    final width = math.min(
      FrameMenuTokens.width,
      math.max(0.0, constraints.maxWidth - padding.horizontal - 2 * FrameMenuTokens.horizontalMargin),
    );
    return BoxConstraints.tightFor(width: width).copyWith(maxHeight: math.max(_above, _below(constraints.biggest)));
  }

  @override
  void paintChildren(FlowPaintingContext context) {
    final size = context.getChildSize(0)!;
    final below = size.height > _above && _below(context.size) > _above;
    final left = padding.left + FrameMenuTokens.horizontalMargin;
    final right = math.max(left, context.size.width - padding.right - FrameMenuTokens.horizontalMargin - size.width);
    final x = anchor.left.clamp(left, right);
    final y = below ? anchor.bottom + FrameMenuTokens.anchorGap : anchor.top - FrameMenuTokens.anchorGap;
    final t = route.animation!.value;
    final scale = route._scale(t);
    final transform = Matrix4.diagonal3Values(scale, scale, 1)
      ..setTranslationRaw(x, below ? y : y - size.height * scale, 0);
    context.paintChild(0, transform: transform, opacity: route._opacity(t));
  }

  @override
  bool shouldRelayout(_MenuPlacement<T> oldDelegate) => anchor != oldDelegate.anchor || padding != oldDelegate.padding;

  @override
  bool shouldRepaint(_MenuPlacement<T> oldDelegate) => shouldRelayout(oldDelegate);
}

/// Measures the trigger in the coordinate system of its navigator's overlay.
Rect? frameMenuAnchorRect(BuildContext? trigger, BuildContext overlay) {
  final button = trigger?.findRenderObject();
  final space = overlay.findRenderObject();
  if (button is! RenderBox || space is! RenderBox || !button.attached || !button.hasSize || !space.attached) {
    return null;
  }
  // A trigger can retain layout while its pane is no longer painted.
  for (RenderObject child = button; child != space;) {
    final parent = child.parent;
    if (parent == null || !parent.paintsChild(child)) return null;
    if (parent is RenderIndexedStack) {
      final index = parent.index;
      if (index == null || parent.getChildrenAsList()[index] != child) return null;
    }
    child = parent;
  }
  final rect = MatrixUtils.transformRect(button.getTransformTo(space), Offset.zero & button.size);
  return rect.isFinite ? rect : null;
}
