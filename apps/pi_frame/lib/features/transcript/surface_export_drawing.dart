import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:pi_frame_protocol/pi_frame_protocol.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import '../../data/language/language_settings.dart';
import '../../data/language/strings_transcript.dart';
import '../../domain/session/surface_chart.dart';
import '../../domain/session/surface_diagram.dart';
import '../../domain/session/surface_export.dart';
import 'native_surface_chart.dart';
import 'native_surface_chart_painter.dart';
import 'native_surface_diagram.dart';
import 'native_surface_diagram_painter.dart';
import 'native_surface_table.dart';
import 'svg_canvas.dart';

/// One chart, table or diagram as PiFrame draws it, whole and without its controls.
typedef SurfaceDrawing = ({Size size, Color background, void Function(Canvas canvas) paint});

/// A picture has two pixels for each of its logical ones, and fewer where it would pass either of these bounds.
const exportScale = 2.0;
const maxExportSide = 8192;
const maxExportPixels = 24 * 1000 * 1000;

const _chartWidth = FrameSpace.x12 * 15;
const _chartHeight = FrameSpace.x12 * 4;
const _columnLimit = FrameSpace.x12 * 6;
const _padding = FrameSpace.x4;
const _gap = FrameSpace.x2;

/// The theme and words a drawing is made with, taken when it is asked for.
class SurfaceDrawingStyle {
  SurfaceDrawingStyle.of(BuildContext context, this.strings)
    : tokens = context.tokens,
      text = FrameText.of(context),
      localizations = MaterialLocalizations.of(context);

  final FrameTokens tokens;
  final FrameText text;
  final AppStrings strings;
  final MaterialLocalizations localizations;

  TextPainter _words(
    String value,
    TextStyle style, {
    double maxWidth = double.infinity,
    double minWidth = 0,
    TextAlign align = TextAlign.start,
  }) => TextPainter(
    text: TextSpan(text: value, style: style),
    textDirection: isRightToLeft(value) ? TextDirection.rtl : TextDirection.ltr,
    textAlign: align,
  )..layout(minWidth: minWidth, maxWidth: maxWidth);
}

/// The PNG of [drawing] at its stated bounds.
Future<Uint8List> renderPng(SurfaceDrawing drawing) async {
  final Size(:width, :height) = drawing.size;
  final scale = [
    exportScale,
    maxExportSide / math.max(width, height),
    math.sqrt(maxExportPixels / (width * height)),
  ].reduce(math.min);
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)
    ..scale(scale)
    ..drawRect(Offset.zero & drawing.size, Paint()..color = drawing.background);
  drawing.paint(canvas);
  final picture = recorder.endRecording();
  final image = await picture.toImage((width * scale).floor(), (height * scale).floor());
  try {
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    return data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  } finally {
    image.dispose();
    picture.dispose();
  }
}

/// [drawing] as a vector file.
String renderSvg(SurfaceDrawing drawing) {
  final canvas = SvgCanvas();
  drawing.paint(canvas);
  return canvas.document(drawing.size, drawing.background);
}

/// Whether a chart has a mark to draw.
bool hasChartMarks(SurfaceComponent chart, Set<int> hidden) => switch (chart) {
  SurfaceChart(:final categories, :final series) =>
    categories.isNotEmpty && List.generate(series.length, (index) => index).any((index) => !hidden.contains(index)),
  SurfacePieChart(:final slices) => [
    for (final (index, slice) in slices.indexed)
      if (!hidden.contains(index)) slice.value,
  ].any((value) => value > 0),
  SurfaceScatterChart(:final series) => series.indexed.any(
    (item) => !hidden.contains(item.$1) && item.$2.points.isNotEmpty,
  ),
  _ => false,
};

SurfaceDrawing chartDrawing(
  SurfaceComponent chart,
  SurfaceDrawingStyle style, {
  Set<int> hidden = const {},
  ChartSelection? selection,
}) {
  final SurfaceDrawingStyle(:tokens, :text) = style;
  final (label, xLabel, yLabel, names) = switch (chart) {
    SurfaceChart(:final label, :final xLabel, :final yLabel, :final series) => (
      label,
      xLabel,
      yLabel,
      [for (final item in series) item.label],
    ),
    SurfaceScatterChart(:final label, :final xLabel, :final yLabel, :final series) => (
      label,
      xLabel,
      yLabel,
      [for (final item in series) item.label],
    ),
    SurfacePieChart(:final label, :final slices) => (label, '', '', [for (final slice in slices) slice.label]),
    _ => throw StateError('Not a chart'),
  };
  final ticks = text.caption.copyWith(color: tokens.textSecondary);
  const scaler = TextScaler.noScaling;
  final plot = switch (chart) {
    final SurfaceChart chart => CategoryPlot(chart, hidden, tokens: tokens, style: ticks, scaler: scaler),
    final SurfaceScatterChart chart => ScatterPlot(chart, hidden, tokens: tokens, style: ticks, scaler: scaler),
    final SurfacePieChart chart => PiePlot(chart, hidden, tokens: tokens),
    _ => throw StateError('Not a chart'),
  };
  const inner = _chartWidth - 2 * _padding;
  final secondary = text.label.copyWith(color: tokens.textSecondary);
  final title = style._words(label, text.label.copyWith(color: tokens.textPrimary), maxWidth: inner);
  final up = yLabel.isEmpty ? null : style._words(yLabel, secondary, maxWidth: inner);
  final across = xLabel.isEmpty
      ? null
      : style._words(xLabel, secondary, minWidth: inner, maxWidth: inner, align: TextAlign.center);

  // The legend wraps as it does under the chart.
  const swatch = Size(FrameSpace.x6, FrameSpace.x3);
  final entries = [
    for (final (index, name) in names.indexed)
      style._words(
        chart is SurfacePieChart && plot is PiePlot ? chartSliceText(chart, index, plot.total, hidden) : name,
        text.label.copyWith(
          color: hidden.contains(index) ? tokens.textMuted : tokens.textPrimary,
          decoration: hidden.contains(index) ? TextDecoration.lineThrough : null,
        ),
        maxWidth: inner - swatch.width - _gap,
      ),
  ];
  final places = <Offset>[];
  var at = Offset.zero;
  var row = 0.0;
  for (final entry in entries) {
    final width = swatch.width + FrameSpace.x1 + entry.width;
    if (at.dx > 0 && at.dx + width > inner) {
      at = Offset(0, at.dy + row + FrameSpace.x1);
      row = 0;
    }
    places.add(at);
    row = math.max(row, math.max(entry.height, swatch.height));
    at = at.translate(width + FrameSpace.x4, 0);
  }
  final legend = entries.isEmpty ? 0.0 : at.dy + row;

  final upTop = _padding + title.height + _gap;
  final plotTop = upTop + (up == null ? 0 : up.height + _gap);
  final acrossTop = plotTop + _chartHeight + _gap;
  final legendTop = acrossTop + (across == null ? 0 : across.height + _gap);
  final line = chart is SurfaceScatterChart || (chart is SurfaceChart && chart.kind == 'line');

  return (
    size: Size(_chartWidth, legendTop + legend + _padding),
    background: tokens.surface,
    paint: (canvas) {
      paintDrawingText(canvas, title, const Offset(_padding, _padding));
      if (up != null) paintDrawingText(canvas, up, Offset(_padding, upTop));
      canvas
        ..save()
        ..translate(_padding, plotTop);
      plot.paint(canvas, const Size(inner, _chartHeight), cursor: null, selection: selection);
      canvas.restore();
      if (across != null) paintDrawingText(canvas, across, Offset(_padding, acrossTop));
      for (final (index, entry) in entries.indexed) {
        final place = places[index] + Offset(_padding, legendTop);
        canvas
          ..save()
          ..translate(place.dx, place.dy + (entry.height - swatch.height) / 2);
        ChartSwatch(
          ChartSeriesStyle(index, tokens),
          line: line,
          hidden: hidden.contains(index),
          tokens: tokens,
        ).paint(canvas, swatch);
        canvas.restore();
        paintDrawingText(canvas, entry, place.translate(swatch.width + FrameSpace.x1, 0));
      }
    },
  );
}

/// Every row in [rows] of a table, on one page, with the counts and totals the table states below it.
SurfaceDrawing tableDrawing(
  SurfaceTable table,
  List<SurfaceTableRow> rows,
  SurfaceDrawingStyle style, {
  Set<String> selected = const {},
}) {
  final SurfaceDrawingStyle(:tokens, :text, :strings, :localizations) = style;
  String format(Object? value) => formatSurfaceCell(value, strings, localizations);
  final head = text.label.copyWith(color: tokens.textPrimary);
  final body = text.body.copyWith(color: tokens.textPrimary);
  final widths = [
    for (final (index, column) in table.columns.indexed)
      [
        FrameSpace.x12,
        style._words(column.label, head, maxWidth: _columnLimit).width,
        for (final row in rows) style._words(format(tableCell(row, index)), body, maxWidth: _columnLimit).width,
      ].reduce(math.max).ceilToDouble(),
  ];
  List<TextPainter> line(List<String> values, TextStyle cell) => [
    for (final (index, value) in values.indexed)
      style._words(
        value,
        cell,
        minWidth: widths[index],
        maxWidth: widths[index],
        align: table.columns[index].kind == 'number' ? TextAlign.right : TextAlign.left,
      ),
  ];
  final lines = [
    line([for (final column in table.columns) column.label], head),
    for (final row in rows)
      line([for (var index = 0; index < table.columns.length; index++) format(tableCell(row, index))], body),
  ];
  double heightOf(List<TextPainter> cells) =>
      math.max(FrameSize.rowForm, cells.map((cell) => cell.height).reduce(math.max) + 2 * FrameSpace.x1);
  final tableWidth = widths.fold<double>(0, (sum, width) => sum + width + 2 * _gap);
  final tableHeight = lines.fold<double>(0, (sum, cells) => sum + heightOf(cells));
  final below = [
    strings.surfaceTableRows(rows.length, table.rows.length),
    for (final (index, column) in table.columns.indexed)
      if (column.total)
        strings.surfaceTableTotal(
          column.label,
          format(rows.map((row) => tableCell(row, index)).whereType<num>().fold<num>(0, (a, b) => a + b)),
        ),
  ];
  final footer = style._words(
    below.join('   '),
    text.label.copyWith(color: tokens.textSecondary),
    maxWidth: math.max(tableWidth, FrameSpace.x12 * 6),
  );
  final width = math.max(tableWidth, footer.width) + 2 * _padding;

  return (
    size: Size(width, tableHeight + _gap + footer.height + 2 * _padding),
    background: tokens.surface,
    paint: (canvas) {
      var top = _padding;
      for (final (number, cells) in lines.indexed) {
        final height = heightOf(cells);
        final marked = number == 0 || selected.contains(rows[number - 1].id);
        if (marked) {
          canvas.drawRect(Rect.fromLTWH(_padding, top, tableWidth, height), Paint()..color = tokens.surfaceElevated);
        }
        var left = _padding + _gap;
        for (final (index, cell) in cells.indexed) {
          paintDrawingText(canvas, cell, Offset(left, top + (height - cell.height) / 2));
          left += widths[index] + 2 * _gap;
        }
        top += height;
        canvas.drawLine(Offset(_padding, top), Offset(_padding + tableWidth, top), Paint()..color = tokens.border);
      }
      paintDrawingText(canvas, footer, Offset(_padding, top + _gap));
    },
  );
}

/// The whole of a diagram at its natural size, whatever the reader zoomed to.
SurfaceDrawing? diagramDrawing(FlowGraph graph, SurfaceDrawingStyle style, {required String label, String? selected}) {
  final SurfaceDrawingStyle(:tokens, :text) = style;
  final words = text.body.copyWith(color: tokens.textPrimary);
  final layout = layoutDiagram(graph, words, TextScaler.noScaling);
  if (layout == null) return null;
  final title = style._words(label, text.label.copyWith(color: tokens.textPrimary), maxWidth: layout.width);
  final top = _padding + title.height + _gap;
  final labels = [
    for (final node in graph.nodes)
      style._words(
        node.label,
        words,
        minWidth: layout.nodes[node.id]!.width - 2 * _padding,
        maxWidth: layout.nodes[node.id]!.width - 2 * _padding,
        align: TextAlign.center,
      ),
  ];
  return (
    size: Size(math.max(layout.width, title.width) + 2 * _padding, top + layout.height + _padding),
    background: tokens.surface,
    paint: (canvas) {
      paintDrawingText(canvas, title, const Offset(_padding, _padding));
      canvas
        ..save()
        ..translate(_padding, top);
      DiagramPainter(
        graph: graph,
        layout: layout,
        tokens: tokens,
        labelStyle: text.caption.copyWith(color: tokens.textSecondary),
        textScaler: TextScaler.noScaling,
        selected: selected,
      ).paint(canvas, Size(layout.width, layout.height));
      for (final (index, node) in graph.nodes.indexed) {
        final box = layout.nodes[node.id]!;
        final rect = Rect.fromLTWH(box.left, box.top, box.width, box.height);
        final shape = diagramNodeShape(node, selected: node.id == selected, tokens: tokens) as OutlinedBorder;
        final outline = shape.getOuterPath(rect);
        canvas
          ..drawPath(outline, Paint()..color = tokens.surfaceElevated)
          ..drawPath(
            outline,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = shape.side.width
              ..color = shape.side.color,
          );
        final words = labels[index];
        paintDrawingText(canvas, words, Offset(rect.left + _padding, rect.center.dy - words.height / 2));
      }
      canvas.restore();
    },
  );
}
