import 'dart:math' as math;

import 'package:pi_frame_protocol/pi_frame_protocol.dart';

import 'surface_component_state.dart';

/// Whether a chart's data can be drawn and named. Other components pass.
/// The worker applies the same rules before publishing.
bool isValidSurfaceChart(SurfaceComponent node) {
  bool unique(Iterable<String> labels) => labels.toSet().length == labels.length;
  return switch (node) {
    SurfaceChart(:final kind, :final stacked, :final categories, :final series) =>
      unique(series.map((item) => item.label)) &&
          !(stacked && kind == 'line') &&
          series.every(
            (item) =>
                item.values.length == categories.length &&
                !(stacked && kind == 'area' && item.values.any((value) => value is num && value < 0)),
          ),
    SurfacePieChart(:final slices) => unique(slices.map((slice) => slice.label)),
    SurfaceScatterChart(:final series) => unique(series.map((item) => item.label)),
    _ => true,
  };
}

/// The span a bar or area covers at one category.
typedef ChartBand = ({num low, num high});

/// The bands of each series, category by category. A stacked chart piles positive
/// values up and negative values down from zero, so mixed signs never overlap.
/// A missing value has no band.
List<List<ChartBand?>> chartBands(List<List<Object?>> series, {required bool stacked}) {
  final above = <int, num>{};
  final below = <int, num>{};
  return [
    for (final values in series)
      [
        for (final (index, value) in values.indexed)
          if (value is! num)
            null
          else if (!stacked)
            (low: math.min<num>(value, 0), high: math.max<num>(value, 0))
          else if (value >= 0)
            (low: above[index] ?? 0, high: above[index] = (above[index] ?? 0) + value)
          else
            (high: below[index] ?? 0, low: below[index] = (below[index] ?? 0) + value),
      ],
  ];
}

/// A value axis with evenly spaced ticks at round numbers.
final class ChartAxis {
  const ChartAxis._(this.min, this.max, this.ticks);

  factory ChartAxis.fit(num low, num high) {
    var from = low.toDouble();
    var to = high.toDouble();
    if (from == to) {
      final pad = from == 0 ? 1.0 : from.abs() / 2;
      to += pad;
      if (from != 0) from -= pad;
    }
    final rough = (to - from) / 4;
    final magnitude = math.pow(10, (math.log(rough) / math.ln10).floor()).toDouble();
    final step = magnitude * const [1, 2, 5, 10].firstWhere((n) => n * magnitude >= rough * 0.999);
    final first = (from / step).floor();
    final last = (to / step).ceil();
    return ChartAxis._(first * step, last * step, [for (var i = first; i <= last; i++) i * step]);
  }

  final double min;
  final double max;
  final List<double> ticks;

  /// Where [value] falls between [min] at 0 and [max] at 1.
  double fraction(num value) => (value - min) / (max - min);
}

/// A value as written beside a chart: every digit of ordinary numbers,
/// and powers of ten for very large or very small ones.
String formatChartValue(num value, {int? digits}) {
  if (value == 0) return '0';
  final size = value.abs();
  if (size >= 1e15 || size < 1e-4) {
    return value.toStringAsExponential(digits).replaceFirst(RegExp(r'\.?0+(?=e)'), '');
  }
  final text = digits == null ? value.toString() : value.toStringAsPrecision(digits + 4);
  if (text.contains('e')) return value.round().toString();
  return text.contains('.') ? text.replaceFirst(RegExp(r'\.?0+$'), '') : text;
}

/// A selected range of categories, slices or one scatter point, by position.
final class ChartSelection {
  const ChartSelection(this.first, this.last, {this.series});

  /// Both ends are included.
  final int first;
  final int last;

  /// The scatter series that holds the point. Null for the other charts.
  final int? series;

  @override
  bool operator ==(Object other) =>
      other is ChartSelection && other.first == first && other.last == last && other.series == series;

  @override
  int get hashCode => Object.hash(first, last, series);
}

/// One selected value, named the way the chart names it. A scatter point is at its
/// x value, and a slice has no series.
typedef ChartDatum = ({String? series, Object at, num? value});

/// What a [selection] holds, leaving out series and slices the user has [hidden].
List<ChartDatum> chartSelectionData(SurfaceComponent chart, ChartSelection selection, {required Set<int> hidden}) {
  final ChartSelection(:first, :last, :series) = selection;
  bool inside(int index) => index >= first && index <= last;
  return switch (chart) {
    SurfaceChart(:final categories, series: final all) => [
      for (final (at, category) in categories.indexed)
        if (inside(at))
          for (final (index, item) in all.indexed)
            if (!hidden.contains(index)) (series: item.label, at: category, value: item.values[at] as num?),
    ],
    SurfacePieChart(:final slices) => [
      for (final (index, slice) in slices.indexed)
        if (inside(index) && !hidden.contains(index)) (series: null, at: slice.label, value: slice.value),
    ],
    SurfaceScatterChart(series: final all) => [
      if (series != null && series < all.length && !hidden.contains(series))
        for (final (index, point) in all[series].points.indexed)
          if (inside(index)) (series: all[series].label, at: point.x, value: point.y),
    ],
    _ => const [],
  };
}

/// What the user has hidden, selected and listed on one chart.
final class ChartViewState extends SurfaceComponentState {
  final hidden = <int>{};
  ChartSelection? selection;
  bool showValues = false;

  @override
  bool get isPristine => hidden.isEmpty && selection == null && !showValues;

  /// Series and selections are positions in one revision's data, so a new revision starts afresh.
  @override
  ChartViewState copy() => ChartViewState();
}
