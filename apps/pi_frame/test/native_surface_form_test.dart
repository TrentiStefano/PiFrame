import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame/domain/session/generated_surface.dart';
import 'package:pi_frame/domain/session/session_state.dart';
import 'package:pi_frame/features/transcript/native_surface.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

ToolExecutionState _tool(String id, List<Map<String, Object>> components) => ToolExecutionState(
  toolCallId: id,
  toolName: 'ui_render',
  output: 'Choose how to roll out the service.',
  args: {
    'schemaVersion': 1,
    'title': 'Release plan',
    'alternative': 'Choose how to roll out the service.',
    'message': {
      'version': '1.0',
      'createSurface': {'surfaceId': 'release', 'catalogId': 'piframe:1', 'components': components},
    },
  },
);

void main() {
  testWidgets('plan edits, validation and reset stay in their own surface', (tester) async {
    final components = [
      {
        'id': 'root',
        'component': 'Column',
        'children': ['name', 'dry-run', 'locked', 'actions'],
      },
      {
        'id': 'name',
        'component': 'TextField',
        'label': 'Plan name',
        'value': 'Canary',
        'required': true,
        'maxLength': 40,
        'disabled': false,
      },
      {'id': 'dry-run', 'component': 'Checkbox', 'label': 'Dry run', 'value': false, 'disabled': false},
      {'id': 'locked', 'component': 'Switch', 'label': 'Production access', 'value': false, 'disabled': true},
      {
        'id': 'actions',
        'component': 'ButtonGroup',
        'children': ['validate', 'reset'],
      },
      {'id': 'validate', 'component': 'Button', 'label': 'Check plan', 'action': 'validate', 'disabled': false},
      {'id': 'reset', 'component': 'Button', 'label': 'Reset plan', 'action': 'reset', 'disabled': false},
    ];
    final first = _tool('first-plan', components);
    final second = _tool('second-plan', components);
    Future<void> show(FrameTokens tokens, bool narrow) => tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: ThemeData(extensions: [tokens]),
          home: Scaffold(
            body: SingleChildScrollView(
              child: Flex(
                direction: narrow ? Axis.vertical : Axis.horizontal,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(width: narrow ? 255 : 390, child: NativeSurface.fromTool(first, 'session')),
                  SizedBox(width: narrow ? 255 : 390, child: NativeSurface.fromTool(second, 'session')),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    Finder inPlan(String id, Finder child) =>
        find.descendant(of: find.byKey(ValueKey('surface_$id-plan')), matching: child);
    final firstName = inPlan('first', find.byType(TextFormField));
    final firstDryRun = inPlan('first', find.byType(CheckboxListTile));
    final secondDryRun = inPlan('second', find.byType(CheckboxListTile));
    await show(FrameTokens.dark, false);
    // Each surface's menu and expand controls come first in reading order.
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    final editable = find.descendant(of: firstName, matching: find.byType(EditableText));
    expect(tester.widget<EditableText>(editable).focusNode.hasFocus, isTrue);
    await tester.enterText(firstName, '');
    await tester.pump();
    expect(find.text('Enter a value.'), findsOneWidget);
    await tester.tap(inPlan('first', find.text('Check plan')), kind: PointerDeviceKind.touch);
    await tester.pumpAndSettle();
    expect(find.text('Check the highlighted fields.'), findsOneWidget);
    await tester.enterText(firstName, 'Staged rollout');
    await tester.tap(firstDryRun, kind: PointerDeviceKind.touch);
    await tester.tap(inPlan('first', find.text('Production access')), kind: PointerDeviceKind.touch);
    await tester.pumpAndSettle();
    expect(tester.widget<CheckboxListTile>(firstDryRun).value, isTrue);
    expect(tester.widget<CheckboxListTile>(secondDryRun).value, isFalse);
    expect(tester.widget<SwitchListTile>(inPlan('first', find.byType(SwitchListTile))).value, isFalse);
    expect(find.text('The form is valid.'), findsOneWidget);

    await show(FrameTokens.light, true);
    await tester.pumpAndSettle();
    expect(find.text('Staged rollout'), findsOneWidget);
    expect(tester.widget<CheckboxListTile>(firstDryRun).value, isTrue);
    expect(tester.takeException(), isNull);
    await tester.tap(inPlan('first', find.text('Reset plan')), kind: PointerDeviceKind.touch);
    await tester.pumpAndSettle();
    expect(find.text('Staged rollout'), findsNothing);
    expect(find.text('Canary'), findsNWidgets(2));
    expect(tester.widget<CheckboxListTile>(firstDryRun).value, isFalse);
  });

  testWidgets('selection, slider and native pickers update a release plan locally', (tester) async {
    final tool = _tool('rollout', [
      {
        'id': 'root',
        'component': 'Column',
        'children': ['region', 'traffic', 'verification', 'day', 'start'],
      },
      {
        'id': 'region',
        'component': 'Select',
        'label': 'First region',
        'value': 'eu',
        'options': [
          {'label': 'Europe', 'value': 'eu'},
          {'label': 'North America', 'value': 'na'},
        ],
        'disabled': false,
      },
      {
        'id': 'traffic',
        'component': 'Slider',
        'label': 'Initial traffic (%)',
        'value': 10,
        'min': 0,
        'max': 50,
        'disabled': false,
      },
      {'id': 'day', 'component': 'DatePicker', 'label': 'Maintenance date', 'value': '2027-01-21', 'disabled': false},
      {'id': 'start', 'component': 'TimePicker', 'label': 'Start time', 'value': '09:30', 'disabled': false},
      {
        'id': 'verification',
        'component': 'MultiSelect',
        'label': 'Verification steps',
        'value': ['smoke'],
        'options': [
          {'label': 'Smoke tests', 'value': 'smoke'},
          {'label': 'Latency check', 'value': 'latency'},
          {'label': 'Error budget', 'value': 'errors'},
        ],
        'disabled': false,
      },
    ]);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(body: SingleChildScrollView(child: NativeSurface.fromTool(tool, 'session'))),
        ),
      ),
    );
    final region = find.byKey(const ValueKey('surface-option-region-na'));
    final smoke = find.byKey(const ValueKey('surface-option-verification-smoke'));
    final latency = find.byKey(const ValueKey('surface-option-verification-latency'));
    await tester.tap(region, kind: PointerDeviceKind.touch);
    await tester.tap(latency, kind: PointerDeviceKind.touch);
    await tester.pumpAndSettle();
    expect(tester.widget<ChoiceChip>(region).selected, isTrue);
    expect(tester.widget<FilterChip>(smoke).selected, isTrue);
    expect(tester.widget<FilterChip>(latency).selected, isTrue);
    final traffic = find.byKey(const ValueKey('surface-field-traffic'));
    await tester.tap(traffic, kind: PointerDeviceKind.touch);
    await tester.pumpAndSettle();
    expect(tester.widget<Slider>(traffic).value, 25);
    final date = find.byKey(const ValueKey('surface-field-day'));
    await tester.tap(date);
    await tester.pumpAndSettle();
    await tester.tap(find.text('22'));
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.text('01/22/2027'), findsOneWidget);
    final time = find.byKey(const ValueKey('surface-field-start'));
    await tester.tap(time);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Switch to text input mode'));
    await tester.pumpAndSettle();
    final inputs = find.descendant(of: find.byType(TimePickerDialog), matching: find.byType(TextField));
    await tester.enterText(inputs.first, '10');
    await tester.enterText(inputs.last, '45');
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.text('10:45 AM'), findsOneWidget);
  });

  test('saved forms reject non-calendar dates and inconsistent choices or ranges', () {
    GeneratedSurface? decode(Map<String, Object> control) => GeneratedSurface.fromTool(
      _tool('saved', [
        {'id': 'root', 'label': 'Plan choice', 'disabled': false, ...control},
      ]),
    );
    expect(decode({'component': 'DatePicker', 'value': '2028-02-29'}), isNotNull);
    expect(decode({'component': 'DatePicker', 'value': '2027-02-29'}), isNull);
    expect(decode({'component': 'TimePicker', 'value': '25:01'}), isNull);
    expect(decode({'component': 'Slider', 'value': 6, 'min': 0, 'max': 5}), isNull);
    const option = {'value': 'canary', 'label': 'Canary'};
    expect(
      decode({
        'component': 'Select',
        'value': 'unknown',
        'options': [option],
      }),
      isNull,
    );
    expect(
      decode({
        'component': 'MultiSelect',
        'value': [],
        'options': [option],
      }),
      isNotNull,
    );
    expect(
      decode({
        'component': 'MultiSelect',
        'value': ['canary', 'canary'],
        'options': [option],
      }),
      isNull,
    );
  });
}
