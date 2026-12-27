import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:pi_frame_protocol/pi_frame_protocol.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import '../../domain/session/surface_chart.dart';
import 'svg_canvas.dart';

/// Colour, marker, dash and fill pattern of the series or slice at one position.
/// The marker and pattern tell them apart without colour.
final class ChartSeriesStyle {
  ChartSeriesStyle(this.index, FrameTokens tokens)
    : color = [
        tokens.accent,
        tokens.warning,
        tokens.success,
        tokens.danger,
        tokens.textPrimary,
        tokens.textMuted,
      ][index % 6];

  final int index;
  final Color color;

  List<double> get dashes => const [
    <double>[],
    <double>[FrameSpace.x2, FrameSpace.x1],
    <double>[_fine, FrameSpace.x1],
    <double>[FrameSpace.x3, FrameSpace.x1, _fine, FrameSpace.x1],
    <double>[FrameSpace.x4, FrameSpace.x2],
    <double>[_fine, FrameSpace.x2],
  ][index % 6];

  static const _fine = 2.0;
  static const _marker = 3.5;
  static const _hatchGap = 6.0;

  /// A circle, square, triangle, diamond, cross or ring.
  void marker(Canvas canvas, Offset at, {double scale = 1}) {
    final r = _marker * scale;
    final paint = Paint()
      ..color = color
      ..strokeWidth = _fine;
    switch (index % 6) {
      case 0:
        canvas.drawCircle(at, r, paint);
      case 1:
        canvas.drawRect(Rect.fromCircle(center: at, radius: r * 0.9), paint);
      case 2:
        canvas.drawPath(
          Path()..addPolygon([at + Offset(0, -r * 1.2), at + Offset(r * 1.1, r), at + Offset(-r * 1.1, r)], true),
          paint,
        );
      case 3:
        canvas.drawPath(
          Path()..addPolygon([
            at + Offset(0, -r * 1.3),
            at + Offset(r * 1.3, 0),
            at + Offset(0, r * 1.3),
            at + Offset(-r * 1.3, 0),
          ], true),
          paint,
        );
      case 4:
        canvas.drawLine(at + Offset(-r, -r), at + Offset(r, r), paint);
        canvas.drawLine(at + Offset(-r, r), at + Offset(r, -r), paint);
      default:
        canvas.drawCircle(at, r, paint..style = PaintingStyle.stroke);
    }
  }

  /// A filled area: plain, diagonal, level, upright or dotted by position.
  void fill(Canvas canvas, Path path, Color ground) {
    canvas.drawPath(path, Paint()..color = color);
    final pattern = index % 5;
    if (pattern == 0) return;
    final bounds = path.getBounds();
    final paint = Paint()
      ..color = ground
      ..strokeWidth = _fine / 2 + 0.5;
    canvas
      ..save()
      ..clipPath(path);
    switch (pattern) {
      case 1:
        for (var x = bounds.left - bounds.height; x < bounds.right; x += _hatchGap) {
          canvas.drawLine(Offset(x, bounds.bottom), Offset(x + bounds.height, bounds.top), paint);
        }
      case 2:
        for (var y = bounds.top + _hatchGap / 2; y < bounds.bottom; y += _hatchGap) {
          canvas.drawLine(Offset(bounds.left, y), Offset(bounds.right, y), paint);
        }
      case 3:
        for (var x = bounds.left + _hatchGap / 2; x < bounds.right; x += _hatchGap) {
          canvas.drawLine(Offset(x, bounds.top), Offset(x, bounds.bottom), paint);
        }
      default:
        for (var y = bounds.top + _hatchGap / 2; y < bounds.bottom; y += _hatchGap) {
          for (var x = bounds.left + _hatchGap / 2; x < bounds.right; x += _hatchGap) {
            canvas.drawCircle(Offset(x, y), _fine * 0.75, paint);
          }
        }
    }
    canvas.restore();
  }
}

/// The legend's copy of a series' look: a line with its marker, or a filled square.
class ChartSwatch extends CustomPainter {
  const ChartSwatch(this.style, {required this.line, required this.hidden, required this.tokens});

  final ChartSeriesStyle style;
  final bool line;
  final bool hidden;
  final FrameTokens tokens;

  @override
  void paint(Canvas canvas, Size size) {
    final box = Path()..addRect(Offset.zero & size);
    if (hidden) {
      canvas.drawPath(
        box,
        Paint()
          ..style = PaintingStyle.stroke
          ..color = tokens.textMuted,
      );
    } else if (line) {
      final middle = size.height / 2;
      _dashed(
        canvas,
        Path()
          ..moveTo(0, middle)
          ..lineTo(size.width, middle),
        style,
      );
      style.marker(canvas, Offset(size.width / 2, middle));
    } else {
      style.fill(canvas, box, tokens.surface);
    }
  }

  @override
  bool shouldRepaint(ChartSwatch old) => old.style.color != style.color || old.hidden != hidden;
}

void _dashed(Canvas canvas, Path path, ChartSeriesStyle style) {
  final paint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 2
    ..color = style.color;
  final dashes = style.dashes;
  if (dashes.isEmpty) {
    canvas.drawPath(path, paint);
    return;
  }
  for (final metric in path.computeMetrics()) {
    var start = 0.0;
    for (var i = 0; start < metric.length; i++) {
      final length = dashes[i % dashes.length];
      if (i.isEven) canvas.drawPath(metric.extractPath(start, start + length), paint);
      start += length;
    }
  }
}

/// One thing the pointer or keyboard can rest on: a category, a slice or a point.
typedef ChartStop = ({int index, int? series});

/// Where one chart's marks fall in a given size, for painting and hit testing.
abstract class ChartPlot {
  ChartPlot(this.tokens);

  final FrameTokens tokens;

  /// In keyboard order.
  List<ChartStop> get stops;

  /// The stop under [position], if any.
  int? stopAt(Offset position, Size size);

  void paint(Canvas canvas, Size size, {required ChartStop? cursor, required ChartSelection? selection});

  static bool _selected(ChartSelection? selection, int index, int? series) =>
      selection != null && selection.series == series && index >= selection.first && index <= selection.last;
}

/// Value axis shared by the charts that have one.
abstract class _AxisPlot extends ChartPlot {
  _AxisPlot(super.tokens, this.style, this.scaler, this.values);

  final TextStyle style;
  final TextScaler scaler;
  final ChartAxis values;

  TextPainter _label(String text, {double maxWidth = double.infinity}) => TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: TextDirection.ltr,
    textScaler: scaler,
    maxLines: 1,
    ellipsis: '…',
  )..layout(maxWidth: maxWidth);

  late final List<TextPainter> _ticks = [
    for (final tick in values.ticks) _label(formatChartValue(tick, digits: 2), maxWidth: FrameSpace.x12 * 1.5),
  ];

  Rect area(Size size) {
    final left = _ticks.fold<double>(0, (width, tick) => math.max(width, tick.width)) + FrameSpace.x2;
    final line = _ticks.first.height;
    return Rect.fromLTRB(left, line / 2, size.width - FrameSpace.x1, size.height - line - FrameSpace.x1);
  }

  double y(Rect area, num value) => area.bottom - values.fraction(value) * area.height;

  void paintValueAxis(Canvas canvas, Rect area) {
    for (final (index, tick) in values.ticks.indexed) {
      final at = y(area, tick);
      canvas.drawLine(
        Offset(area.left, at),
        Offset(area.right, at),
        Paint()..color = tick == 0 ? tokens.borderStrong : tokens.border,
      );
      final label = _ticks[index];
      paintDrawingText(canvas, label, Offset(area.left - FrameSpace.x2 - label.width, at - label.height / 2));
    }
  }

  void paintBelow(Canvas canvas, Rect area, String text, double center, double width) {
    final label = _label(text, maxWidth: math.max(0, width));
    final left = (center - label.width / 2).clamp(0.0, math.max(0.0, area.right - label.width));
    paintDrawingText(canvas, label, Offset(left.toDouble(), area.bottom + FrameSpace.x1));
  }
}

/// Line, bar and area charts over named categories.
class CategoryPlot extends _AxisPlot {
  CategoryPlot._(super.tokens, super.style, super.scaler, super.values, this.chart, this.shown, this.bands);

  factory CategoryPlot(
    SurfaceChart chart,
    Set<int> hidden, {
    required FrameTokens tokens,
    required TextStyle style,
    required TextScaler scaler,
  }) {
    final shown = [
      for (var index = 0; index < chart.series.length; index++)
        if (!hidden.contains(index)) index,
    ];
    final series = [for (final index in shown) chart.series[index].values];
    final bands = chartBands(series, stacked: chart.stacked);
    // Bars and areas are read from zero. A line may start near its values.
    final ends = chart.kind == 'line'
        ? [for (final values in series) ...values.whereType<num>()]
        : [
            0,
            for (final values in bands)
              for (final band in values) ...[?band?.low, ?band?.high],
          ];
    final axis = ends.isEmpty ? ChartAxis.fit(0, 0) : ChartAxis.fit(ends.reduce(math.min), ends.reduce(math.max));
    return CategoryPlot._(tokens, style, scaler, axis, chart, shown, bands);
  }

  final SurfaceChart chart;

  /// Positions of the visible series, in the order of [bands].
  final List<int> shown;
  final List<List<ChartBand?>> bands;

  static const _minLabelWidth = FrameSpace.x12;
  static const _maxMarkers = 40;

  @override
  late final List<ChartStop> stops = [
    for (var index = 0; index < chart.categories.length; index++) (index: index, series: null),
  ];

  double _x(Rect area, int index) => area.left + (index + 0.5) * area.width / chart.categories.length;

  @override
  int? stopAt(Offset position, Size size) {
    final plot = area(size);
    if (stops.isEmpty || position.dx < plot.left || position.dx > plot.right) return null;
    return ((position.dx - plot.left) / plot.width * stops.length).floor().clamp(0, stops.length - 1);
  }

  @override
  void paint(Canvas canvas, Size size, {required ChartStop? cursor, required ChartSelection? selection}) {
    final plot = area(size);
    final count = chart.categories.length;
    if (count == 0) return;
    final slot = plot.width / count;
    for (var index = 0; index < count; index++) {
      if (ChartPlot._selected(selection, index, null)) {
        canvas.drawRect(
          Rect.fromLTWH(plot.left + index * slot, plot.top, slot, plot.height),
          Paint()..color = tokens.accent.withValues(alpha: 0.18),
        );
      }
    }
    paintValueAxis(canvas, plot);
    final every = math.max(1, (_minLabelWidth / slot).ceil());
    for (var index = 0; index < count; index += every) {
      paintBelow(canvas, plot, chart.categories[index], _x(plot, index), slot * every - FrameSpace.x1);
    }
    switch (chart.kind) {
      case 'bar':
        _bars(canvas, plot, slot);
      case 'area':
        _areas(canvas, plot);
        _lines(canvas, plot);
      default:
        _lines(canvas, plot);
    }
    if (cursor != null && cursor.index < count) {
      final x = _x(plot, cursor.index);
      canvas.drawLine(Offset(x, plot.top), Offset(x, plot.bottom), Paint()..color = tokens.textSecondary);
    }
  }

  void _bars(Canvas canvas, Rect plot, double slot) {
    final group = slot * 0.8;
    final width = chart.stacked || shown.isEmpty ? group : group / shown.length;
    for (final (order, series) in shown.indexed) {
      final look = ChartSeriesStyle(series, tokens);
      for (final (index, band) in bands[order].indexed) {
        if (band == null) continue;
        final left = plot.left + index * slot + (slot - group) / 2 + (chart.stacked ? 0 : order * width);
        final top = y(plot, band.high);
        // A zero still shows as a thin mark, so it differs from a missing value.
        final bottom = math.max(y(plot, band.low), top + 1);
        look.fill(
          canvas,
          Path()..addRect(Rect.fromLTRB(left, top, left + math.max(1, width - 1), bottom)),
          tokens.surface,
        );
      }
    }
  }

  /// The runs of categories that have a value, so a missing value leaves a gap.
  Iterable<List<int>> _runs(List<ChartBand?> values) sync* {
    var run = <int>[];
    for (var index = 0; index < values.length; index++) {
      if (values[index] != null) {
        run.add(index);
      } else if (run.isNotEmpty) {
        yield run;
        run = <int>[];
      }
    }
    if (run.isNotEmpty) yield run;
  }

  /// A stacked area counts a missing value as zero so the areas above it stay whole.
  List<List<ChartBand?>> get _filled => chart.stacked
      ? chartBands([
          for (final series in shown) [for (final value in chart.series[series].values) value ?? 0],
        ], stacked: true)
      : bands;

  void _areas(Canvas canvas, Rect plot) {
    final filled = _filled;
    for (final (order, series) in shown.indexed) {
      final color = ChartSeriesStyle(series, tokens).color.withValues(alpha: chart.stacked ? 0.35 : 0.18);
      final values = chart.series[series].values;
      for (final run in _runs(filled[order])) {
        final path = Path()
          ..addPolygon([
            for (final index in run) Offset(_x(plot, index), y(plot, _end(filled[order][index]!, values[index]))),
            for (final index in run.reversed)
              Offset(_x(plot, index), y(plot, _base(filled[order][index]!, values[index]))),
          ], true);
        canvas.drawPath(path, Paint()..color = color);
      }
    }
  }

  /// The end of the band away from zero, where the series' line runs.
  static num _end(ChartBand band, Object? value) => value is num && value < 0 ? band.low : band.high;
  static num _base(ChartBand band, Object? value) => value is num && value < 0 ? band.high : band.low;

  void _lines(Canvas canvas, Rect plot) {
    final filled = chart.stacked ? _filled : bands;
    for (final (order, series) in shown.indexed) {
      final look = ChartSeriesStyle(series, tokens);
      final values = chart.series[series].values;
      Offset point(int index) => Offset(
        _x(plot, index),
        y(plot, chart.stacked ? _end(filled[order][index]!, values[index]) : values[index]! as num),
      );
      for (final run in _runs(bands[order])) {
        if (run.length > 1) {
          _dashed(canvas, Path()..addPolygon([for (final index in run) point(index)], false), look);
        }
        if (run.length == 1 || values.length <= _maxMarkers) {
          for (final index in run) {
            look.marker(canvas, point(index));
          }
        }
      }
    }
  }
}

/// Scatter series over two value axes.
class ScatterPlot extends _AxisPlot {
  ScatterPlot._(super.tokens, super.style, super.scaler, super.values, this.chart, this.across, this.stops);

  factory ScatterPlot(
    SurfaceScatterChart chart,
    Set<int> hidden, {
    required FrameTokens tokens,
    required TextStyle style,
    required TextScaler scaler,
  }) {
    final stops = <ChartStop>[
      for (final (series, item) in chart.series.indexed)
        if (!hidden.contains(series))
          for (var index = 0; index < item.points.length; index++) (index: index, series: series),
    ];
    SurfacePoint point(ChartStop stop) => chart.series[stop.series!].points[stop.index];
    stops.sort((a, b) => point(a).x.compareTo(point(b).x));
    ChartAxis fit(Iterable<num> ends) =>
        ends.isEmpty ? ChartAxis.fit(0, 0) : ChartAxis.fit(ends.reduce(math.min), ends.reduce(math.max));
    return ScatterPlot._(
      tokens,
      style,
      scaler,
      fit(stops.map((stop) => point(stop).y)),
      chart,
      fit(stops.map((stop) => point(stop).x)),
      stops,
    );
  }

  final SurfaceScatterChart chart;
  final ChartAxis across;

  @override
  final List<ChartStop> stops;

  static const _reach = FrameSpace.x6;

  Offset _at(Rect plot, ChartStop stop) {
    final point = chart.series[stop.series!].points[stop.index];
    return Offset(plot.left + across.fraction(point.x) * plot.width, y(plot, point.y));
  }

  @override
  int? stopAt(Offset position, Size size) {
    final plot = area(size);
    int? nearest;
    var distance = _reach;
    for (final (index, stop) in stops.indexed) {
      final away = (_at(plot, stop) - position).distance;
      if (away <= distance) {
        nearest = index;
        distance = away;
      }
    }
    return nearest;
  }

  @override
  void paint(Canvas canvas, Size size, {required ChartStop? cursor, required ChartSelection? selection}) {
    final plot = area(size);
    paintValueAxis(canvas, plot);
    final count = math.max(1, (plot.width / (FrameSpace.x12 * 1.5)).floor());
    final every = math.max(1, (across.ticks.length / count).ceil());
    for (var i = 0; i < across.ticks.length; i += every) {
      final tick = across.ticks[i];
      paintBelow(
        canvas,
        plot,
        formatChartValue(tick, digits: 2),
        plot.left + across.fraction(tick) * plot.width,
        FrameSpace.x12 * 1.5,
      );
    }
    for (final stop in stops) {
      final at = _at(plot, stop);
      ChartSeriesStyle(stop.series!, tokens).marker(canvas, at);
      final selected = ChartPlot._selected(selection, stop.index, stop.series);
      if (selected || stop == cursor) {
        canvas.drawCircle(
          at,
          FrameSpace.x2,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = selected ? 2 : 1
            ..color = selected ? tokens.accent : tokens.textSecondary,
        );
      }
    }
  }
}

/// Pie and donut slices, clockwise from the top.
class PiePlot extends ChartPlot {
  PiePlot(this.chart, this.hidden, {required FrameTokens tokens}) : super(tokens);

  final SurfacePieChart chart;
  final Set<int> hidden;

  static const _hole = 0.55;

  late final num total = [
    for (final (index, slice) in chart.slices.indexed)
      if (!hidden.contains(index)) slice.value,
  ].fold<num>(0, (sum, value) => sum + value);

  @override
  late final List<ChartStop> stops = [
    for (var index = 0; index < chart.slices.length; index++)
      if (!hidden.contains(index)) (index: index, series: null),
  ];

  /// Each visible slice's start and sweep in radians.
  Iterable<(int, double, double)> get _angles sync* {
    var start = -math.pi / 2;
    for (final stop in stops) {
      final sweep = total == 0 ? 0.0 : chart.slices[stop.index].value / total * math.pi * 2;
      yield (stop.index, start, sweep);
      start += sweep;
    }
  }

  double _radius(Size size) => math.min(size.width, size.height) / 2 - FrameSpace.x1;

  @override
  int? stopAt(Offset position, Size size) {
    final from = position - size.center(Offset.zero);
    final radius = _radius(size);
    if (from.distance > radius || (chart.kind == 'donut' && from.distance < radius * _hole)) return null;
    final angle = (math.atan2(from.dy, from.dx) + math.pi / 2) % (math.pi * 2) - math.pi / 2;
    for (final (order, (_, start, sweep)) in _angles.indexed) {
      if (sweep > 0 && angle >= start && angle < start + sweep) return order;
    }
    return null;
  }

  @override
  void paint(Canvas canvas, Size size, {required ChartStop? cursor, required ChartSelection? selection}) {
    final center = size.center(Offset.zero);
    final radius = _radius(size);
    final outer = Rect.fromCircle(center: center, radius: radius);
    final inner = Rect.fromCircle(center: center, radius: chart.kind == 'donut' ? radius * _hole : 0);
    Path wedge(double start, double sweep) {
      // A single arc cannot close a whole circle, so a full slice is a ring.
      if (sweep >= math.pi * 2 - 1e-6) {
        return Path()
          ..fillType = PathFillType.evenOdd
          ..addOval(outer)
          ..addOval(inner);
      }
      final path = Path()..arcTo(outer, start, sweep, true);
      if (chart.kind == 'donut') {
        path.arcTo(inner, start + sweep, -sweep, false);
      } else {
        path.lineTo(center.dx, center.dy);
      }
      return path..close();
    }

    Paint outline(Color color, double width) => Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..color = color;

    for (final (index, start, sweep) in _angles) {
      if (sweep == 0) continue;
      final path = wedge(start, sweep);
      ChartSeriesStyle(index, tokens).fill(canvas, path, tokens.surface);
      canvas.drawPath(path, outline(tokens.surface, 2));
    }
    for (final (index, start, sweep) in _angles) {
      final selected = ChartPlot._selected(selection, index, null);
      if (sweep == 0 || (!selected && index != cursor?.index)) continue;
      final path = wedge(start, sweep);
      canvas.drawPath(path, outline(tokens.textPrimary, selected ? 3 : 1.5));
    }
  }
}

class ChartPainter extends CustomPainter {
  const ChartPainter(this.plot, {this.cursor, this.selection});

  final ChartPlot plot;
  final ChartStop? cursor;
  final ChartSelection? selection;

  @override
  void paint(Canvas canvas, Size size) => plot.paint(canvas, size, cursor: cursor, selection: selection);

  /// A plot is rebuilt with its data, theme and hidden series.
  @override
  bool shouldRepaint(ChartPainter old) => old.plot != plot || old.cursor != cursor || old.selection != selection;
}
