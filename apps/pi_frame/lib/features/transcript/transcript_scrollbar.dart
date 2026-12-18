import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart' show SchedulerBinding, Ticker;
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import '../../ui/motion.dart';

/// Width of the scrollbar's hit strip at the right edge of the transcript.
const double kTranscriptScrollbarWidth = FrameSpace.x3;

/// Shortest thumb, so a long session still offers something to grab.
const double _minThumbLength = FrameSpace.x6;

/// Drawn thumb width at rest and while hovered or dragged.
const double _restThickness = FrameSpace.x1;
const double _hoverThickness = FrameSpace.x2;

/// Gap between the drawn thumb and the right edge.
const double _edgeGap = 2;

/// Time constants of the thumb settling after an extent estimate changes. The length follows more slowly than the
/// position: a measured tall reply resizes the thumb gradually instead of in one step.
const double _settleTauMs = 80;
const double _lengthTauMs = 240;

/// A fraction difference under half a pixel on a tall track: settling stops there.
const double _fractionEpsilon = 5e-4;

/// How long after the last scroll settling may only follow the scroll direction: longer than the gap between the
/// events of one wheel or trackpad gesture.
const Duration _directionHold = FrameMotionTokens.small;

/// The displayed position and size of the transcript's thumb.
///
/// Lazy, variable-height slivers revise their extents as rows are measured, and history pages extend the range
/// above the center. Mapping the pixels straight onto the track would make the thumb jump or run backwards while the
/// reader scrolls. The thumb instead keeps its own fraction: a scroll moves it toward the end it approaches in
/// proportion to the remaining distance, so it is exact at both ends and never reverses, and estimate revisions are
/// absorbed over [_settleTauMs], only in the direction the reader is moving until scrolling stops.
class TranscriptThumb extends ChangeNotifier {
  double _fraction = 0;
  double _range = 0;
  double _viewport = 0;
  double? _pixels;
  double _min = 0;
  double _max = 0;
  int _direction = 0;
  Duration? _scrolledAt;
  Duration? _settledAt;
  bool _held = false;

  /// Displayed position of the thumb along its travel, 0 at the top.
  double get fraction => _fraction;

  /// Displayed scroll range, which sets the thumb length.
  double get range => _range;

  /// Whether the content scrolls at all.
  bool get visible => _pixels != null && _max > _min && _viewport > 0;

  /// The fraction the current pixels and extents give.
  double get trueFraction => _max > _min ? ((_pixels! - _min) / (_max - _min)).clamp(0.0, 1.0).toDouble() : 0;

  /// Whether the displayed geometry still differs from the true one.
  bool get settling =>
      visible && !_held && ((_fraction - trueFraction).abs() > _fractionEpsilon || !_rangeSettled(_range));

  // A per-mille of the range changes the thumb length by far less than a pixel.
  bool _rangeSettled(double range) => (range - (_max - _min)).abs() <= math.max(0.5, (_max - _min) * 1e-3);

  /// The pixels of the last metrics.
  double get pixels => _pixels ?? 0;
  double get minScrollExtent => _min;
  double get maxScrollExtent => _max;

  /// Thumb length on a track [track] tall.
  double length(double track) {
    if (!visible || track <= 0) return 0;
    return (track * _viewport / (_viewport + _range)).clamp(math.min(_minThumbLength, track), track).toDouble();
  }

  /// Follows new metrics. A [scrolled] change moves the thumb with the content; any other change of pixels or
  /// extents (a layout correction, a measured row, a page) leaves the thumb where it is, to settle from there.
  /// [at] is the time of the change, on the clock [settle] uses.
  void apply({
    required double pixels,
    required double min,
    required double max,
    required double viewport,
    bool scrolled = true,
    Duration? at,
  }) {
    final previous = _pixels;
    _viewport = viewport;
    if (previous == null || _range <= 0 || max <= min) {
      _pixels = pixels;
      _min = min;
      _max = max;
      _range = math.max(0, max - min);
      _fraction = trueFraction;
      notifyListeners();
      return;
    }
    if (!_held && scrolled) {
      final delta = pixels - previous;
      if (delta < 0) {
        final before = previous - min;
        final after = pixels - min;
        _fraction = before <= 0 || after <= 0 ? 0 : _fraction * after / before;
        _direction = -1;
        _scrolledAt = at;
      } else if (delta > 0) {
        final before = max - previous;
        final after = max - pixels;
        _fraction = before <= 0 || after <= 0 ? 1 : 1 - (1 - _fraction) * after / before;
        _direction = 1;
        _scrolledAt = at;
      }
      _fraction = _fraction.clamp(0.0, 1.0);
    }
    _pixels = pixels;
    _min = min;
    _max = max;
    notifyListeners();
  }

  /// Eases the displayed geometry toward the true one, by the time passed since the previous call. Returns whether it
  /// still settles.
  bool settle(Duration at, {bool reduced = false}) {
    final previous = _settledAt;
    _settledAt = at;
    if (!visible || _held) return false;
    final elapsed = previous == null || at < previous ? 0.0 : (at - previous).inMicroseconds / 1000;
    final k = reduced ? 1.0 : 1 - math.exp(-elapsed / _settleTauMs);
    final lengthK = reduced ? 1.0 : 1 - math.exp(-elapsed / _lengthTauMs);
    final target = trueFraction;
    var next = _fraction + (target - _fraction) * k;
    final scrolledAt = _scrolledAt;
    final scrolling = scrolledAt != null && at - scrolledAt < _directionHold;
    if (scrolling && _direction != 0 && (next - _fraction).sign != _direction) next = _fraction;
    if ((next - target).abs() <= _fractionEpsilon) next = target;
    final range = _max - _min;
    var length = _range + (range - _range) * lengthK;
    if (_rangeSettled(length)) length = range;
    if (next == _fraction && length == _range) return settling;
    _fraction = next;
    _range = length;
    notifyListeners();
    return settling;
  }

  /// Holds the thumb at [fraction] while the pointer drags it; the range stays as it was.
  void hold(double fraction) {
    _held = true;
    _fraction = fraction.clamp(0.0, 1.0);
    notifyListeners();
  }

  /// Ends a drag; the thumb settles from where it was dropped.
  void release() {
    _held = false;
    _direction = 0;
    _scrolledAt = null;
  }

  /// Restarts the settling clock, for a ticker that was stopped.
  void resume(Duration at) => _settledAt = at;
}

/// Maps a thumb dragged from [start] (fraction [startFraction] at [startPixels]) to pixels: the part of the track
/// above the grab point covers everything above the grabbed position and the part below everything below it, so the
/// thumb never jumps when grabbed and both ends of the track reach both ends of the content.
double thumbDragPixels({
  required double fraction,
  required double startFraction,
  required double startPixels,
  required double min,
  required double max,
}) {
  if (fraction <= 0) return min;
  if (fraction >= 1) return max;
  final pixels = startPixels.clamp(min, max).toDouble();
  if (fraction <= startFraction) {
    return startFraction <= 0 ? min : min + (pixels - min) * fraction / startFraction;
  }
  return startFraction >= 1 ? max : pixels + (max - pixels) * (fraction - startFraction) / (1 - startFraction);
}

/// The transcript's own scrollbar: a thin thumb at the right edge that follows the scroll position in pixels,
/// independent of messages and pins. Wheel input over it scrolls the transcript; a click on the track pages; the
/// thumb widens while hovered or dragged.
class TranscriptScrollbar extends StatefulWidget {
  const TranscriptScrollbar({super.key, required this.controller, required this.child});

  final ScrollController controller;
  final Widget child;

  @override
  State<TranscriptScrollbar> createState() => _TranscriptScrollbarState();
}

class _TranscriptScrollbarState extends State<TranscriptScrollbar> with TickerProviderStateMixin {
  final _thumb = TranscriptThumb();
  final _visible = ValueNotifier(false);
  late final Ticker _ticker = createTicker((_) => _tick());
  late final AnimationController _hover = AnimationController(vsync: this, duration: FrameMotion.micro);
  bool _reduced = false;
  bool _over = false;

  Drag? _drag;
  int? _pointer;
  double _grab = 0;
  double _startFraction = 0;
  double _startPixels = 0;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_scrolled);
  }

  @override
  void didUpdateWidget(TranscriptScrollbar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_scrolled);
      widget.controller.addListener(_scrolled);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_scrolled);
    _drag?.cancel();
    _ticker.dispose();
    _hover.dispose();
    _thumb.dispose();
    _visible.dispose();
    super.dispose();
  }

  // During a session switch the retiring viewport stays attached until the end of the frame.
  ScrollPosition? get _position => widget.controller.positions.lastOrNull;

  // Frame time, which tests advance with pump and the settling clock shares with scroll events.
  Duration get _now => SchedulerBinding.instance.currentSystemFrameTimeStamp;

  /// A scroll moved the content: the controller notifies only for those, never for layout corrections.
  void _scrolled() => _sync(scrolled: true);

  void _sync({bool scrolled = false}) {
    final position = _position;
    if (position == null || !position.hasContentDimensions || !position.hasViewportDimension) return;
    _thumb.apply(
      pixels: position.pixels,
      min: position.minScrollExtent,
      max: position.maxScrollExtent,
      viewport: position.viewportDimension,
      scrolled: scrolled,
      at: _now,
    );
    if (_visible.value != _thumb.visible) _visible.value = _thumb.visible;
    if (!scrolled) _followHeldEnd(position);
    _startSettling();
  }

  /// A thumb held at either end keeps the content at that end while rows there are measured or a page arrives.
  void _followHeldEnd(ScrollPosition position) {
    final drag = _drag;
    if (drag == null || _pointer == null) return;
    final fraction = _thumb.fraction;
    final target = fraction <= 0
        ? position.minScrollExtent
        : fraction >= 1
        ? position.maxScrollExtent
        : null;
    if (target == null || (position.pixels - target).abs() < 0.5) return;
    final delta = position.pixels - target;
    drag.update(DragUpdateDetails(globalPosition: Offset.zero, delta: Offset(0, delta), primaryDelta: delta));
  }

  void _startSettling() {
    if (!_thumb.settling || _ticker.isActive) return;
    _thumb.resume(_now);
    unawaited(_ticker.start());
  }

  void _tick() {
    if (!_thumb.settle(_now, reduced: _reduced)) _ticker.stop();
  }

  void _setHover(bool value) {
    if (_over == value) return;
    _over = value;
    _animateHover();
  }

  void _animateHover() {
    final target = _over || _pointer != null ? 1.0 : 0.0;
    if (_reduced) {
      _hover.value = target;
    } else {
      unawaited(_hover.animateTo(target, curve: FrameMotion.enterCurve));
    }
  }

  RenderBox get _track => context.findRenderObject()! as RenderBox;

  ({double top, double length, double travel}) _geometry() {
    final height = _track.size.height;
    final length = _thumb.length(height);
    final travel = math.max(0.0, height - length);
    return (top: _thumb.fraction * travel, length: length, travel: travel);
  }

  void _thumbDown(PointerDownEvent event) {
    final position = _position;
    if (_pointer != null || event.buttons != kPrimaryButton || position == null || !_thumb.visible) return;
    _pointer = event.pointer;
    _grab = event.localPosition.dy;
    _startFraction = _thumb.fraction;
    _startPixels = position.pixels;
    _thumb.hold(_startFraction);
    _ticker.stop();
    // A drag activity reports user scrolling, so paging and stream following react as to any other drag.
    _drag = position.drag(
      DragStartDetails(globalPosition: event.position, localPosition: event.localPosition, kind: event.kind),
      () => _drag = null,
    );
    _animateHover();
  }

  void _thumbMove(PointerMoveEvent event) {
    final position = _position;
    if (event.pointer != _pointer || position == null) return;
    final local = _track.globalToLocal(event.position).dy;
    final geometry = _geometry();
    final top = (local - _grab).clamp(0.0, geometry.travel).toDouble();
    final fraction = geometry.travel <= 0 ? 0.0 : top / geometry.travel;
    _thumb.hold(fraction);
    final target = thumbDragPixels(
      fraction: fraction,
      startFraction: _startFraction,
      startPixels: _startPixels,
      min: position.minScrollExtent,
      max: position.maxScrollExtent,
    );
    final delta = position.pixels - target;
    if (delta == 0) return;
    _drag?.update(DragUpdateDetails(globalPosition: event.position, delta: Offset(0, delta), primaryDelta: delta));
  }

  void _thumbUp(PointerEvent event) {
    if (event.pointer != _pointer) return;
    _pointer = null;
    _drag?.end(DragEndDetails(primaryVelocity: 0));
    _drag = null;
    _thumb.release();
    _sync();
    _animateHover();
  }

  void _page(TapUpDetails details) {
    final position = _position;
    if (position == null || !_thumb.visible) return;
    final up = details.localPosition.dy < _geometry().top;
    position.pointerScroll(up ? -position.viewportDimension : position.viewportDimension);
  }

  void _wheel(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || event.scrollDelta.dy == 0) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      if (mounted) _position?.pointerScroll(event.scrollDelta.dy);
    });
  }

  @override
  Widget build(BuildContext context) {
    _reduced = FrameMotion.reduced(context);
    final tokens = context.tokens;
    return Stack(
      fit: StackFit.expand,
      children: [
        NotificationListener<ScrollMetricsNotification>(
          onNotification: (notification) {
            // The metrics of a layout arrive after the frame's scroll update.
            if (notification.depth == 0) _sync();
            return false;
          },
          child: widget.child,
        ),
        Positioned(
          top: 0,
          bottom: 0,
          right: 0,
          width: kTranscriptScrollbarWidth,
          child: ValueListenableBuilder<bool>(
            valueListenable: _visible,
            builder: (context, visible, child) => IgnorePointer(
              ignoring: !visible,
              child: Visibility.maintain(visible: visible, child: child!),
            ),
            child: MouseRegion(
              onEnter: (_) => _setHover(true),
              onExit: (_) => _setHover(false),
              child: Listener(
                onPointerSignal: _wheel,
                child: RepaintBoundary(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      GestureDetector(behavior: HitTestBehavior.opaque, onTapUp: _page),
                      CustomSingleChildLayout(
                        delegate: _ThumbLayout(_thumb),
                        child: Listener(
                          behavior: HitTestBehavior.opaque,
                          onPointerDown: _thumbDown,
                          onPointerMove: _thumbMove,
                          onPointerUp: _thumbUp,
                          onPointerCancel: _thumbUp,
                          child: CustomPaint(
                            key: const ValueKey('transcript-thumb'),
                            painter: _ThumbPainter(
                              hover: _hover,
                              rest: tokens.textSecondary.withValues(alpha: 0.45),
                              active: tokens.textSecondary.withValues(alpha: 0.75),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Lays the thumb out from the model alone: a scroll relays out this box and nothing else.
class _ThumbLayout extends SingleChildLayoutDelegate {
  _ThumbLayout(this.thumb) : super(relayout: thumb);
  final TranscriptThumb thumb;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints.tightFor(width: constraints.maxWidth, height: thumb.length(constraints.maxHeight));

  @override
  Offset getPositionForChild(Size size, Size childSize) =>
      Offset(0, thumb.fraction * math.max(0.0, size.height - childSize.height));

  @override
  bool shouldRelayout(_ThumbLayout oldDelegate) => oldDelegate.thumb != thumb;
}

class _ThumbPainter extends CustomPainter {
  _ThumbPainter({required this.hover, required this.rest, required this.active}) : super(repaint: hover);
  final Animation<double> hover;
  final Color rest;
  final Color active;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.height <= 0) return;
    final t = hover.value;
    final width = lerpDouble(_restThickness, _hoverThickness, t)!;
    final rect = Rect.fromLTWH(size.width - _edgeGap - width, 0, width, size.height);
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, Radius.circular(width / 2)),
      Paint()..color = Color.lerp(rest, active, t)!,
    );
  }

  @override
  bool shouldRepaint(_ThumbPainter oldDelegate) =>
      oldDelegate.hover != hover || oldDelegate.rest != rest || oldDelegate.active != active;
}
