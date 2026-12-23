import 'dart:convert';
import 'dart:typed_data';

import 'package:pi_frame_protocol/pi_frame_protocol.dart';

import 'surface_chart.dart';

/// The rows of a table as one reader narrowed them.
typedef TableSelection = ({List<SurfaceTableRow> rows, bool filtered, bool sorted, int selected});

Object? tableCell(SurfaceTableRow row, int column) => column < row.cells.length ? row.cells[column] : null;

/// The rows a table shows, filtered by [query] over each value as [format] writes it and ordered by one column.
/// With [selectedIds], those rows alone, whatever the filter says.
TableSelection tableSelection(
  SurfaceTable table, {
  String query = '',
  int? sortColumn,
  bool ascending = true,
  Set<String> selectedIds = const {},
  required String Function(Object? value) format,
}) {
  final needle = selectedIds.isEmpty ? query.trim().toLowerCase() : '';
  final rows = [
    for (final (index, row) in table.rows.indexed)
      if ((selectedIds.isEmpty || selectedIds.contains(row.id)) &&
          (needle.isEmpty ||
              row.cells.whereType<Object>().any((value) => format(value).toLowerCase().contains(needle))))
        (index, row),
  ];
  final sorted = sortColumn != null && sortColumn < table.columns.length;
  if (sorted) {
    rows.sort((a, b) {
      final left = tableCell(a.$2, sortColumn);
      final right = tableCell(b.$2, sortColumn);
      // Missing cells stay last in either direction. Ties keep their source order.
      if (left == null && right != null) return 1;
      if (left != null && right == null) return -1;
      final order = switch ((left, right)) {
        (num x, num y) => x.compareTo(y),
        (bool x, bool y) => (x ? 1 : 0).compareTo(y ? 1 : 0),
        (String x, String y) => x.toLowerCase().compareTo(y.toLowerCase()),
        _ => 0,
      };
      return order == 0 ? a.$1.compareTo(b.$1) : (ascending ? order : -order);
    });
  }
  return (
    rows: [for (final (_, row) in rows) row],
    filtered: needle.isNotEmpty,
    sorted: sorted,
    selected: table.rows.where((row) => selectedIds.contains(row.id)).length,
  );
}

/// The header and the exact values of [rows].
List<List<Object?>> tableCsvRows(SurfaceTable table, List<SurfaceTableRow> rows) => [
  [for (final column in table.columns) column.label],
  for (final row in rows) [for (var index = 0; index < table.columns.length; index++) tableCell(row, index)],
];

/// The header and the exact values of a chart, without [hidden] series and, with a [selection], only what it holds.
List<List<Object?>> chartCsvRows(SurfaceComponent chart, {Set<int> hidden = const {}, ChartSelection? selection}) {
  bool inside(int index) => selection == null || (index >= selection.first && index <= selection.last);
  String or(String label, String fallback) => label.isEmpty ? fallback : label;
  return switch (chart) {
    SurfaceChart(:final categories, :final series, :final xLabel) => [
      [
        or(xLabel, 'category'),
        for (final (index, item) in series.indexed)
          if (!hidden.contains(index)) item.label,
      ],
      for (final (at, category) in categories.indexed)
        if (inside(at))
          [
            category,
            for (final (index, item) in series.indexed)
              if (!hidden.contains(index)) item.values[at],
          ],
    ],
    SurfacePieChart(:final slices) => [
      ['slice', 'value'],
      for (final (index, slice) in slices.indexed)
        if (inside(index) && !hidden.contains(index)) [slice.label, slice.value],
    ],
    SurfaceScatterChart(:final series, :final xLabel, :final yLabel) => [
      ['series', or(xLabel, 'x'), or(yLabel, 'y')],
      for (final (index, item) in series.indexed)
        if (!hidden.contains(index) && (selection == null || selection.series == index))
          for (final (at, point) in item.points.indexed)
            if (inside(at)) [item.label, point.x, point.y],
    ],
    _ => const [],
  };
}

final _number = RegExp(r'^[+-]?(\d+(\.\d*)?|\.\d+)([eE][+-]?\d+)?$');
final _formulaStart = RegExp('^[=+\\-@\t\r]');
final _needsQuotes = RegExp('[",\r\n]');

String _csvField(Object? value) {
  var text = value == null ? '' : '$value';
  // A spreadsheet runs text that starts like a formula. A number, typed or written out, never does.
  if (value is String && _formulaStart.hasMatch(text) && !_number.hasMatch(text)) text = "'$text";
  return _needsQuotes.hasMatch(text) ? '"${text.replaceAll('"', '""')}"' : text;
}

/// [rows] as RFC 4180 CSV in UTF-8, after the byte order mark Excel needs to read it as UTF-8.
Uint8List csvBytes(List<List<Object?>> rows) => Uint8List.fromList([
  0xEF,
  0xBB,
  0xBF,
  ...utf8.encode([for (final row in rows) '${row.map(_csvField).join(',')}\r\n'].join()),
]);

/// A saved definition as JSON text.
String definitionJson(Map<String, dynamic> definition) => const JsonEncoder.withIndent('  ').convert(definition);

/// What Windows, macOS or Linux does not take in a file name, and the characters that disguise one.
final _unsafe = RegExp('[<>:"/\\\\|?*\u0000-\u001F\u007F-\u009F\u200B-\u200F\u2028-\u202E\u2060-\u2069\uFEFF]');
final _reserved = RegExp(r'^(CON|PRN|AUX|NUL|COM[0-9¹²³]|LPT[0-9¹²³])(\.|$)', caseSensitive: false);
const _maxNameBytes = 180;

String _safeName(String text) {
  final runes = text.replaceAll(_unsafe, ' ').runes.where((rune) => rune < 0xD800 || rune > 0xDFFF);
  return String.fromCharCodes(runes).replaceAll(RegExp(r'\s+'), ' ').replaceAll(RegExp(r'^[. ]+|[. ]+$'), '');
}

/// A file name for a surface called [title], or for one [part] of it.
String exportFileName(String title, String extension, {String? part}) {
  var name = _safeName(title);
  final detail = part == null ? '' : _safeName(part);
  if (detail.isNotEmpty) name = name.isEmpty ? detail : '$name - $detail';
  if (name.isEmpty) name = 'surface';
  if (_reserved.hasMatch(name)) name = '_$name';
  while (utf8.encode(name).length > _maxNameBytes) {
    name = String.fromCharCodes(name.runes.take(name.runes.length - 1));
  }
  return '${name.replaceAll(RegExp(r'[. ]+$'), '')}.$extension';
}
