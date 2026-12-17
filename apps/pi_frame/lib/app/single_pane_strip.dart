import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import '../ui/frame_anchored_menu.dart';
import '../ui/motion.dart';

/// How far the page underneath moves while the page above slides over it, as a
/// share of the strip width (the iOS navigation parallax).
const double kStripUnderPageParallax = 0.3;

/// Width of the zone at each strip edge where an edge swipe starts (#236). Horizontal
/// drags that start further in stay with the page, so scrolling inside it still works.
const double kStripEdgeZoneWidth = 20;

/// Release speed, in logical pixels per second toward the next page, from which an
/// edge swipe completes even before half way.
const double kStripFlickVelocity = 700;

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
///
/// With [edgeSwipes] on and [onSwipe] given, a touch drag that starts within
/// [kStripEdgeZoneWidth] of the left edge moves one page back, from the right edge one
/// page forward (#236). The page follows the finger; a release past half the width or
/// a flick completes the move and reports the new page to [onSwipe], anything else
/// springs back. A completed swipe takes the keyboard down; a cancelled one leaves it.
/// Swipes never start while a route covers the strip (a dialog or a menu).
class SinglePaneStrip extends StatefulWidget {
  const SinglePaneStrip({
    super.key,
    required this.pages,
    required this.index,
    this.header,
    this.edgeSwipes = false,
    this.onSwipe,
  });

  final List<Widget> pages;
  final int index;
  final Widget? header;
  final bool edgeSwipes;
  final ValueChanged<int>? onSwipe;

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

  // The edge swipe in progress: the page it starts on, the page it moves to, and how far
  // the finger has gone toward it, in logical pixels.
  ({int from, int to, double dragged})? _swipe;

  void _startSwipe({required bool fromLeft}) {
    if (ModalRoute.of(context)?.isCurrent == false) return;
    final from = _target.round();
    final to = fromLeft ? from - 1 : from + 1;
    if (to < 0 || to >= widget.pages.length) return;
    _position.stop();
    _position.value = from.toDouble();
    _swipe = (from: from, to: to, dragged: 0);
  }

  void _updateSwipe(double dx, double width) {
    final swipe = _swipe;
    if (swipe == null || width <= 0) return;
    // A swipe back drags to the right, a swipe forward to the left.
    final toward = swipe.to < swipe.from ? dx : -dx;
    final dragged = (swipe.dragged + toward).clamp(0.0, width);
    _swipe = (from: swipe.from, to: swipe.to, dragged: dragged);
    _position.value = swipe.from + (swipe.to - swipe.from) * dragged / width;
  }

  void _endSwipe(double velocity, double width) {
    final swipe = _swipe;
    _swipe = null;
    if (swipe == null) return;
    final toward = swipe.to < swipe.from ? velocity : -velocity;
    final completes = toward > kStripFlickVelocity || (toward > -kStripFlickVelocity && swipe.dragged > width / 2);
    final destination = completes ? swipe.to : swipe.from;
    _target = destination.toDouble();
    if (MediaQuery.disableAnimationsOf(context)) {
      _position.value = _target;
    } else {
      _position.animateTo(_target, duration: FrameMotion.panel, curve: FrameMotion.panelCurve);
    }
    if (!completes) return;
    // The page that held the keyboard has left: take it down now, not while the move could still turn back.
    FocusManager.instance.primaryFocus?.unfocus();
    widget.onSwipe?.call(destination);
  }

  Widget _edgeZone({required bool left, required double width}) => Positioned(
    left: left ? 0 : null,
    right: left ? null : 0,
    top: 0,
    bottom: 0,
    width: kStripEdgeZoneWidth,
    // A drag recognizer, not a press: touch only, and translucent so a tap in the zone still
    // reaches the page below.
    child: RawGestureDetector(
      key: ValueKey(left ? 'strip-edge-left' : 'strip-edge-right'),
      behavior: HitTestBehavior.translucent,
      gestures: {
        HorizontalDragGestureRecognizer: GestureRecognizerFactoryWithHandlers<HorizontalDragGestureRecognizer>(
          () => HorizontalDragGestureRecognizer(supportedDevices: const {PointerDeviceKind.touch}),
          (recognizer) => recognizer
            ..onStart = ((_) => _startSwipe(fromLeft: left))
            ..onUpdate = ((details) => _updateSwipe(details.primaryDelta ?? 0, width))
            ..onEnd = ((details) => _endSwipe(details.primaryVelocity ?? 0, width))
            ..onCancel = (() => _endSwipe(0, width)),
        ),
      },
    ),
  );

  @override
  Widget build(BuildContext context) {
    final overlay = context.tokens.overlay;
    final header = widget.header;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final swipes = widget.edgeSwipes && widget.onSwipe != null && widget.pages.length > 1;
        final strip = ClipRect(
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
        // Always the same Stack, so turning swipes on or off never remounts the pages.
        return Stack(
          fit: StackFit.expand,
          children: [
            strip,
            if (swipes) ...[_edgeZone(left: true, width: width), _edgeZone(left: false, width: width)],
          ],
        );
      },
    );
  }
}
