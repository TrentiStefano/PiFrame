import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame/domain/session/surface_chart.dart';
import 'package:pi_frame/domain/session/surface_export.dart';
import 'package:pi_frame_protocol/pi_frame_protocol.dart';

/// An RFC 4180 reader, so that what is written is checked by what a spreadsheet would read.
List<List<String>> parseCsv(String csv) {
  final rows = <List<String>>[];
  var row = <String>[];
  final field = StringBuffer();
  var quoted = false;
  for (var i = 0; i < csv.length; i++) {
    final char = csv[i];
    if (quoted) {
      if (char != '"') {
        field.write(char);
      } else if (i + 1 < csv.length && csv[i + 1] == '"') {
        field.write('"');
        i++;
      } else {
        quoted = false;
      }
    } else if (char == '"') {
      quoted = true;
    } else if (char == ',') {
      row.add(field.toString());
      field.clear();
    } else if (char == '\r' && i + 1 < csv.length && csv[i + 1] == '\n') {
      rows.add(row..add(field.toString()));
      field.clear();
      row = <String>[];
      i++;
    } else {
      field.write(char);
    }
  }
  return rows;
}

List<List<String>> decode(List<int> bytes) {
  expect(bytes.take(3), [0xEF, 0xBB, 0xBF], reason: 'Excel reads UTF-8 only with its mark');
  return parseCsv(utf8.decode(bytes.sublist(3)));
}

SurfaceTable table(List<Map<String, Object?>> columns, List<List<Object?>> rows) => SurfaceTable.parse({
  'id': 'table',
  'component': 'Table',
  'columns': columns,
  'rows': [
    for (final (index, cells) in rows.indexed) {'id': 'r$index', 'cells': cells},
  ],
});

Map<String, Object?> column(String label, String kind) => {'label': label, 'kind': kind, 'total': false};

SurfaceComponent chart(String id) {
  final fixtures = jsonDecode(File('../../packages/pcp-spec/fixtures/surfaces.json').readAsStringSync()) as Map;
  final message = (fixtures['charts'] as Map)['message'] as Map;
  final nodes = (message['createSurface'] as Map)['components'] as List;
  return SurfaceComponent.parse(nodes.firstWhere((node) => (node as Map)['id'] == id));
}

String format(Object? value) => value == null ? '' : '$value';

void main() {
  test('a table is written with its exact values, quoted by RFC 4180', () {
    final servers = table(
      [column('Name, "short"', 'text'), column('p95\nms', 'number'), column('Up', 'boolean')],
      [
        ['a,b', 1234567.891, true],
        ['say "hi"\r\nagain', -0.000001, false],
        ['ünï 漢', null, null],
      ],
    );

    expect(decode(csvBytes(tableCsvRows(servers, servers.rows))), [
      ['Name, "short"', 'p95\nms', 'Up'],
      ['a,b', '1234567.891', 'true'],
      ['say "hi"\r\nagain', '-0.000001', 'false'],
      ['ünï 漢', '', ''],
    ]);
  });

  test('text a spreadsheet would run as a formula is made inert, and numbers are left alone', () {
    const hostile = ['=HYPERLINK("http://x")', '+cmd|calc', '-2+3', '@SUM(A1)', '\tx', '\r=1'];
    const harmless = ['-5', '+3.5', '-1.2e-7', 'a=b', ''];
    final cells = table(
      [column('=label', 'text'), column('n', 'number')],
      [
        for (final value in [...hostile, ...harmless]) [value, -42.5],
      ],
    );

    final rows = decode(csvBytes(tableCsvRows(cells, cells.rows)));
    expect(rows.first, ["'=label", 'n']);
    expect([for (final row in rows.skip(1)) row.first], [for (final value in hostile) "'$value", ...harmless]);
    expect(rows.skip(1).map((row) => row.last).toSet(), {'-42.5'});
  });

  test('a filter and a sort decide the rows, and selected rows alone are taken when there are any', () {
    final servers = table(
      [column('Name', 'text'), column('Ms', 'number')],
      [
        ['api', 30],
        ['db', 10],
        ['api-2', null],
        ['cache', 20],
      ],
    );
    List<String> ids(TableSelection selection) => [for (final row in selection.rows) row.id];

    final plain = tableSelection(servers, format: format);
    expect(ids(plain), ['r0', 'r1', 'r2', 'r3']);
    expect((plain.filtered, plain.sorted, plain.selected), (false, false, 0));

    final narrowed = tableSelection(servers, query: 'API', sortColumn: 1, ascending: false, format: format);
    expect(ids(narrowed), ['r0', 'r2']);
    expect((narrowed.filtered, narrowed.sorted), (true, true));

    final picked = tableSelection(servers, query: 'api', sortColumn: 1, selectedIds: {'r1', 'r0'}, format: format);
    expect(ids(picked), ['r1', 'r0']);
    expect((picked.filtered, picked.selected), (false, 2));
  });

  test('a chart is written from its data, without hidden series and within the selected range', () {
    final latency = chart('latency');
    final all = decode(csvBytes(chartCsvRows(latency)));
    expect(all.first, ['Day', 'Median', '95th percentile']);
    expect(all[1], ['Monday', '120', '310']);
    expect(all[2], ['Tuesday', '95', '']);

    final narrowed = decode(csvBytes(chartCsvRows(latency, hidden: {1}, selection: const ChartSelection(1, 2))));
    expect(narrowed, [
      ['Day', 'Median'],
      ['Tuesday', '95'],
      ['Wednesday', '101'],
    ]);

    final points = decode(csvBytes(chartCsvRows(chart('cost'), selection: const ChartSelection(1, 1, series: 1))));
    expect(points, hasLength(2));
    expect(points[1], ['Uncached', '64', '140']);
  });

  test('a file name comes from the title and is safe on Windows, macOS and Linux', () {
    expect(exportFileName('Latency: p95 / p50?', 'csv'), 'Latency p95 p50.csv');
    expect(exportFileName('..\\..//etc/passwd', 'svg'), 'etc passwd.svg');
    expect(exportFileName('CON', 'png'), '_CON.png');
    expect(exportFileName('lpt1.data', 'png'), '_lpt1.data.png');
    expect(exportFileName(' .hidden. ', 'png'), 'hidden.png');
    expect(exportFileName('a\u0000b\nc\u202Egnp.exe', 'png'), 'a b c gnp.exe.png');
    expect(exportFileName('<>|*"', 'json'), 'surface.json');
    expect(exportFileName('Servers', 'csv', part: 'by/region'), 'Servers - by region.csv');
    final long = exportFileName('漢' * 500, 'json');
    expect(utf8.encode(long).length, lessThanOrEqualTo(200));
    expect(long, endsWith('.json'));
  });
}
