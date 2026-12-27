// The whole surface catalog and the custom visual card (#339) against the design system's accessibility rules: names,
// 28 px targets, contrast, no overflow at phone width or with large text, and every control reachable by Tab.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame/data/surfaces/visual_sandbox_registry.dart';
import 'package:pi_frame/domain/session/session_state.dart';
import 'package:pi_frame/features/transcript/native_surface.dart';
import 'package:pi_frame/ui/code/diff_block.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import 'support/fake_visual_sandbox.dart';

const _scenarios = [
  'native-surface-charts',
  'native-surface-dashboard',
  'native-surface-diagrams',
  'native-surface-form',
  'native-surface-layouts',
  'native-surface-review',
  'native-surface',
  'surface-submission',
  'native-visual',
];
const _minimum = Size(28, 28);

/// The first surface call of a scripted conversation, which is what the harness shows too.
ToolExecutionState _call(String scenario) {
  final saved = jsonDecode(File('../../tools/fake-pi/scenarios/$scenario.json').readAsStringSync());
  Map<String, dynamic>? found;
  void visit(Object? value) {
    if (found != null) return;
    if (value is List) value.forEach(visit);
    if (value is! Map<String, dynamic>) return;
    if (value['type'] == 'toolCall' && value['arguments'] is Map && (value['name'] as String).startsWith('ui_')) {
      found = value;
      return;
    }
    value.values.forEach(visit);
  }

  visit(saved);
  return ToolExecutionState(
    toolCallId: 'call',
    toolName: found!['name'] as String,
    args: found!['arguments'] as Map<String, dynamic>,
    output: 'shown',
    surfaceRevision: 1,
  );
}

/// Flutter's contrast check without lines of a single character, such as a diff's "}": it takes the two commonest
/// colors for text and background, and one character is less common than the line's fill. Longer lines have the same
/// colors and are checked.
class _TextContrast extends MinimumTextContrastGuideline {
  const _TextContrast();

  @override
  bool shouldSkipNode(SemanticsData data) => super.shouldSkipNode(data) || data.label.trim().length == 1;
}

List<SemanticsNode> _nodes(WidgetTester tester) {
  final nodes = <SemanticsNode>[];
  bool visit(SemanticsNode node) {
    // A checkbox inside its row speaks through the row.
    if (!node.isMergedIntoParent) nodes.add(node);
    node.visitChildren(visit);
    return true;
  }

  // The deprecated owner is not needed: any node leads to the root.
  var root = tester.getSemantics(find.byType(Scaffold));
  while (root.parent != null) {
    root = root.parent!;
  }
  visit(root);
  return nodes;
}

void main() {
  testWidgets('the mark of a hunk grows with the text once, not twice', (tester) async {
    Future<double> height(double scale) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(extensions: [FrameTokens.light]),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: const Scaffold(
            body: DiffBlock(diffText: '@@ -1,1 +1,1 @@\n-a\n+b', filename: 'a.txt', header: false),
          ),
        ),
      );
      return tester.getRect(find.text('HUNK')).height;
    }

    expect(await height(2), closeTo(2 * await height(1), 1));
  });

  testWidgets('an option is announced with the field it belongs to, whose label is not read twice', (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: ThemeData(extensions: [FrameTokens.light]),
          home: Scaffold(body: SingleChildScrollView(child: NativeSurface.fromTool(_call('native-surface-form'), 's'))),
        ),
      ),
    );
    await tester.pump();
    final groups = _nodes(tester).where((node) => node.label == 'First region');
    expect(groups, hasLength(1));
    final options = <String>[];
    bool visit(SemanticsNode node) {
      if (node.label.isNotEmpty) options.add(node.label);
      node.visitChildren(visit);
      return true;
    }

    groups.single.visitChildren(visit);
    expect(options, ['Europe', 'North America']);
    handle.dispose();
  });

  for (final scenario in _scenarios) {
    testWidgets('$scenario is named, reachable and readable in both themes, narrow and with large text', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      addTearDown(tester.view.reset);
      tester.view.devicePixelRatio = 1;
      final problems = <String>{};
      for (final (theme, tokens) in [('light', FrameTokens.light), ('dark', FrameTokens.dark)]) {
        for (final (width, scale) in [(900.0, 1.0), (360.0, 1.0), (360.0, 1.5)]) {
          final where = '$theme ${width.round()} x$scale';
          tester.view.physicalSize = Size(width, 3000);
          await tester.pumpWidget(
            ProviderScope(
              key: ValueKey(where),
              overrides: [
                visualPlatformProvider.overrideWithValue(VisualPlatform.windows),
                verifiedVisualBackendsProvider.overrideWithValue({VisualPlatform.windows: FakeVisualSandbox()}),
                visualExecutionAllowedProvider.overrideWithValue(true),
              ],
              child: MaterialApp(
                theme: ThemeData(
                  brightness: tokens == FrameTokens.dark ? Brightness.dark : Brightness.light,
                  extensions: [tokens],
                ),
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
                  child: child!,
                ),
                home: Scaffold(
                  backgroundColor: tokens.background,
                  body: SingleChildScrollView(child: NativeSurface.fromTool(_call(scenario), 's')),
                ),
              ),
            ),
          );
          for (var i = 0; i < 5; i++) {
            await tester.pump(const Duration(milliseconds: 100));
          }
          for (Object? error = tester.takeException(); error != null; error = tester.takeException()) {
            problems.add('$where: ${'$error'.split('\n').first}');
          }
          for (final guideline in [
            labeledTapTargetGuideline,
            const MinimumTapTargetGuideline(size: _minimum, link: 'DESIGN.md'),
            const _TextContrast(),
          ]) {
            final result = await guideline.evaluate(tester);
            if (!result.passed) problems.add('$where: ${result.reason}');
          }

          final reached = <int>{};
          for (var step = 0; step < 120; step++) {
            await tester.sendKeyEvent(LogicalKeyboardKey.tab);
            await tester.pump();
            final focused = _nodes(tester).where((node) => node.flagsCollection.isFocused == ui.Tristate.isTrue);
            if (focused.isEmpty) continue;
            final node = focused.last;
            final data = node.getSemanticsData();
            if ([data.label, data.value, data.tooltip, data.hint].every((text) => text.isEmpty)) {
              problems.add('$where: a stop without a name $node');
            }
            if (!reached.add(node.id) && reached.length > 1 && node.id == reached.first) break;
          }
          for (final node in _nodes(tester)) {
            final data = node.getSemanticsData();
            if (!data.hasAction(SemanticsAction.tap) || data.flagsCollection.isEnabled == ui.Tristate.isFalse) continue;
            if (!reached.contains(node.id)) problems.add('$where: Tab does not reach "${data.label}${data.tooltip}"');
          }
        }
      }
      handle.dispose();
      expect(problems, isEmpty, reason: problems.join('\n'));
    });
  }
}
