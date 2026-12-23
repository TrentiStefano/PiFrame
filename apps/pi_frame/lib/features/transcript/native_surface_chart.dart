import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame_protocol/pi_frame_protocol.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import '../../data/language/language_settings.dart';
import '../../data/language/strings_transcript.dart';
import '../../domain/session/surface_chart.dart';
import '../../ui/frame_focus.dart';
import 'native_surface_chart_painter.dart';
import 'native_surface_view_state.dart';

/// A pie's legend entry: its label, value and, while shown, its share.
String chartSliceText(SurfacePieChart pie, int index, num total, Set<int> hidden) {
  final slice = pie.slices[index];
  final share = hidden.contains(index) || total == 0 ? '' : ' (${(slice.value / total * 100).round()}%)';
  return '${slice.label}: ${formatChartValue(slice.value)}$share';
}

/// Any of the chart components. Reading, selecting and hiding series stay in this client.
class NativeSurfaceChart extends ConsumerStatefulWidget {
  const NativeSurfaceChart({super.key, required this.chart, required this.view});

  final SurfaceComponent chart;

  /// Holds the hidden series and the selection, shared with other views of this revision.
  final NativeSurfaceViewState view;

  @override
  ConsumerState<NativeSurfaceChart> createState() => _NativeSurfaceChartState();
}

class _NativeSurfaceChartState extends ConsumerState<NativeSurfaceChart> {
  final _focus = FocusNode();

  /// The category, slice or point being read.
  ChartStop? _cursor;

  /// Where a range selection started.
  ChartStop? _anchor;

  /// Where the pointer last went down: a long press does not say.
  Offset _pressed = Offset.zero;

  ChartViewState get _view => widget.view.component(widget.chart.id, ChartViewState.new);

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  String get _id => widget.chart.id;

  String get _label => switch (widget.chart) {
    SurfaceChart(:final label) || SurfacePieChart(:final label) || SurfaceScatterChart(:final label) => label,
    _ => '',
  };

  /// Legend entries: the series, or the slices of a pie.
  List<String> get _names => switch (widget.chart) {
    SurfaceChart(:final series) => [for (final item in series) item.label],
    SurfaceScatterChart(:final series) => [for (final item in series) item.label],
    SurfacePieChart(:final slices) => [for (final slice in slices) slice.label],
    _ => const [],
  };

  bool get _empty => switch (widget.chart) {
    SurfaceChart(:final categories) => categories.isEmpty,
    SurfaceScatterChart(:final series) => series.every((item) => item.points.isEmpty),
    SurfacePieChart(:final slices) => slices.isEmpty,
    _ => true,
  };

  String _value(Object? value, AppStrings strings) =>
      value is num ? formatChartValue(value) : strings.surfaceChartNoValue;

  String _share(num value, num total) => total == 0 ? '' : ' (${(value / total * 100).round()}%)';

  String _slice(SurfacePieChart pie, int index, num total, AppStrings strings) =>
      chartSliceText(pie, index, total, _view.hidden);

  String _axis(String label, String fallback) => label.isEmpty ? fallback : label;

  String? _read(ChartStop stop, ChartPlot plot, AppStrings strings) => switch (widget.chart) {
    SurfaceChart(:final categories, :final series) when stop.index < categories.length =>
      '${categories[stop.index]}: ${[for (final (index, item) in series.indexed)
        if (!_view.hidden.contains(index)) '${item.label} ${_value(item.values[stop.index], strings)}'].join(', ')}',
    final SurfacePieChart pie when stop.index < pie.slices.length && plot is PiePlot => _slice(
      pie,
      stop.index,
      plot.total,
      strings,
    ),
    SurfaceScatterChart(:final series, :final xLabel, :final yLabel) =>
      '${series[stop.series!].label}: '
          '${_axis(xLabel, 'x')} ${formatChartValue(series[stop.series!].points[stop.index].x)}, '
          '${_axis(yLabel, 'y')} ${formatChartValue(series[stop.series!].points[stop.index].y)}',
    _ => null,
  };

  String? _describeSelection(AppStrings strings) {
    final selection = _view.selection;
    if (selection == null) return null;
    final ChartSelection(:first, :last, :series) = selection;
    String range(List<String> names) =>
        first == last ? names[first] : strings.surfaceChartRange(names[first], names[last]);
    return switch (widget.chart) {
      SurfaceChart(:final categories) when last < categories.length => range(categories),
      SurfacePieChart(:final slices) when last < slices.length => range(_names),
      SurfaceScatterChart(series: final all)
          when series != null && series < all.length && first < all[series].points.length =>
        '${all[series].label} (${formatChartValue(all[series].points[first].x)}, '
            '${formatChartValue(all[series].points[first].y)})',
      _ => null,
    };
  }

  /// Every actual value in words, hidden series included.
  String _alternative(AppStrings strings) {
    final head = switch (widget.chart) {
      SurfaceChart(:final kind, :final stacked, :final xLabel, :final yLabel) => (
        strings.surfaceChartKind(kind, stacked: stacked),
        xLabel,
        yLabel,
      ),
      SurfacePieChart(:final kind) => (strings.surfaceChartKind(kind), '', ''),
      SurfaceScatterChart(:final xLabel, :final yLabel) => (strings.surfaceChartKind('scatter'), xLabel, yLabel),
      _ => ('', '', ''),
    };
    final (kind, x, y) = head;
    final axes = x.isEmpty && y.isEmpty ? '' : ' ${strings.surfaceChartAxes(_axis(x, 'x'), _axis(y, 'y'))}.';
    final lines = switch (widget.chart) {
      _ when _empty => [strings.surfaceTableEmpty],
      SurfaceChart(:final categories, :final series) => [
        for (final item in series)
          '${item.label}: ${[for (final (index, category) in categories.indexed) '$category ${_value(item.values[index], strings)}'].join(', ')}',
      ],
      final SurfacePieChart pie => [
        for (final slice in pie.slices)
          '${slice.label}: ${_value(slice.value, strings)}'
              '${_share(slice.value, pie.slices.fold<num>(0, (sum, item) => sum + item.value))}',
      ],
      SurfaceScatterChart(:final series) => [
        for (final item in series)
          '${item.label}: ${[for (final point in item.points) '(${formatChartValue(point.x)}, ${formatChartValue(point.y)})'].join(', ')}',
      ],
      _ => const <String>[],
    };
    return ['$_label. $kind.$axes', ...lines].join('\n');
  }

  void _select(ChartStop stop, {bool extend = false}) {
    final anchor = extend ? _anchor : null;
    widget.view.change(() {
      _cursor = stop;
      if (anchor != null && stop.series == null) {
        _view.selection = ChartSelection(math.min(anchor.index, stop.index), math.max(anchor.index, stop.index));
      } else {
        final next = ChartSelection(stop.index, stop.index, series: stop.series);
        _view.selection = _view.selection == next ? null : next;
        _anchor = stop;
      }
    });
  }

  void _clear() => widget.view.change(() {
    _view.selection = null;
    _anchor = null;
  });

  int _position(ChartPlot plot) => _cursor == null ? -1 : plot.stops.indexOf(_cursor!);

  void _move(ChartPlot plot, int to, {bool extend = false}) {
    if (plot.stops.isEmpty) return;
    final next = plot.stops[to.clamp(0, plot.stops.length - 1)];
    if (!extend || next.series != null) {
      setState(() => _cursor = next);
      return;
    }
    final position = _position(plot);
    _anchor ??= position < 0 ? next : plot.stops[position];
    _select(next, extend: true);
  }

  KeyEventResult _onKey(ChartPlot plot, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final extend = HardwareKeyboard.instance.isShiftPressed;
    final at = _position(plot);
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowRight || key == LogicalKeyboardKey.arrowDown) {
      _move(plot, at + 1, extend: extend);
    } else if (key == LogicalKeyboardKey.arrowLeft || key == LogicalKeyboardKey.arrowUp) {
      _move(plot, at < 0 ? plot.stops.length - 1 : at - 1, extend: extend);
    } else if (key == LogicalKeyboardKey.home) {
      _move(plot, 0, extend: extend);
    } else if (key == LogicalKeyboardKey.end) {
      _move(plot, plot.stops.length - 1, extend: extend);
    } else if ((key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.space) && at >= 0) {
      _select(plot.stops[at], extend: extend);
    } else if (key == LogicalKeyboardKey.escape && _view.selection != null) {
      _clear();
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  void _toggle(int index) => widget.view.change(() {
    if (!_view.hidden.remove(index)) _view.hidden.add(index);
  });

  ChartPlot _plot(FrameTokens tokens, TextStyle style, TextScaler scaler) => switch (widget.chart) {
    final SurfaceChart chart => CategoryPlot(chart, _view.hidden, tokens: tokens, style: style, scaler: scaler),
    final SurfaceScatterChart chart => ScatterPlot(chart, _view.hidden, tokens: tokens, style: style, scaler: scaler),
    final SurfacePieChart chart => PiePlot(chart, _view.hidden, tokens: tokens),
    _ => throw StateError('Not a chart'),
  };

  @override
  Widget build(BuildContext context) {
    final strings = ref.watch(appStringsProvider);
    final tokens = context.tokens;
    final text = FrameText.of(context);
    final secondary = text.label.copyWith(color: tokens.textSecondary);
    final plot = _plot(tokens, text.caption.copyWith(color: tokens.textSecondary), MediaQuery.textScalerOf(context));
    if (_cursor != null && !plot.stops.contains(_cursor)) _cursor = null;
    final alternative = _alternative(strings);
    final hidden = _names.isNotEmpty && _view.hidden.length >= _names.length;
    final message = _empty
        ? strings.surfaceTableEmpty
        : hidden
        ? strings.surfaceChartAllHidden
        : plot is PiePlot && plot.total == 0
        ? strings.surfaceChartAllZero
        : null;
    final chart = widget.chart;
    final (xLabel, yLabel) = switch (chart) {
      SurfaceChart(:final xLabel, :final yLabel) => (xLabel, yLabel),
      SurfaceScatterChart(:final xLabel, :final yLabel) => (xLabel, yLabel),
      _ => ('', ''),
    };
    final selected = _describeSelection(strings);
    final reading = _cursor == null ? null : _read(_cursor!, plot, strings);
    return Column(
      spacing: FrameSpace.x2,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(_label, style: text.label.copyWith(color: tokens.textPrimary)),
        if (message != null)
          Semantics(
            label: alternative,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: FrameSpace.x2),
              child: Text(message, style: text.body.copyWith(color: tokens.textSecondary)),
            ),
          )
        else ...[
          if (yLabel.isNotEmpty) Text(yLabel, style: secondary),
          _canvas(plot, alternative, reading, strings),
          if (xLabel.isNotEmpty) Text(xLabel, textAlign: TextAlign.center, style: secondary),
        ],
        if (!_empty) _legend(plot, strings),
        if (message == null)
          Semantics(
            liveRegion: true,
            child: Text(
              reading ?? strings.surfaceChartHint,
              style: reading == null
                  ? text.label.copyWith(color: tokens.textMuted)
                  : text.body.copyWith(color: tokens.textPrimary),
            ),
          ),
        Wrap(
          spacing: FrameSpace.x2,
          runSpacing: FrameSpace.x1,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (selected != null) ...[
              Text(strings.surfaceChartSelected(selected), style: text.label.copyWith(color: tokens.accent)),
              FrameFocusRing(
                child: TextButton(
                  key: ValueKey('surface-chart-$_id-clear'),
                  onPressed: _clear,
                  child: Text(strings.surfaceChartClear),
                ),
              ),
            ],
            if (!_empty)
              FrameFocusRing(
                child: TextButton(
                  key: ValueKey('surface-chart-$_id-values'),
                  onPressed: () => widget.view.change(() => _view.showValues = !_view.showValues),
                  child: Text(_view.showValues ? strings.surfaceChartHideValues : strings.surfaceChartShowValues),
                ),
              ),
          ],
        ),
        if (_view.showValues) Text(alternative, style: text.body.copyWith(color: tokens.textSecondary)),
      ],
    );
  }

  Widget _canvas(ChartPlot plot, String alternative, String? reading, AppStrings strings) {
    final at = _position(plot);
    String near(int position) =>
        plot.stops.isEmpty ? '' : _read(plot.stops[position.clamp(0, plot.stops.length - 1)], plot, strings) ?? '';
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = Size(constraints.maxWidth, FrameSpace.x12 * 4);
        ChartStop? stopAt(Offset position) {
          final index = plot.stopAt(position, size);
          return index == null ? null : plot.stops[index];
        }

        void press(Offset position, {required bool extend}) {
          _focus.requestFocus();
          final stop = stopAt(position);
          if (stop != null) _select(stop, extend: extend);
        }

        return Semantics(
          container: true,
          label: alternative,
          value: reading ?? strings.surfaceChartHint,
          increasedValue: near(at + 1),
          decreasedValue: near(at < 0 ? 0 : at - 1),
          onIncrease: () => _move(plot, at + 1),
          onDecrease: () => _move(plot, at - 1),
          child: FrameFocusRing(
            child: Focus(
              focusNode: _focus,
              onKeyEvent: (_, event) => _onKey(plot, event),
              child: MouseRegion(
                onHover: (event) {
                  final stop = stopAt(event.localPosition);
                  if (stop != _cursor) setState(() => _cursor = stop);
                },
                onExit: (_) => setState(() => _cursor = null),
                child: Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    key: ValueKey('surface-chart-$_id-plot'),
                    // The chart above it holds the focus, the semantics and the feedback.
                    canRequestFocus: false,
                    excludeFromSemantics: true,
                    overlayColor: WidgetStatePropertyAll(context.tokens.surface.withValues(alpha: 0)),
                    onTapDown: (details) => _pressed = details.localPosition,
                    onTapUp: (details) =>
                        press(details.localPosition, extend: HardwareKeyboard.instance.isShiftPressed),
                    // Touch has no Shift key, so holding a point extends the range to it.
                    onLongPress: () => press(_pressed, extend: true),
                    child: CustomPaint(
                      size: size,
                      painter: ChartPainter(plot, cursor: _cursor, selection: _view.selection),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _legend(ChartPlot plot, AppStrings strings) {
    final tokens = context.tokens;
    final text = FrameText.of(context);
    final chart = widget.chart;
    final line = chart is SurfaceScatterChart || (chart is SurfaceChart && chart.kind == 'line');
    return Wrap(
      spacing: FrameSpace.x2,
      runSpacing: FrameSpace.x1,
      children: [
        for (final (index, name) in _names.indexed)
          MergeSemantics(
            child: Semantics(
              button: true,
              toggled: !_view.hidden.contains(index),
              child: FrameFocusRing(
                child: Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    key: ValueKey('surface-chart-$_id-legend-$index'),
                    borderRadius: BorderRadius.circular(tokens.radiusSm),
                    onTap: () => _toggle(index),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: FrameSize.hitMin),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: FrameSpace.x1),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          spacing: FrameSpace.x1,
                          children: [
                            CustomPaint(
                              size: const Size(FrameSpace.x6, FrameSpace.x3),
                              painter: ChartSwatch(
                                ChartSeriesStyle(index, tokens),
                                line: line,
                                hidden: _view.hidden.contains(index),
                                tokens: tokens,
                              ),
                            ),
                            Flexible(
                              child: Text(
                                // A pie has no axis, so its legend carries the values.
                                chart is SurfacePieChart && plot is PiePlot
                                    ? _slice(chart, index, plot.total, strings)
                                    : name,
                                style: text.label.copyWith(
                                  color: _view.hidden.contains(index) ? tokens.textMuted : tokens.textPrimary,
                                  decoration: _view.hidden.contains(index) ? TextDecoration.lineThrough : null,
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
            ),
          ),
      ],
    );
  }
}
