import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import '../ui/frame_anchored_menu.dart';
import '../ui/motion.dart';

/// How far the page underneath moves while the page above slides over it, as a
/// share of the strip width (the iOS navigation parallax).
const double kStripUnderPageParallax = 0.3;

/// The single-pane layout's pages in one row (ADR 0030): page 0 is the sessions
/// list, the pages after it the workspace panes. [index] is the page to show;
/// changing it slides the strip there with the panel motion tokens, from where
/// it is now, so a new index mid-move turns the slide round at once.
///
/// A page above slides over the one below, which moves by
/// [kStripUnderPageParallax] and is dimmed, as in iOS navigation. Every page stays
/// mounted, so scroll positions, selections and unsaved text survive a move;
/// pages out of view are offstage and their tickers stop.
///
/// [header] sits above pages 1 and on (the pane selector). It belongs to the
/// session, so it slides in with page 1 over the sessions list.
class SinglePaneStrip extends StatefulWidget {
  const SinglePaneStrip({super.key, required this.pages, required this.index, this.header});

  final List<Widget> pages;
  final int index;
  final Widget? header;

  @override
  State<SinglePaneStrip> createState() => SinglePaneStripState();
}

class SinglePaneStripState extends State<SinglePaneStrip> with SingleTickerProviderStateMixin {
  late final AnimationController _position;
  // The page the strip is moving to, or rests on.
  late double _target;

  int get _clampedIndex => widget.index.clamp(0, widget.pages.length - 1);

  @override
  void initState() {
    super.initState();
    _target = _clampedIndex.toDouble();
    _position = AnimationController.unbounded(vsync: this, value: _target);
  }

  /// The strip position in pages: a whole number at rest, between two pages while moving.
  @visibleForTesting
  double get position => _position.value;

  @override
  void didUpdateWidget(SinglePaneStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    final target = _clampedIndex.toDouble();
    if (target == _target) return;
    _target = target;
    // A menu anchored on the page that leaves closes as the move starts, not when it ends.
    final navigator = Navigator.maybeOf(context);
    if (navigator != null) WidgetsBinding.instance.addPostFrameCallback((_) => _closeAnchoredMenus(navigator));
    // A page that went away (the session closed) is left at once; reduced motion jumps.
    if (_position.value > widget.pages.length - 1 || MediaQuery.disableAnimationsOf(context)) {
      _position.value = target;
      return;
    }
    // From wherever the strip is now, so a tap mid-move turns it round on the next frame.
    _position.animateTo(target, duration: FrameMotion.panel, curve: FrameMotion.panelCurve);
  }

  /// Removes the anchored menus on top of [navigator] at once, as a menu does itself when
  /// its trigger is no longer painted.
  static void _closeAnchoredMenus(NavigatorState navigator) {
    if (!navigator.mounted) return;
    while (true) {
      Route<dynamic>? top;
      navigator.popUntil((route) {
        top = route;
        return true;
      });
      final menu = top;
      if (menu is! FrameAnchoredMenuRoute || !menu.isActive) return;
      navigator.removeRoute(menu);
    }
  }

  @override
  void dispose() {
    _position.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final overlay = context.tokens.overlay;
    final header = widget.header;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        return ClipRect(
          child: AnimatedBuilder(
            animation: _position,
            builder: (context, _) {
              final position = _position.value;
              // Horizontal offset and dim of page [i] at strip position [at], or null
              // when it is out of view. Pages from 1 on move inside the workspace, which
              // itself slides over the sessions list, so they see a position of at least 1.
              (double, double)? place(int i) {
                final at = i == 0 ? position : math.max(position, 1.0);
                final distance = i - at;
                if (distance >= 1 || distance <= -1) return null;
                if (distance >= 0) return (distance * width, 0);
                return (distance * width * kStripUnderPageParallax, -distance);
              }

              Widget page(int i, Widget child) {
                final placed = place(i);
                final shown = placed != null;
                return Offstage(
                  offstage: !shown,
                  child: TickerMode(
                    enabled: shown,
                    child: IgnorePointer(
                      ignoring: i != _clampedIndex,
                      child: Transform.translate(
                        offset: Offset(placed?.$1 ?? 0, 0),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            child,
                            IgnorePointer(
                              child: Opacity(
                                opacity: (placed?.$2 ?? 0).clamp(0.0, 1.0),
                                child: ColoredBox(color: overlay),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              }

              final workspace = Column(
                children: [
                  ?header,
                  Expanded(
                    child: Stack(
                      fit: StackFit.expand,
                      children: [for (var i = 1; i < widget.pages.length; i++) page(i, widget.pages[i])],
                    ),
                  ),
                ],
              );
              // The header rides with page 1 while it slides over the sessions list.
              final at = position;
              final headerShift = at < 1 ? (1 - at).clamp(0.0, 1.0) * width : 0.0;
              return Stack(
                fit: StackFit.expand,
                children: [
                  page(0, widget.pages[0]),
                  if (widget.pages.length > 1)
                    Offstage(
                      offstage: at <= 0,
                      child: Transform.translate(
                        offset: Offset(headerShift, 0),
                        child: IgnorePointer(ignoring: _clampedIndex == 0, child: workspace),
                      ),
                    ),
                ],
              );
            },
          ),
        );
      },
    );
  }
}
