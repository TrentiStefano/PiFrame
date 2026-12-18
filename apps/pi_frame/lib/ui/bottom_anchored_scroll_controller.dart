import 'dart:async';

import 'package:flutter/widgets.dart';

import 'motion.dart';

/// A [ScrollController] that keeps its view pinned to the bottom while the
/// content grows.
///
/// The correction runs during layout ([ScrollPosition.applyContentDimensions]),
/// so the new content and the new offset are painted in the same frame. A
/// post-frame `jumpTo` instead paints one or more frames at a stale offset,
/// which shows as jitter while text streams in.
class BottomAnchoredScrollController extends ScrollController {
  BottomAnchoredScrollController({
    super.initialScrollOffset,
    super.keepScrollOffset,
    super.debugLabel,
    this.shouldAnchorToBottom,
    this.anchorTolerance = 50,
    this.forwardExtent,
    this.smoothWheel,
  });

  /// When this returns false the position does not follow new content.
  bool Function()? shouldAnchorToBottom;

  /// Content length from the center sliver to the end of a two-sided
  /// viewport. Needed when the newest rows alone are shorter than the view.
  final double? Function()? forwardExtent;

  /// Opt in to interpolating coarse desktop wheel ticks.
  final bool Function()? smoothWheel;

  /// Maximum distance from the bottom (in logical pixels) at which the view
  /// still counts as "at the bottom" and follows new content.
  final double anchorTolerance;

  @override
  ScrollPosition createScrollPosition(ScrollPhysics physics, ScrollContext context, ScrollPosition? oldPosition) {
    return _BottomAnchoredScrollPosition(
      physics: physics,
      context: context,
      oldPosition: oldPosition,
      shouldAnchorToBottom: () => shouldAnchorToBottom?.call() ?? true,
      anchorTolerance: anchorTolerance,
      forwardExtent: forwardExtent,
      smoothWheel: smoothWheel,
    );
  }
}

class _BottomAnchoredScrollPosition extends ScrollPositionWithSingleContext {
  _BottomAnchoredScrollPosition({
    required super.physics,
    required super.context,
    super.oldPosition,
    required this.shouldAnchorToBottom,
    required this.anchorTolerance,
    required this.forwardExtent,
    required this.smoothWheel,
  });

  final bool Function() shouldAnchorToBottom;
  final double? Function()? forwardExtent;
  final double anchorTolerance;

  final bool Function()? smoothWheel;
  ScrollActivity? _wheelActivity;
  double _wheelTarget = 0;

  @override
  void pointerScroll(double delta) {
    // Leave precision input and track page clicks synchronous. Windows
    // mouse wheels commonly send a whole 100 logical pixels in one event.
    if (delta.abs() < 80 || delta.abs() > 240 || delta.abs() >= viewportDimension || smoothWheel?.call() != true) {
      super.pointerScroll(delta);
      return;
    }
    // Carry only uninterrupted motion in the same direction. Flutter
    // replaces the activity on drag, jump, ballistic movement or completion.
    final pending = _wheelActivity != null && identical(activity, _wheelActivity) ? _wheelTarget - pixels : 0.0;
    final target = (pixels + delta + (pending.sign == delta.sign ? pending : 0.0)).clamp(
      minScrollExtent,
      maxScrollExtent,
    );
    final remaining = target - pixels;
    if (remaining.abs() <= 40) {
      super.pointerScroll(remaining);
      return;
    }
    // Move on the input frame, preserving user direction notifications
    // for stream following and page prefetch. Bound the outstanding motion
    // so even a fast burst stops within one tick of the pointer.
    final tail = (remaining * 0.6).clamp(-72.0, 72.0);
    super.pointerScroll(remaining - tail);
    _wheelTarget = target;
    unawaited(animateTo(target, duration: FrameMotion.micro, curve: FrameMotion.inputCurve));
    _wheelActivity = activity;
  }

  @override
  bool applyContentDimensions(double minScrollExtent, double maxScrollExtent) {
    // Flutter clamps the forward extent to zero. With history above the
    // center the actual bottom can be negative. Use it for wheel bounds,
    // following, and resizing alike, so no blank space opens below the tail.
    if (maxScrollExtent == 0 && minScrollExtent < 0) {
      final length = forwardExtent?.call();
      if (length != null) {
        maxScrollExtent = (length - viewportDimension).clamp(minScrollExtent, 0.0).toDouble();
      }
    }
    final oldMax = hasContentDimensions ? this.maxScrollExtent : null;
    final isDragging = activity is DragScrollActivity;
    final isAtBottom =
        !isDragging && oldMax != null && shouldAnchorToBottom() && (oldMax - pixels).abs() <= anchorTolerance;

    final oldPixels = pixels;
    final applied = super.applyContentDimensions(minScrollExtent, maxScrollExtent);

    if (isAtBottom && maxScrollExtent != oldMax) {
      final delta = maxScrollExtent - oldMax;
      if (delta != 0) {
        // Flutter may already have clamped pixels when the extent shrinks.
        final newPixels = (oldPixels + delta).clamp(minScrollExtent, maxScrollExtent);
        final correction = newPixels - pixels;
        if (correction.abs() > 0.01) {
          correctBy(correction);
          return false;
        }
      }
    }
    return applied;
  }
}
