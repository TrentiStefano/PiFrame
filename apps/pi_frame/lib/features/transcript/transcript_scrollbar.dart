import 'dart:async';
import 'dart:ui' show lerpDouble;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../ui/motion.dart';

/// Keeps the native scrollbar interactive. Only its range is interpolated:
/// scroll input always uses the current pixels, including negative history offsets.
class TranscriptScrollbar extends StatefulWidget {
  const TranscriptScrollbar({super.key, required this.controller, required this.child, this.useHistoryTrack = false});

  final bool useHistoryTrack;
  final ScrollController controller;
  final Widget child;

  @override
  State<TranscriptScrollbar> createState() => _TranscriptScrollbarState();
}

typedef _Range = ({double min, double max});

class _TranscriptScrollbarState extends State<TranscriptScrollbar> with SingleTickerProviderStateMixin {
  final _source = GlobalKey();
  late final AnimationController _transition = AnimationController(vsync: this, duration: FrameMotion.panel)
    ..addListener(_paintRange);
  _Range? _from;
  _Range? _to;
  bool _pressed = false;
  bool _reduced = false;

  _Range get _displayed {
    final progress = FrameMotion.stepFadeCurve.transform(_transition.value);
    final to = _to!;
    final from = _from ?? to;
    // The thumb size is inversely proportional to content length. Weight
    // interpolation in track space so a large page doesn't jump on frame one.
    final viewport = widget.controller.position.viewportDimension;
    final start = viewport + from.max - from.min;
    final end = viewport + to.max - to.min;
    final length = lerpDouble(end, start, progress)!;
    final t = length > 0 ? progress * start / length : progress;
    return (min: lerpDouble(from.min, to.min, t)!, max: lerpDouble(from.max, to.max, t)!);
  }

  void _paintRange() {
    final source = _source.currentContext;
    if (source == null || !widget.controller.hasClients) return;
    final position = widget.controller.position;
    if (!position.hasContentDimensions) return;
    final range = _displayed;
    final metrics = position.copyWith(
      minScrollExtent: range.min,
      maxScrollExtent: range.max,
      pixels: position.pixels.clamp(range.min, range.max),
    );
    ScrollMetricsNotification(metrics: metrics, context: source).dispatch(source);
  }

  bool _accept(ScrollNotification notification) {
    if (notification.depth != 0) return false;
    // The painter receives our interpolated metrics. The transcript and its
    // paging logic continue to receive Flutter's original scroll notifications.
    if (notification.context == _source.currentContext) return true;
    final metrics = notification.metrics;
    final next = (min: metrics.minScrollExtent, max: metrics.maxScrollExtent);
    if (_to != next) {
      final previous = _to == null ? null : _displayed;
      _to = next;
      if (_reduced ||
          previous == null ||
          previous.min == previous.max ||
          next.min == next.max ||
          (next.min == 0 && previous.min == 0)) {
        _from = null;
        _transition.stop();
        return true;
      }
      _from = previous;
      _transition.value = 0;
      if (!_pressed) unawaited(_transition.forward());
      return false;
    }
    if (_from == null || _transition.isCompleted) return true;
    _paintRange();
    return false;
  }

  void _release(PointerEvent event) {
    if (!_pressed) return;
    _pressed = false;
    if (_from != null && !_transition.isCompleted) unawaited(_transition.forward());
  }

  @override
  void dispose() {
    _transition.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.useHistoryTrack) return KeyedSubtree(key: _source, child: widget.child);
    _reduced = FrameMotion.reduced(context);
    return Listener(
      onPointerDown: (event) {
        if (event.kind != PointerDeviceKind.mouse) return;
        // Don't change the track-to-pixel ratio while the thumb is held.
        _pressed = true;
        _transition.stop();
      },
      onPointerUp: _release,
      onPointerCancel: _release,
      child: Scrollbar(
        controller: widget.controller,
        thumbVisibility: true,
        trackVisibility: false,
        interactive: true,
        notificationPredicate: _accept,
        child: KeyedSubtree(key: _source, child: widget.child),
      ),
    );
  }
}
