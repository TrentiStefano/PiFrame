import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame/domain/session/generated_surface.dart';
import 'package:pi_frame/domain/session/session_state.dart';
import 'package:pi_frame/domain/session/surface_chart.dart';
import 'package:pi_frame/features/transcript/native_surface.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

Map<String, Object?> _fixtures() =>
    jsonDecode(File('../../packages/pcp-spec/fixtures/surfaces.json').readAsStringSync()) as Map<String, Object?>;

Map<String, Object?> _charts() => Map<String, Object?>.from(_fixtures()['charts'] as Map);

Map<String, Object?> _single(Object? chart) {
  final definition = _charts();
  final message = definition['message'] as Map<String, Object?>;
  final creation = message['createSurface'] as Map<String, Object?>;
  return {
    ...definition,
    'message': {
      ...message,
      'createSurface': {
        ...creation,
        'components': [chart],
      },
    },
  };
}

GeneratedSurface? _surface(Map<String, Object?> args) => GeneratedSurface.fromTool(
  ToolExecutionState(toolCallId: 'charts', toolName: 'ui_render', output: 'Saved charts', args: args),
);

Future<void> _show(WidgetTester tester, Map<String, Object?> args, {double width = 640, FrameTokens? tokens}) async {
  final tool = ToolExecutionState(toolCallId: 'charts', toolName: 'ui_render', output: 'Saved charts', args: args);
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        theme: ThemeData(extensions: [tokens ?? FrameTokens.dark]),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: width,
              child: SingleChildScrollView(child: NativeSurface.fromTool(tool, 'session')),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Map<String, Object?> _chart(String id) {
  final message = _charts()['message'] as Map;
  final components = (message['createSurface'] as Map)['components'] as List;
  return Map<String, Object?>.from(components.firstWhere((node) => (node as Map)['id'] == id) as Map);
}

Finder _plot(String id) => find.byKey(ValueKey('surface-chart-$id-plot'));

void main() {
  test('saved charts of every type are restored', () {
    expect(_surface(_charts())?.components, hasLength(6));
  });

  test('a saved chart with data it cannot show is not restored', () {
    for (final rejected in _fixtures()['rejectedCharts'] as List) {
      final {'reason': reason, 'chart': chart} = rejected as Map<String, Object?>;
      expect(_surface(_single(chart)), isNull, reason: '$reason: $chart');
    }
  });

  test('a stacked chart piles positive values up and negative values down from zero', () {
    final bands = chartBands([
      [8, 5],
      [-3, 6],
      [2, -1],
    ], stacked: true);
    expect(bands[0], [(low: 0, high: 8), (low: 0, high: 5)]);
    expect(bands[1], [(low: -3, high: 0), (low: 5, high: 11)]);
    expect(bands[2], [(low: 8, high: 10), (low: -1, high: 0)]);
  });

  test('a selection names the series, position and value of every selected point', () {
    final chart = _surface(_charts())!.components['latency']!;
    expect(chartSelectionData(chart, const ChartSelection(0, 1), hidden: const {}), [
      (series: 'Median', at: 'Monday', value: 120),
      (series: '95th percentile', at: 'Monday', value: 310),
      (series: 'Median', at: 'Tuesday', value: 95),
      (series: '95th percentile', at: 'Tuesday', value: null),
    ]);
    expect(chartSelectionData(chart, const ChartSelection(2, 2), hidden: const {1}), [
      (series: 'Median', at: 'Wednesday', value: 101),
    ]);
    final scatter = _surface(_charts())!.components['cost']!;
    expect(chartSelectionData(scatter, const ChartSelection(1, 1, series: 1), hidden: const {}), [
      (series: 'Uncached', at: 64, value: 140),
    ]);
  });

  test('axis ticks cover equal, very large and very small values', () {
    for (final (low, high) in [(0, 0), (5, 5), (-1e15, 1e15), (1e-12, 3e-12), (-3, 0)]) {
      final axis = ChartAxis.fit(low, high);
      expect(axis.min, lessThanOrEqualTo(low));
      expect(axis.max, greaterThanOrEqualTo(high));
      expect(axis.min, lessThan(axis.max));
      expect(axis.ticks.length, inInclusiveRange(2, 8));
    }
    expect(formatChartValue(1e15), '1e+15');
    expect(formatChartValue(0.000001), '1e-6');
    expect(formatChartValue(120.0), '120');
    expect(formatChartValue(-94.25), '-94.25');
  });

  testWidgets('every chart type shows its name and a legend for each series and slice', (tester) async {
    tester.view.physicalSize = const Size(800, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await _show(tester, _charts());

    for (final id in ['latency', 'balance', 'traffic', 'share', 'cost']) {
      expect(_plot(id), findsOneWidget, reason: id);
    }
    expect(find.text('Response time'), findsOneWidget);
    expect(find.text('95th percentile'), findsOneWidget);
    expect(find.text('Unit tests: 90 (30%)'), findsOneWidget);
    expect(find.text('Uncached'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('pointer and keyboard read values, select a range and hide a series', (tester) async {
    await _show(tester, _single({..._chart('latency'), 'id': 'root'}));
    final plot = _plot('root');
    // The first category is at the left of the plot, after the value axis.
    final left = tester.getTopLeft(plot) + const Offset(80, 60);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(left);
    await tester.pump();
    expect(find.text('Monday: Median 120, 95th percentile 310'), findsOneWidget);

    await tester.tapAt(left);
    await tester.pumpAndSettle();
    expect(find.text('Selected: Monday'), findsOneWidget);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pump();
    expect(find.text('Selected: Monday to Tuesday'), findsOneWidget);
    expect(find.text('Tuesday: Median 95, 95th percentile no value'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('surface-chart-root-legend-1')));
    await tester.pump();
    expect(find.text('Tuesday: Median 95'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.tap(plot);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(find.textContaining('Selected: '), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('surface-chart-root-clear')));
    await tester.pump();
    expect(find.textContaining('Selected: '), findsNothing);
  });

  testWidgets('touching and holding another point extends the selection to it', (tester) async {
    await _show(tester, _single({..._chart('latency'), 'id': 'root'}));
    final plot = tester.getRect(_plot('root'));
    await tester.tapAt(plot.topLeft + const Offset(80, 60));
    await tester.pumpAndSettle();
    expect(find.text('Selected: Monday'), findsOneWidget);
    await tester.longPressAt(plot.topRight + const Offset(-40, 60));
    await tester.pumpAndSettle();
    expect(find.text('Selected: Monday to Wednesday'), findsOneWidget);
  });

  testWidgets('a scatter point and a slice are read and selected by name', (tester) async {
    await _show(tester, _single({..._chart('cost'), 'id': 'root'}));
    await tester.tap(_plot('root'));
    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(find.text('Uncached: Kilobytes 64, Milliseconds 140'), findsOneWidget);
    expect(find.text('Selected: Uncached (64, 140)'), findsOneWidget);

    await _show(tester, _single({..._chart('share'), 'id': 'root'}));
    await tester.tap(_plot('root'));
    await tester.sendKeyEvent(LogicalKeyboardKey.home);
    await tester.pump();
    expect(find.text('Build: 210 (70%)'), findsNWidgets(2));
  });

  testWidgets('screen readers and the values list get every actual value', (tester) async {
    final semantics = tester.ensureSemantics();
    await _show(tester, _single({..._chart('latency'), 'id': 'root'}));
    const text =
        'Response time. Line chart. Milliseconds by Day.\n'
        'Median: Monday 120, Tuesday 95, Wednesday 101\n'
        '95th percentile: Monday 310, Tuesday no value, Wednesday 280';
    expect(find.bySemanticsLabel(text), findsOneWidget);
    await tester.tap(find.text('Show values'));
    await tester.pump();
    expect(find.text(text), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('empty, single, all-zero, extreme and long-labelled data stay readable in a narrow pane', (tester) async {
    final line = {..._chart('latency'), 'id': 'root'};
    Map<String, Object?> series(List<String> categories, List<Object?> values, {String kind = 'line'}) => _single({
      ...line,
      'kind': kind,
      'categories': categories,
      'series': [
        {'label': 'A series label long enough to wrap across the narrow pane more than once', 'values': values},
      ],
    });
    final slices = {..._chart('share'), 'id': 'root'};

    await _show(tester, series(const [], const []), width: 250);
    expect(find.text('No data'), findsOneWidget);
    await _show(tester, _single({...slices, 'slices': <Object>[]}), width: 250);
    expect(find.text('No data'), findsOneWidget);
    await _show(
      tester,
      _single({
        ...slices,
        'slices': [
          {'label': 'Build', 'value': 0},
        ],
      }),
      width: 250,
    );
    expect(find.text('All values are zero'), findsOneWidget);
    await _show(tester, series(['Only'], [0], kind: 'bar'), width: 250);
    expect(_plot('root'), findsOneWidget);
    await _show(tester, series(['Huge', 'Tiny'], [1e15, -1e-9], kind: 'area'), width: 250);
    await tester.tap(_plot('root'));
    await tester.sendKeyEvent(LogicalKeyboardKey.home);
    await tester.pump();
    expect(find.textContaining('1e+15'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('surface-chart-root-legend-0')));
    await tester.pump();
    expect(find.text('All series are hidden'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a theme change keeps the hidden series and selection', (tester) async {
    final args = _single({..._chart('balance'), 'id': 'root'});
    await _show(tester, args);
    await tester.tap(find.byKey(const ValueKey('surface-chart-root-legend-0')));
    await tester.tap(_plot('root'));
    await tester.sendKeyEvent(LogicalKeyboardKey.home);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();

    await _show(tester, args, tokens: FrameTokens.light);
    expect(find.text('Selected: Monday'), findsOneWidget);
    await tester.tap(_plot('root'));
    await tester.sendKeyEvent(LogicalKeyboardKey.home);
    await tester.pump();
    expect(find.text('Monday: Removed -3, Retried 2'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
