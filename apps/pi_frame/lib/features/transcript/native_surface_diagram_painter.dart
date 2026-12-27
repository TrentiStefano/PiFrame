import 'dart:math' as math;
import 'dart:ui' show PathMetric;

import 'package:material_ui/material_ui.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import '../../domain/session/surface_diagram.dart';
import '../../domain/session/surface_flow_layout.dart';
import 'svg_canvas.dart';

const _arrowLength = 9.0;
const _arrowSpread = 0.45;
const _dash = 4.0;
const _edgeLabelWidth = 132.0;

Offset _offset(math.Point<double> point) => Offset(point.x, point.y);

/// Group boxes, edges and their labels, below the node widgets.
class DiagramPainter extends CustomPainter {
  const DiagramPainter({
    required this.graph,
    required this.layout,
    required this.tokens,
    required this.labelStyle,
    required this.textScaler,
    this.selected,
  });

  final FlowGraph graph;
  final FlowLayout layout;
  final FrameTokens tokens;
  final TextStyle labelStyle;
  final TextScaler textScaler;
  final String? selected;

  TextPainter _text(String value, double width, {int lines = 2}) => TextPainter(
    text: TextSpan(text: value, style: labelStyle),
    textDirection: isRightToLeft(value) ? TextDirection.rtl : TextDirection.ltr,
    textScaler: textScaler,
    maxLines: lines,
    ellipsis: '…',
  )..layout(maxWidth: width);

  @override
  void paint(Canvas canvas, Size size) {
    final radius = Radius.circular(tokens.radiusMd);
    final outline = Paint()
      ..style = PaintingStyle.stroke
      ..color = tokens.border;
    for (final group in graph.groups) {
      final box = layout.groups[group.id]!;
      final rect = Rect.fromLTWH(box.left, box.top, box.width, box.height);
      canvas
        ..drawRRect(
          RRect.fromRectAndRadius(rect, radius),
          Paint()..color = tokens.surfaceElevated.withValues(alpha: 0.5),
        )
        ..drawRRect(RRect.fromRectAndRadius(rect, radius), outline);
    }

    final labels = <(TextPainter, Offset)>[];
    for (final (index, edge) in graph.edges.indexed) {
      final route = [for (final point in layout.edges[index]) _offset(point)];
      final marked = selected != null && (edge.from == selected || edge.to == selected);
      final color = marked ? tokens.accent : tokens.textMuted;
      final stroke = Paint()
        ..style = PaintingStyle.stroke
        ..color = color
        ..strokeWidth = edge.kind == FlowLink.thick ? 3 : (marked ? 2 : 1.25);
      final path = Path()..moveTo(route.first.dx, route.first.dy);
      for (final point in route.skip(1)) {
        path.lineTo(point.dx, point.dy);
      }
      final metrics = path.computeMetrics().toList();
      if (edge.kind == FlowLink.dotted) {
        for (final PathMetric metric in metrics) {
          for (var at = 0.0; at < metric.length; at += 2 * _dash) {
            canvas.drawPath(metric.extractPath(at, at + _dash), stroke);
          }
        }
      } else {
        canvas.drawPath(path, stroke);
      }
      if (edge.kind != FlowLink.line) {
        final tip = route.last;
        final direction = (tip - route[route.length - 2]).direction;
        final head = Path()..moveTo(tip.dx, tip.dy);
        for (final side in const [-_arrowSpread, _arrowSpread]) {
          final back = tip - Offset.fromDirection(direction + side, _arrowLength);
          head.lineTo(back.dx, back.dy);
        }
        canvas.drawPath(head..close(), Paint()..color = color);
      }
      if (edge.label.isNotEmpty && metrics.isNotEmpty) {
        final length = metrics.fold(0.0, (sum, metric) => sum + metric.length);
        var left = length / 2;
        for (final metric in metrics) {
          if (left <= metric.length) {
            labels.add((_text(edge.label, _edgeLabelWidth), metric.getTangentForOffset(left)!.position));
            break;
          }
          left -= metric.length;
        }
      }
    }

    // Group titles and labels go over every line, and labels step down past them and one another.
    final placed = <Rect>[];
    void patch(Rect rect, TextPainter label) {
      placed.add(rect);
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, Radius.circular(tokens.radiusSm)),
        Paint()..color = tokens.surface,
      );
      paintDrawingText(canvas, label, rect.topLeft + const Offset(FrameSpace.x1, 0));
    }

    for (final group in graph.groups) {
      final box = layout.groups[group.id]!;
      final title = _text(group.label, box.width - 2 * FrameSpace.x2, lines: 1);
      final corner = Offset(box.left + FrameSpace.x1, box.top + FrameSpace.x1);
      patch(corner & Size(title.width + 2 * FrameSpace.x1, title.height), title);
    }
    for (final (label, anchor) in labels) {
      var rect = Rect.fromCenter(center: anchor, width: label.width + 2 * FrameSpace.x1, height: label.height);
      for (var moved = true; moved;) {
        moved = false;
        for (final other in placed) {
          if (rect.overlaps(other)) {
            rect = rect.shift(Offset(0, other.bottom - rect.top + 1));
            moved = true;
          }
        }
      }
      patch(rect, label);
    }
  }

  @override
  bool shouldRepaint(DiagramPainter old) =>
      !identical(old.graph, graph) ||
      !identical(old.layout, layout) ||
      old.selected != selected ||
      old.tokens != tokens ||
      old.labelStyle != labelStyle ||
      old.textScaler != textScaler;
}
