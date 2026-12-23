import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame/domain/session/generated_surface.dart';
import 'package:pi_frame/domain/session/session_state.dart';
import 'package:pi_frame/features/transcript/native_surface.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

ToolExecutionState _tool(List<Map<String, Object>> components) => ToolExecutionState(
  toolCallId: 'queue-view',
  toolName: 'ui_render',
  output: 'The worker queue drains from the front.',
  args: {
    'schemaVersion': 1,
    'title': 'Worker queue',
    'alternative': 'The worker queue drains from the front.',
    'message': {
      'version': '1.0',
      'createSurface': {'surfaceId': 'queue', 'catalogId': 'piframe:1', 'components': components},
    },
  },
);

void main() {
  testWidgets('nested tabs and accordions keep their selection across reflow and theme changes', (tester) async {
    final tool = _tool([
      {
        'id': 'root',
        'component': 'Grid',
        'children': ['card', 'aside'],
      },
      {'id': 'card', 'component': 'Card', 'child': 'tabs'},
      {
        'id': 'tabs',
        'component': 'Tabs',
        'tabs': [
          {'label': 'Overview', 'child': 'overview'},
          {'label': 'Details', 'child': 'accordion'},
        ],
      },
      {'id': 'overview', 'component': 'Text', 'text': 'A worker handles each task.'},
      {
        'id': 'accordion',
        'component': 'Accordion',
        'items': [
          {'label': 'Scheduling policy', 'child': 'policy'},
        ],
      },
      {'id': 'policy', 'component': 'Text', 'text': 'First in, first out.'},
      {'id': 'aside', 'component': 'Badge', 'text': 'Stable', 'tone': 'success'},
    ]);
    Future<void> show(FrameTokens tokens, double width) => tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: ThemeData(extensions: [tokens]),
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
    final semantics = tester.ensureSemantics();
    final overview = find.text('Overview');
    final details = find.text('Details');
    final policy = find.text('Scheduling policy');
    final policySemantics = find.bySemanticsLabel('Scheduling policy');
    final body = find.text('First in, first out.');
    await show(FrameTokens.dark, 620);
    expect(find.text('A worker handles each task.'), findsOneWidget);
    expect(tester.getTopLeft(find.text('Stable')).dx, greaterThan(tester.getTopLeft(details).dx));
    // The surface's menu and expand controls come first.
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('A worker handles each task.'), findsNothing);
    expect(body, findsNothing);
    expect(tester.getSemantics(policySemantics), isSemantics(hasExpandedState: true, isExpanded: false));
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(body, findsOneWidget);

    expect(tester.getSemantics(policySemantics), isSemantics(hasExpandedState: true, isExpanded: true));
    await show(FrameTokens.light, 230);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(tester.getTopLeft(find.text('Stable')).dy, greaterThan(tester.getBottomLeft(policy).dy));
    expect(tester.widget<Text>(body).style?.color, FrameTokens.light.textPrimary);
    await tester.tap(overview, kind: PointerDeviceKind.touch);
    await tester.pumpAndSettle();
    await tester.tap(details);
    await tester.pumpAndSettle();
    expect(body, findsOneWidget);
    semantics.dispose();
  });

  test('saved surfaces allow embedded static images and reject external or oversized resources', () {
    const png = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGNgYGD4DwABBAEAX+XDSwAAAABJRU5ErkJggg==';
    ToolExecutionState image(String resource) => _tool([
      {'id': 'root', 'component': 'Image', 'png': resource, 'alt': 'A sample preview'},
    ]);
    expect(GeneratedSurface.fromTool(image(png)), isNotNull);
    expect(GeneratedSurface.fromTool(image('https://example.test/preview.png')), isNull);
    expect(GeneratedSurface.fromTool(image('file:///preview.png')), isNull);

    final bytes = base64Decode(png);
    ByteData.sublistView(bytes).setUint32(16, 513);
    expect(GeneratedSurface.fromTool(image(base64Encode(bytes))), isNull);
  });

  testWidgets('surface Markdown keeps links and file references readable as plain text', (tester) async {
    final tool = _tool([
      {
        'id': 'root',
        'component': 'Markdown',
        'text': '**Guide** [external reference](https://example.test) and `notes/queue.md`.',
      },
    ]);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(home: Scaffold(body: NativeSurface.fromTool(tool, 'session'))),
      ),
    );
    final markdown = find.text('Guide external reference and notes/queue.md.', findRichText: true);
    expect(markdown, findsOneWidget);
    final paragraph = tester.widget<RichText>(markdown).text as TextSpan;
    expect(paragraph.children?.whereType<TextSpan>().map((span) => span.recognizer), everyElement(isNull));
  });
}
