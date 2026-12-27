import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Draws a label of a drawing that is painted on the screen and also written as SVG.
void paintDrawingText(Canvas canvas, TextPainter text, Offset at) {
  if (canvas is SvgCanvas) {
    canvas.text(text, at);
  } else {
    text.paint(canvas, at);
  }
}

/// The characters XML 1.0 takes.
bool _isXml(int rune) =>
    rune == 0x9 ||
    rune == 0xA ||
    rune == 0xD ||
    (rune >= 0x20 && rune <= 0xD7FF) ||
    (rune >= 0xE000 && rune <= 0xFFFD) ||
    (rune >= 0x10000 && rune <= 0x10FFFF);

/// [text] as the content of an element or of a quoted attribute. What XML cannot hold is left out.
String xmlText(String text) =>
    String.fromCharCodes(text.runes.where(_isXml))
        .replaceAll('&', '&amp;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;')
        .replaceAll('"', '&quot;');

String _n(double value) {
  final text = value.toStringAsFixed(2);
  return text.contains('.') ? text.replaceFirst(RegExp(r'\.?0+$'), '') : text;
}

String _paint(Color color, String property) {
  final rgb = (color.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0');
  return '$property="#$rgb"${color.a >= 1 ? '' : ' $property-opacity="${_n(color.a)}"'}';
}

String _style(Paint paint) => paint.style == PaintingStyle.fill
    ? _paint(paint.color, 'fill')
    : 'fill="none" ${_paint(paint.color, 'stroke')} stroke-width="${_n(math.max(paint.strokeWidth, 1))}"';

/// The distance between the points a curve is followed by, and how far a point may lie from the line of its
/// neighbours before it is kept.
const _sample = 0.5;
const _straight = 0.05;

/// A [Canvas] that writes what the surface painters draw as SVG elements: shapes as vectors and labels as text.
/// It references nothing outside the file and takes only the calls those painters make; any other one throws.
class SvgCanvas implements Canvas {
  final _body = StringBuffer();

  /// What each [save] opened and its [restore] closes.
  final _open = <int>[0];
  var _clips = 0;

  /// The whole file, on a background of its own.
  String document(Size size, Color background) =>
      '<?xml version="1.0" encoding="UTF-8"?>\n'
      '<svg xmlns="http://www.w3.org/2000/svg" width="${_n(size.width)}" height="${_n(size.height)}" '
      'viewBox="0 0 ${_n(size.width)} ${_n(size.height)}">\n'
      '<rect width="100%" height="100%" ${_paint(background, 'fill')}/>\n'
      '$_body</svg>\n';

  String _path(Path path) {
    final data = StringBuffer();
    for (final metric in path.computeMetrics()) {
      final points = <Offset>[];
      final steps = math.max(1, (metric.length / _sample).ceil());
      for (var step = 0; step <= steps; step++) {
        final point = metric.getTangentForOffset(metric.length * step / steps)!.position;
        if (points.length > 1) {
          final from = points[points.length - 2];
          final along = point - from;
          final off = points.last - from;
          if ((along.dx * off.dy - along.dy * off.dx).abs() <= _straight * along.distance) points.removeLast();
        }
        points.add(point);
      }
      data.write('M${points.map((point) => '${_n(point.dx)} ${_n(point.dy)}').join('L')}');
      if (metric.isClosed) data.write('Z');
    }
    return data.toString();
  }

  String _fillRule(Path path) => path.fillType == PathFillType.evenOdd ? ' fill-rule="evenodd"' : '';

  void text(TextPainter painter, Offset at) {
    final span = painter.text! as TextSpan;
    final value = span.text ?? '';
    final style = span.style!;
    final size = painter.textScaler.scale(style.fontSize!);
    final weight = style.fontWeight;
    final rtl = painter.textDirection == TextDirection.rtl;
    final lines = painter.computeLineMetrics();
    var offset = 0;
    for (final (index, line) in lines.indexed) {
      final range = painter.getLineBoundary(TextPosition(offset: offset));
      var shown = value.substring(range.start, range.end).trimRight();
      offset = range.end < value.length && value[range.end] == '\n' ? range.end + 1 : range.end;
      if (index == lines.length - 1 && painter.didExceedMaxLines) shown = '${shown.trimRight()}…';
      if (shown.isEmpty) continue;
      final x = at.dx + line.left + (rtl ? line.width : 0);
      // The measured length keeps the layout with whatever font the reader has.
      _body.writeln(
        '<text x="${_n(x)}" y="${_n(at.dy + line.baseline)}" font-family="Inter, sans-serif" '
        'font-size="${_n(size)}"${weight == null ? '' : ' font-weight="${weight.value}"'}'
        '${rtl ? ' direction="rtl"' : ''}${style.decoration == TextDecoration.lineThrough ? ' text-decoration="line-through"' : ''} textLength="${_n(line.width)}" lengthAdjust="spacingAndGlyphs" '
        '${_paint(style.color!, 'fill')}>${xmlText(shown)}</text>',
      );
    }
  }

  @override
  void drawRect(Rect rect, Paint paint) => _body.writeln(
    '<rect x="${_n(rect.left)}" y="${_n(rect.top)}" width="${_n(rect.width)}" height="${_n(rect.height)}" '
    '${_style(paint)}/>',
  );

  @override
  void drawRRect(RRect rrect, Paint paint) => _body.writeln(
    '<rect x="${_n(rrect.left)}" y="${_n(rrect.top)}" width="${_n(rrect.width)}" height="${_n(rrect.height)}" '
    'rx="${_n(rrect.tlRadiusX)}" ${_style(paint)}/>',
  );

  @override
  void drawCircle(Offset c, double radius, Paint paint) =>
      _body.writeln('<circle cx="${_n(c.dx)}" cy="${_n(c.dy)}" r="${_n(radius)}" ${_style(paint)}/>');

  @override
  void drawLine(Offset p1, Offset p2, Paint paint) => _body.writeln(
    '<line x1="${_n(p1.dx)}" y1="${_n(p1.dy)}" x2="${_n(p2.dx)}" y2="${_n(p2.dy)}" '
    '${_paint(paint.color, 'stroke')} stroke-width="${_n(math.max(paint.strokeWidth, 1))}"/>',
  );

  @override
  void drawPath(Path path, Paint paint) =>
      _body.writeln('<path d="${_path(path)}"${_fillRule(path)} ${_style(paint)}/>');

  @override
  void save() => _open.add(0);

  @override
  void restore() {
    if (_open.length == 1) return;
    for (var left = _open.removeLast(); left > 0; left--) {
      _body.writeln('</g>');
    }
  }

  @override
  void translate(double dx, double dy) {
    _body.writeln('<g transform="translate(${_n(dx)} ${_n(dy)})">');
    _open.last++;
  }

  @override
  void clipPath(Path path, {bool doAntiAlias = true}) {
    final id = 'clip${_clips++}';
    final rule = path.fillType == PathFillType.evenOdd ? ' clip-rule="evenodd"' : '';
    _body.writeln('<clipPath id="$id"><path d="${_path(path)}"$rule/></clipPath>\n<g clip-path="url(#$id)">');
    _open.last++;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
