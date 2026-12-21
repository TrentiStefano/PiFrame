import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame/domain/session/generated_surface.dart';
import 'package:pi_frame/domain/session/session_state.dart';
import 'package:pi_frame/features/transcript/native_surface.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

Map<String, Object?> _fixture() {
  final fixtures =
      jsonDecode(File('../../packages/pcp-spec/fixtures/surfaces.json').readAsStringSync()) as Map<String, Object?>;
  return Map<String, Object?>.from(fixtures['dashboard'] as Map);
}

Future<void> _show(WidgetTester tester, Map<String, Object?> args, {double width = 780}) async {
  final tool = ToolExecutionState(
    toolCallId: 'release',
    toolName: 'ui_render',
    output: 'The release has 107 checks across four jobs.',
    args: args,
  );
  final surface = NativeSurface.fromTool(tool, 'session');
  expect(surface, isNotNull);
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        theme: ThemeData(extensions: [FrameTokens.dark]),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: width,
              child: SingleChildScrollView(child: surface),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('dashboard sorts numbers and keeps a selected job through filters', (tester) async {
    await _show(tester, _fixture());
    final smoke = find.text('Smoke tests');
    final lint = find.text('Lint');
    final checks = find.text('Checks');
    final smokeCheckbox = find.byKey(const ValueKey('surface-table-jobs-select-smoke-win'));
    final filter = find.byKey(const ValueKey('surface-table-jobs-filter-field'));

    expect(find.text('75%'), findsOneWidget);
    expect(find.text('Checks total: 107'), findsOneWidget);
    expect(find.text('4 of 4 rows'), findsOneWidget);
    await tester.tap(smokeCheckbox);
    await tester.tap(checks);
    await tester.pumpAndSettle();

    expect(tester.getTopLeft(smoke).dy, lessThan(tester.getTopLeft(lint).dy));
    expect(
      tester.getTopLeft(find.text('Browser checks')).dy,
      greaterThan(tester.getTopLeft(find.text('Unit tests')).dy),
    );
    expect(tester.widget<Checkbox>(smokeCheckbox).value, true);
    expect(find.text('Checks total: 107'), findsOneWidget);

    await tester.enterText(filter, 'linux');
    await tester.pumpAndSettle();
    expect(smoke, findsNothing);
    expect(find.text('2 of 4 rows'), findsOneWidget);
    expect(find.text('Checks total: 98'), findsOneWidget);
    expect(find.text('1 selected'), findsOneWidget);
    await tester.enterText(filter, 'Windows');
    await tester.pumpAndSettle();
    expect(tester.widget<Checkbox>(smokeCheckbox).value, true);
    expect(find.text('Checks total: 9'), findsOneWidget);
  });
  testWidgets('wide tables can be panned in a narrow pane and distinguish missing and empty results', (tester) async {
    await _show(tester, _fixture(), width: 290);
    final scroller = find.byKey(const ValueKey('surface-table-jobs-scroll'));
    final duration = find.text('Duration (s)');
    expect(duration.hitTestable(), findsNothing);
    await tester.drag(scroller, const Offset(-500, 0));
    await tester.pumpAndSettle();
    expect(duration.hitTestable(), findsOneWidget);
    expect(find.text('—'), findsNWidgets(3));

    final filter = find.byKey(const ValueKey('surface-table-jobs-filter-field'));
    await tester.enterText(filter, 'unknown runner');
    await tester.pumpAndSettle();
    expect(find.text('No matching rows'), findsOneWidget);
    expect(find.text('0 of 4 rows'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('saved dashboard rejects a row whose cell does not match the column type', () {
    final args = _withTable([
      {
        'id': 'invalid',
        'cells': ['Unit tests', '86'],
      },
    ]);
    final surface = GeneratedSurface.fromTool(
      ToolExecutionState(toolCallId: 'invalid', toolName: 'ui_render', output: 'A saved dashboard', args: args),
    );
    expect(surface, isNull);
  });

  testWidgets('a table with no rows shows an empty state without filter controls', (tester) async {
    await _show(tester, _withTable([]));
    expect(find.text('No data'), findsOneWidget);
    expect(find.byKey(const ValueKey('surface-table-jobs-filter-field')), findsNothing);
  });
}

Map<String, Object?> _withTable(List<Map<String, Object?>> rows) => {
  'schemaVersion': 1,
  'title': 'Release checks',
  'alternative': 'Release job details.',
  'message': {
    'version': '1.0',
    'createSurface': {
      'surfaceId': 'readiness',
      'catalogId': 'piframe:1',
      'components': [
        {
          'id': 'root',
          'component': 'Column',
          'children': ['jobs'],
        },
        {
          'id': 'jobs',
          'component': 'Table',
          'columns': [
            {'label': 'Job', 'kind': 'text', 'total': false},
            {'label': 'Checks', 'kind': 'number', 'total': true},
          ],
          'rows': rows,
        },
      ],
    },
  },
};
