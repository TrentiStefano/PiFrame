import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame/data/surfaces/surface_device_settings.dart';
import 'package:pi_frame/domain/session/generated_surface.dart';
import 'package:pi_frame/domain/session/session_state.dart';
import 'package:pi_frame/features/transcript/native_surface.dart';
import 'package:pi_frame/features/transcript/native_surface_diagram.dart';
import 'package:pi_frame/features/transcript/native_surface_diagram_painter.dart';
import 'package:pi_frame/features/transcript/native_surface_view_state.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

final _fixtures =
    jsonDecode(File('../../packages/pcp-spec/fixtures/surfaces.json').readAsStringSync()) as Map<String, Object?>;

Map<String, Object?> _diagrams([List<Object?>? components]) {
  final definition = jsonDecode(jsonEncode(_fixtures['diagrams'])) as Map<String, Object?>;
  if (components != null) {
    ((definition['message'] as Map)['createSurface'] as Map)['components'] = components;
  }
  return definition;
}

Map<String, Object?> _mermaid(String source) => {
  'id': 'root',
  'component': 'Mermaid',
  'label': 'Calls',
  'summary': 'The client calls the service.',
  'source': source,
};

ToolExecutionState _tool(Map<String, Object?> args) =>
    ToolExecutionState(toolCallId: 'diagrams', toolName: 'ui_render', output: 'Diagrams.', args: args);

void main() {
  late ProviderContainer container;
  late ScrollController chat;

  Future<void> show(
    WidgetTester tester,
    Map<String, Object?> args, {
    double width = 780,
    FrameTokens? tokens,
    SurfaceInlineHeight cap = SurfaceInlineHeight.full,
  }) async {
    final surface = NativeSurface.fromTool(_tool(args), 'session');
    expect(surface, isNotNull);
    final storage = File('${Directory.systemTemp.createTempSync('diagram').path}/device.json');
    addTearDown(() => storage.parent.deleteSync(recursive: true));
    container = ProviderContainer(
      overrides: [
        surfaceDeviceSettingsProvider.overrideWith(
          (ref) => SurfaceDeviceSettingsNotifier(storageFile: storage)..setInlineHeight(cap),
        ),
      ],
    );
    addTearDown(container.dispose);
    chat = ScrollController();
    addTearDown(chat.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: ThemeData(extensions: [tokens ?? FrameTokens.dark]),
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: width,
                child: SingleChildScrollView(
                  controller: chat,
                  child: Column(children: [surface!, const SizedBox(height: 900)]),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String key) async {
    final finder = find.byKey(ValueKey(key));
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  SurfaceDiagramState stateOf(String id) {
    final surface = GeneratedSurface.fromTool(_tool(_diagrams()))!;
    final view = container
        .read(nativeSurfaceViewStatesProvider)
        .of(('session', surface.identity!), (1, 'diagrams'), surface.components);
    return view.component(id, SurfaceDiagramState.new);
  }

  test('a saved diagram rejects broken references', () {
    expect(GeneratedSurface.fromTool(_tool(_diagrams())), isNotNull);
    for (final rejected in (_fixtures['rejectedDiagrams'] as List<Object?>).cast<Map<String, Object?>>()) {
      expect(
        GeneratedSurface.fromTool(_tool(_diagrams([rejected['component']]))),
        isNull,
        reason: rejected['reason'] as String,
      );
    }
  });

  test('a later revision keeps the viewport and the selection', () {
    final surface = GeneratedSurface.fromTool(_tool(_diagrams()))!;
    final earlier = NativeSurfaceViewState();
    earlier.component('flow', SurfaceDiagramState.new)
      ..scale = 1.5
      ..selected = 'db';
    final later = NativeSurfaceViewState.carry(earlier, surface.components).component('flow', SurfaceDiagramState.new);
    expect((later.scale, later.selected), (1.5, 'db'));
  });

  testWidgets('draws the flowchart, the Mermaid source and the timeline with their summaries', (tester) async {
    for (final tokens in [FrameTokens.dark, FrameTokens.light]) {
      await show(tester, _diagrams(), tokens: tokens, width: 320);
      expect(find.text('Requests reach the cache first. A miss goes to the database.'), findsOneWidget);
      expect(find.text('Producers feed a queue that workers drain.'), findsOneWidget);
      expect(find.text('Canary done, full rollout next week.'), findsOneWidget);
      for (final label in ['API', 'Cache hit?', 'Database', 'Producer', 'Queue', 'Worker']) {
        expect(find.byKey(ValueKey('surface-diagram-node-$label')), findsNothing);
      }
      expect(find.byKey(const ValueKey('surface-diagram-flow-node-cache')), findsOneWidget);
      expect(find.byKey(const ValueKey('surface-diagram-source-node-Q')), findsOneWidget);
      expect(find.text('5% of traffic'), findsOneWidget);
      expect(find.text('Done'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('selecting a node shows its details and connections, kept for every view', (tester) async {
    await show(tester, _diagrams());
    await tap(tester, 'surface-diagram-flow-node-api');
    expect(find.text('Receives requests'), findsOneWidget);
    expect(find.text('To Cache hit?'), findsOneWidget);
    expect(stateOf('flow').selected, 'api');

    await tap(tester, 'surface-diagram-flow-node-db');
    expect(find.text('To Cache hit?: fill'), findsOneWidget);
    expect(find.text('From Cache hit?: miss'), findsOneWidget);
    expect(find.text('Loops to itself: retry'), findsOneWidget);
    expect(find.text('Group: Storage'), findsOneWidget);
  });

  testWidgets('the wheel scrolls the chat; zoom is deliberate, by button, Ctrl and wheel, keys or pinch', (
    tester,
  ) async {
    await show(tester, _diagrams());
    final canvas = find.byKey(const ValueKey('surface-diagram-flow-canvas'));
    final pointer = TestPointer(1, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(pointer.hover(tester.getCenter(canvas)));
    await tester.sendEventToBinding(pointer.scroll(const Offset(0, 60)));
    await tester.pumpAndSettle();
    expect(chat.offset, 60);
    expect(stateOf('flow').scale, isNull);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendEventToBinding(pointer.hover(tester.getCenter(canvas)));
    await tester.sendEventToBinding(pointer.scroll(const Offset(0, -60)));
    await tester.pumpAndSettle();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    expect(chat.offset, 60);
    final zoomed = stateOf('flow').scale!;

    await tap(tester, 'surface-diagram-flow-zoom-in');
    expect(stateOf('flow').scale, greaterThan(zoomed));
    await tap(tester, 'surface-diagram-flow-fit');
    expect(stateOf('flow').scale, isNull);
    await tap(tester, 'surface-diagram-flow-zoom-out');
    expect(stateOf('flow').scale, lessThan(1));
    await tap(tester, 'surface-diagram-flow-fit');

    await tester.ensureVisible(canvas);
    await tester.pumpAndSettle();
    final centre = tester.getCenter(canvas);
    final first = await tester.startGesture(centre - const Offset(30, 0), pointer: 7);
    final second = await tester.startGesture(centre + const Offset(30, 0), pointer: 8);
    for (var i = 0; i < 4; i++) {
      await first.moveBy(const Offset(-20, 0));
      await second.moveBy(const Offset(20, 0));
      await tester.pump();
    }
    await first.up();
    await second.up();
    await tester.pumpAndSettle();
    expect(stateOf('flow').scale, isNotNull);
  });

  testWidgets('a one-finger drag scrolls the chat at fit and pans the diagram once zoomed', (tester) async {
    await show(tester, _diagrams());
    final canvas = find.byKey(const ValueKey('surface-diagram-flow-canvas'));
    await tester.drag(canvas, const Offset(0, -80));
    await tester.pumpAndSettle();
    expect(chat.offset, greaterThan(0));

    for (var i = 0; i < 4; i++) {
      await tap(tester, 'surface-diagram-flow-zoom-in');
    }
    await tester.ensureVisible(canvas);
    await tester.pumpAndSettle();
    final offset = chat.offset;
    final before = stateOf('flow').centre!;
    await tester.drag(canvas, const Offset(0, -80));
    await tester.pumpAndSettle();
    expect(chat.offset, offset);
    expect(stateOf('flow').centre!.y, greaterThan(before.y));
  });

  testWidgets('under an inline height cap the diagram leaves room to scroll and passes the wheel on', (tester) async {
    await show(tester, _diagrams(), cap: SurfaceInlineHeight.compact);
    final canvas = find.byKey(const ValueKey('surface-diagram-flow-canvas'));
    // Part of the capped card stays free of the diagram, however far it is zoomed.
    expect(tester.getSize(canvas).height, lessThanOrEqualTo(320 * 0.6));
    final card = find.ancestor(of: canvas, matching: find.byType(SingleChildScrollView)).first;
    final inner = tester.widget<SingleChildScrollView>(card);
    final position = tester.state<ScrollableState>(find.descendant(of: card, matching: find.byType(Scrollable)).first);
    expect(inner.primary, isFalse);

    // A drag at fit scrolls the card.
    await tester.drag(canvas, const Offset(0, -60));
    await tester.pumpAndSettle();
    expect(position.position.pixels, greaterThan(0));
    expect(stateOf('flow').scale, isNull);

    // The wheel moves the card, and the chat once the card is at its end.
    final pointer = TestPointer(1, PointerDeviceKind.mouse);
    Future<void> wheel() async {
      await tester.sendEventToBinding(pointer.hover(tester.getCenter(card)));
      await tester.sendEventToBinding(pointer.scroll(const Offset(0, 2000)));
      await tester.pumpAndSettle();
    }

    await wheel();
    expect(position.position.pixels, position.position.maxScrollExtent);
    await wheel();
    expect(chat.offset, greaterThan(0));
    expect(stateOf('flow').scale, isNull);
  });

  testWidgets('the keyboard selects nodes, zooms and fits', (tester) async {
    await show(tester, _diagrams());
    await tap(tester, 'surface-diagram-flow-node-api');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(stateOf('flow').selected, 'cache');
    await tester.sendKeyEvent(LogicalKeyboardKey.equal);
    await tester.pumpAndSettle();
    expect(stateOf('flow').scale, isNotNull);
    await tester.sendKeyEvent(LogicalKeyboardKey.digit0);
    await tester.pumpAndSettle();
    expect(stateOf('flow').scale, isNull);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(stateOf('flow').selected, isNull);
  });

  testWidgets('screen readers get the summary and every node and connection', (tester) async {
    final handle = tester.ensureSemantics();
    await show(tester, _diagrams());
    expect(find.bySemanticsLabel(RegExp('Cache hit\\? to Database: miss')), findsOneWidget);
    await tap(tester, 'surface-diagram-flow-list');
    expect(find.textContaining('Database to Cache hit?: fill'), findsOneWidget);
    handle.dispose();
  });

  testWidgets('Mermaid outside the subset shows why, the summary and the source', (tester) async {
    for (final (source, message) in [
      ('sequenceDiagram\n  A->>B: hi', 'This diagram is not drawn: sequenceDiagram is not a supported diagram type.'),
      (
        'flowchart TD\n  a --> b\n  click a "https://example.test"',
        'This diagram is not drawn: line 3 uses click, which is not supported.',
      ),
      ('flowchart TD\n  a -->', 'This diagram is not drawn: line 2 could not be read.'),
    ]) {
      await show(tester, _diagrams([_mermaid(source)]), width: 320);
      expect(find.text(message), findsOneWidget);
      expect(find.text('The client calls the service.'), findsOneWidget);
      expect(find.byType(SelectableText), findsOneWidget);
      expect(tester.widget<SelectableText>(find.byType(SelectableText)).textSpan!.toPlainText(), source);
      expect(find.byKey(const ValueKey('surface-diagram-root-canvas')), findsNothing);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('a group title is drawn over the lines that cross it', (tester) async {
    await show(tester, _diagrams([_mermaid('flowchart TB\na --> b\nsubgraph s [Storage]\nb\nend')]));
    final drawing = find.byWidgetPredicate((widget) => widget is CustomPaint && widget.painter is DiagramPainter);
    // The only text the painter draws here is the title: the edge has no label and nodes are widgets.
    expect(
      tester.renderObject(drawing),
      paints
        ..path()
        ..path()
        ..rrect()
        ..paragraph(),
    );
  });

  testWidgets('a diagram too tangled to lay out keeps its summary and list', (tester) async {
    final flow = (_diagrams()['message'] as Map)['createSurface'] as Map;
    final chart = Map<String, Object?>.of((flow['components'] as List)[1] as Map<String, Object?>);
    chart['id'] = 'root';
    chart['groups'] = <Object>[];
    chart['nodes'] = [
      for (var i = 0; i < 60; i++) {'id': 'n$i', 'label': 'Step $i', 'detail': '', 'shape': 'box'},
    ];
    chart['edges'] = [
      for (var i = 0; i < 59; i++) {'from': 'n$i', 'to': 'n${i + 1}', 'label': '', 'kind': 'arrow'},
      for (var i = 0; i < 61; i++) {'from': 'n0', 'to': 'n59', 'label': '', 'kind': 'arrow'},
    ];
    await show(tester, _diagrams([chart]));
    expect(find.text('This diagram is too large to draw.'), findsOneWidget);
    expect(find.textContaining('Step 58 to Step 59'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
