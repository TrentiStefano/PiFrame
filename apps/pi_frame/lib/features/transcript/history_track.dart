import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport, SliverMultiBoxAdaptorParentData;
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import '../../domain/session/session_state.dart';

/// Retained rows are attached but have no position in the sliver. Look
/// through the delegate's repaint and semantics wrappers before measuring.
bool historyRowLaidOut(RenderBox box) {
  if (!box.attached || !box.hasSize) return false;
  while (box.parent is RenderBox) {
    box = box.parent! as RenderBox;
  }
  final data = box.parentData;
  return data is SliverMultiBoxAdaptorParentData && !data.keptAlive;
}

/// Project laid-out rows onto the same message indices as session.getPins.
/// A collapsed step row spans the messages it represents.
class HistoryScale {
  HistoryScale(this.count, List<SessionEntry> entries, List<String> rows) {
    var index = count;
    final offsets = <String, int>{};
    for (final entry in entries.reversed) {
      if (entry.role == 'user' || entry.role == 'assistant') index--;
      offsets[entry.id] = index;
    }
    first = math.max(0, index);
    var end = count;
    for (final key in rows.reversed) {
      if (key == 'banner') continue;
      final start = offsets[key] ?? (key.startsWith('steps_') ? offsets[key.substring(6)] : null);
      if (start == null) continue;
      spans[key] = (start: math.max(0, start), end: end);
      end = math.max(0, start);
    }
  }

  final int count;
  late final int first;
  final spans = <String, ({int start, int end})>{};

  ({String key, double part})? target(double fraction) {
    final message = fraction * count;
    for (final row in spans.entries) {
      final span = row.value;
      if (span.end > span.start && message >= span.start) {
        return (key: row.key, part: ((message - span.start) / (span.end - span.start)).clamp(0.0, 1.0));
      }
    }
    return null;
  }
}

/// One position shared by the handle and the hit targets alongside it.
typedef ThumbRange = ({double top, double length});

/// Position the existing hit target and thumb without rebuilding either
/// for every scroll update. The track is the same size as the viewport.
class _ThumbLayout extends SingleChildLayoutDelegate {
  _ThumbLayout(this.range) : super(relayout: range);
  final ValueListenable<ThumbRange> range;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints.tightFor(width: FrameSpace.x3, height: range.value.length);

  @override
  Offset getPositionForChild(Size size, Size childSize) => Offset(size.width - childSize.width, range.value.top);

  @override
  bool shouldRelayout(_ThumbLayout oldDelegate) => oldDelegate.range != range;
}

class HistoryTrack extends StatefulWidget {
  const HistoryTrack({
    super.key,
    required this.scale,
    required this.controller,
    required this.boxes,
    required this.onSeek,
    required this.child,
  });
  final HistoryScale scale;
  final ScrollController controller;
  final Map<String, RenderBox> boxes;
  final Future<void> Function(double) onSeek;
  final Widget? child;

  @override
  State<HistoryTrack> createState() => _HistoryTrackState();

  static ValueListenable<ThumbRange> rangeOf(BuildContext context) =>
      context.findAncestorStateOfType<_HistoryTrackState>()!._range;
}

class _HistoryTrackState extends State<HistoryTrack> {
  final _range = ValueNotifier<ThumbRange>((top: 0, length: 0));
  bool _scheduled = false;
  int? _pointer;
  int _revision = 0;
  bool _seeking = false;
  double _grab = 0;
  double _length = 0;
  (double, double, int)? _dimensions;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_schedule);
    _schedule();
  }

  @override
  void didUpdateWidget(HistoryTrack oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.controller != oldWidget.controller) {
      oldWidget.controller.removeListener(_schedule);
      widget.controller.addListener(_schedule);
    }
    _schedule();
  }

  @override
  void dispose() {
    widget.controller.removeListener(_schedule);
    _range.dispose();
    super.dispose();
  }

  void _schedule() {
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (mounted) _measure();
    });
  }

  void _measure() {
    if (_pointer != null || _seeking || !widget.controller.hasClients) return;
    final position = widget.controller.position;
    if (!position.hasContentDimensions) return;
    final height = position.viewportDimension;
    if (height <= 0) return;
    // The track spans the viewport. Stop each transform there instead
    // of walking through the entire app shell for every mounted row.
    RenderAbstractViewport? viewport;
    final scale = widget.scale;
    // Only the row at the viewport midpoint determines the pin coordinate.
    // Use the nearest boundary for padding or a live tail with no index.
    var distance = double.infinity;
    double? center;
    for (final row in widget.boxes.entries) {
      final box = row.value;
      final span = scale.spans[row.key];
      if (span == null || !historyRowLaidOut(box) || box.size.height <= 0) continue;
      viewport ??= RenderAbstractViewport.of(box);
      final top = box.localToGlobal(Offset.zero, ancestor: viewport).dy;
      final bottom = top + box.size.height;
      final y = (height / 2).clamp(top, bottom);
      final gap = (height / 2 - y).abs();
      if (gap >= distance) continue;
      distance = gap;
      center = span.start + (span.end - span.start) * (y - top) / box.size.height;
      if (gap == 0) break;
    }
    // Visible message count varies sharply between paragraphs and folded
    // tool runs. Estimate the whole session once per viewport and count.
    // Paging and sliver estimate revisions must not resize a moving handle.
    final dimensions = (height, viewport?.paintBounds.width ?? _dimensions?.$2 ?? 0.0, scale.count);
    if (_dimensions != dimensions) {
      final loaded = scale.count - scale.first;
      final extent = position.maxScrollExtent - position.minScrollExtent + height;
      if (loaded <= 0 || extent <= 0) return;
      _length = (height * height / extent * loaded / scale.count)
          .clamp(math.min(FrameSpace.x6, height), height)
          .toDouble();
      _dimensions = dimensions;
    }

    final travel = height - _length;
    final double top;
    if (position.extentAfter == 0) {
      top = travel;
    } else if (position.extentBefore == 0 && scale.first == 0) {
      top = 0;
    } else if (center != null) {
      final aligned = (height * center / scale.count - _length / 2).clamp(0.0, travel);
      // Approach the ends continuously even when the last half-screen
      // contains many more messages than the rest of the session.
      final edge = math.min(height / 2, (position.maxScrollExtent - position.minScrollExtent) / 2);
      if (scale.first == 0 && position.extentBefore < edge) {
        top = aligned * position.extentBefore / edge;
      } else if (position.extentAfter < edge) {
        top = travel - (travel - aligned) * position.extentAfter / edge;
      } else {
        top = aligned;
      }
    } else {
      return;
    }
    _range.value = (top: top, length: _length);
  }

  void _move(PointerEvent event) {
    if (event.pointer != _pointer) return;
    final track = context.findRenderObject()! as RenderBox;
    final height = track.size.height;
    final length = _range.value.length;
    final top = (track.globalToLocal(event.position).dy - _grab).clamp(0.0, math.max(0.0, height - length)).toDouble();
    _range.value = (top: top, length: length);
    final target = top == 0
        ? 0.0
        : top >= height - length
        ? 1.0
        : (top + length / 2) / height;
    final revision = ++_revision;
    _seeking = true;
    unawaited(
      widget.onSeek(target).whenComplete(() {
        if (!mounted || revision != _revision) return;
        _seeking = false;
        _measure();
      }),
    );
  }

  void _release(PointerEvent event) {
    if (event.pointer != _pointer) return;
    _pointer = null;
    _measure();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return SizedBox(
      width: FrameSpace.x6,
      child: Listener(
        onPointerSignal: (event) {
          if (event is! PointerScrollEvent || event.scrollDelta.dy == 0) return;
          GestureBinding.instance.pointerSignalResolver.register(event, (_) {
            if (mounted && widget.controller.hasClients) widget.controller.position.pointerScroll(event.scrollDelta.dy);
          });
        },
        child: RepaintBoundary(
          child: Stack(
            children: [
              Positioned.fill(
                left: FrameSpace.x3,
                child: InkWell(
                  canRequestFocus: false,
                  overlayColor: WidgetStatePropertyAll(tokens.surfaceElevated.withValues(alpha: 0)),
                  onTapUp: (details) {
                    if (!widget.controller.hasClients) return;
                    final position = widget.controller.position;
                    final delta = details.localPosition.dy < _range.value.top
                        ? -position.viewportDimension
                        : position.viewportDimension;
                    position.pointerScroll(delta);
                  },
                ),
              ),
              if (widget.child != null) Positioned.fill(child: widget.child!),
              Positioned.fill(
                child: CustomSingleChildLayout(
                  delegate: _ThumbLayout(_range),
                  child: MouseRegion(
                    cursor: SystemMouseCursors.grab,
                    child: Listener(
                      behavior: HitTestBehavior.opaque,
                      onPointerDown: (event) {
                        if (_pointer != null || event.buttons != kPrimaryButton) return;
                        _pointer = event.pointer;
                        _grab = event.localPosition.dy;
                      },
                      onPointerMove: _move,
                      onPointerUp: _release,
                      onPointerCancel: _release,
                      child: Center(
                        child: Container(
                          key: const ValueKey('history-thumb'),
                          width: FrameSpace.x1,
                          height: double.infinity,
                          decoration: BoxDecoration(
                            color: tokens.textSecondary.withValues(alpha: 0.65),
                            borderRadius: BorderRadius.circular(tokens.radiusSm),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
