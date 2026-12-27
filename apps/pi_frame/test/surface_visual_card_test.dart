// What a reader sees of a custom visual (#324): the fallback everywhere, and the sandbox contract with a fake backend.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame/data/surfaces/visual_sandbox_registry.dart';
import 'package:pi_frame/domain/session/generated_surface.dart';
import 'package:pi_frame/domain/session/session_reducer.dart';
import 'package:pi_frame/domain/session/session_state.dart';
import 'package:pi_frame/domain/session/snapshot_reducer.dart';
import 'package:pi_frame/domain/session/surface_visual.dart';
import 'package:pi_frame/domain/session/surface_placement.dart';
import 'package:pi_frame/domain/session/transcript_grouping.dart';
import 'package:pi_frame/features/transcript/native_surface.dart';
import 'package:pi_frame_protocol/pi_frame_protocol.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import 'support/fake_visual_sandbox.dart';

const _source = 'onmessage = () => {};';

Map<String, dynamic> _definition({
  String source = _source,
  String kind = 'canvas',
  String id = 'orbit',
  List<String>? libraries,
}) => {
  'schemaVersion': 1,
  'title': 'Orbit $id',
  'alternative': 'One planet circles a star.',
  'visual': {
    'surfaceId': id,
    'kind': kind,
    'source': source,
    'data': {'period': 4},
    'libraries': ?libraries,
  },
};

ToolExecutionState _call({
  String source = _source,
  String kind = 'canvas',
  String id = 'orbit',
  int? revision = 1,
  List<String>? libraries,
}) => ToolExecutionState(
  toolCallId: '$id-$revision',
  toolName: 'ui_visualize',
  output: 'Orbit',
  args: _definition(source: source, kind: kind, id: id, libraries: libraries),
  surfaceRevision: revision,
);

Widget _app(
  Widget child, {
  FakeVisualSandbox? backend,
  bool allowed = true,
  FrameTokens tokens = FrameTokens.dark,
  ScrollController? scroll,
  VisualPlatform platform = VisualPlatform.windows,
  bool reducedMotion = false,
}) => ProviderScope(
  overrides: [
    visualPlatformProvider.overrideWithValue(platform),
    if (backend != null) verifiedVisualBackendsProvider.overrideWithValue({platform: backend}),
    visualExecutionAllowedProvider.overrideWithValue(allowed),
  ],
  child: MaterialApp(
    theme: ThemeData(extensions: [tokens]),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(disableAnimations: reducedMotion),
      child: child!,
    ),
    home: Scaffold(
      body: SingleChildScrollView(controller: scroll, child: child),
    ),
  ),
);

Widget _surface(ToolExecutionState call) => NativeSurface.fromTool(call, 's')!;

/// Frames until the post-frame visibility check has started what it should.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.pump();
  }
}

void main() {
  testWidgets('with custom scripts off nothing runs: title, summary, reason and selectable source', (tester) async {
    final backend = FakeVisualSandbox();
    await tester.pumpWidget(_app(_surface(_call()), backend: backend, allowed: false));
    await _settle(tester);
    expect(find.text('Orbit orbit'), findsOneWidget);
    expect(find.text('One planet circles a star.'), findsOneWidget);
    expect(find.text('Custom visual · written by the model'), findsOneWidget);
    expect(find.textContaining('custom scripts are off'), findsOneWidget);
    expect(find.textContaining(_source, findRichText: true), findsNothing);
    await tester.tap(find.text('Show source'));
    await tester.pump();
    expect(find.textContaining(_source, findRichText: true), findsOneWidget);
    expect(backend.channels, isEmpty);
  });

  testWidgets('with reduced motion a moving visual shows its first picture and waits for the reader', (tester) async {
    const moving = 'onmessage = () => requestAnimationFrame(() => {});';
    Future<FakeVisualChannel> open(String source, {bool reduced = true}) async {
      final backend = FakeVisualSandbox();
      await tester.pumpWidget(
        KeyedSubtree(
          key: UniqueKey(),
          child: _app(
            _surface(_call(source: source)),
            backend: backend,
            reducedMotion: reduced,
          ),
        ),
      );
      await _settle(tester);
      backend.channels.single.ready();
      await _settle(tester);
      return backend.channels.single;
    }

    final channel = await open(moving);
    expect(channel.start.theme['reducedMotion'], isTrue);
    expect(channel.sent, ['{"type":"pause"}']);
    expect(find.textContaining('paused'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('surface-visual-pause')));
    await _settle(tester);
    expect(channel.sent.last, '{"type":"resume"}');

    // One that honors the setting itself, one that does not move, and one for a reader without the setting.
    for (final (source, reduced) in [
      ('$moving // theme.reducedMotion', true),
      ('new Chart(c, { options: { animation: false } }); setTimeout(() => {}, 1);', true),
      (moving, false),
    ]) {
      final channel = await open(source, reduced: reduced);
      expect(channel.start.theme['reducedMotion'], reduced);
      expect(channel.sent, isEmpty, reason: source);
    }
  });

  testWidgets('turning reduced motion on pauses a visual that is running, unless the reader chose', (tester) async {
    final backend = FakeVisualSandbox();
    final child = _surface(_call(source: 'requestAnimationFrame(() => {})'));
    Future<void> show({required bool reduced}) async {
      await tester.pumpWidget(_app(child, backend: backend, reducedMotion: reduced));
      await _settle(tester);
    }

    await show(reduced: false);
    final channel = backend.channels.single..ready();
    await _settle(tester);
    await show(reduced: true);
    expect(channel.sent, contains('{"type":"pause"}'));
    expect(channel.sent.where((message) => message.contains('"reducedMotion":true')), hasLength(1));
    await tester.tap(find.byKey(const ValueKey('surface-visual-pause')));
    await _settle(tester);
    await show(reduced: false);
    await show(reduced: true);
    expect(channel.sent.where((message) => message == '{"type":"pause"}'), hasLength(1));
  });

  testWidgets('a visual that fails says so to a screen reader', (tester) async {
    final handle = tester.ensureSemantics();
    final backend = FakeVisualSandbox();
    await tester.pumpWidget(_app(_surface(_call()), backend: backend));
    await _settle(tester);
    backend.channels.single.say('not a message');
    await _settle(tester);
    expect(tester.getSemantics(find.textContaining('does not accept')).flagsCollection.isLiveRegion, isTrue);
    handle.dispose();
  });

  testWidgets('no platform has a verified backend', (tester) async {
    await tester.pumpWidget(_app(_surface(_call())));
    await _settle(tester);
    expect(find.textContaining('has not verified'), findsOneWidget);
  });

  testWidgets('a verified backend gets only the program, data and theme, and hears a theme change', (tester) async {
    final backend = FakeVisualSandbox();
    await tester.pumpWidget(_app(_surface(_call()), backend: backend));
    await _settle(tester);
    final channel = backend.channels.single;
    expect(channel.start.source, _source);
    expect(channel.start.width, greaterThan(0));
    expect(channel.start.data, {'period': 4});
    expect(channel.start.theme['dark'], isTrue);
    expect(find.text('Starting the visual…'), findsOneWidget);
    expect(find.text('fake renderer').hitTestable(), findsNothing);
    channel.ready();
    await tester.pump();
    expect(find.text('fake renderer').hitTestable(), findsOneWidget);

    await tester.pumpWidget(_app(_surface(_call()), backend: backend, tokens: FrameTokens.light));
    await tester.pumpAndSettle();
    expect(channel.sent.last, contains('"dark":false'));
    expect(backend.channels, hasLength(1));
  });

  testWidgets('a renderer that only exists once painted is painted while it starts', (tester) async {
    final backend = FakePaintedSandbox();
    await tester.pumpWidget(_app(_surface(_call()), backend: backend));
    await _settle(tester);
    expect(find.text('fake renderer').hitTestable(), findsOneWidget);
    expect(find.text('Starting the visual…'), findsOneWidget);
  });

  testWidgets('a card removed before its first frame ends leaves nothing behind', (tester) async {
    final backend = FakeVisualSandbox();
    await tester.pumpWidget(_app(_surface(_call()), backend: backend), phase: EnginePhase.build);
    await tester.pumpWidget(_app(const SizedBox(), backend: backend));
    expect(tester.takeException(), isNull);
    expect(backend.running, isEmpty);
  });

  testWidgets('a failed visual shows why and is not started again when it scrolls back', (tester) async {
    final backend = FakeVisualSandbox();
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    final column = Column(children: [_surface(_call()), const SizedBox(height: 3000)]);
    await tester.pumpWidget(_app(column, backend: backend, scroll: scroll));
    await _settle(tester);
    backend.channels.single.say('{"type":"prompt","text":"run rm"}');
    await _settle(tester);
    expect(find.textContaining('PiFrame does not accept'), findsOneWidget);
    expect(backend.running, isEmpty);
    scroll.jumpTo(2000);
    await _settle(tester);
    scroll.jumpTo(0);
    await _settle(tester);
    expect(backend.channels, hasLength(1));
  });

  Future<(FakeVisualSandbox, ScrollController)> scrolled(
    WidgetTester tester, {
    FakeVisualSandbox? backend,
    String source = 'requestAnimationFrame(draw)',
  }) async {
    final used = backend ?? FakeVisualSandbox();
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    final column = Column(
      children: [
        _surface(_call(source: source)),
        const SizedBox(height: 3000),
      ],
    );
    await tester.pumpWidget(_app(column, backend: used, scroll: scroll));
    await _settle(tester);
    used.channels.single.ready();
    await _settle(tester);
    return (used, scroll);
  }

  testWidgets('a visual off screen is paused, and goes on when it returns soon', (tester) async {
    final (backend, scroll) = await scrolled(tester);
    scroll.jumpTo(2000);
    await _settle(tester);
    expect(backend.running.single.sent, ['{"type":"pause"}']);
    await tester.pump(visualIdleTimeout ~/ 2);
    scroll.jumpTo(0);
    await _settle(tester);
    await tester.pump(visualIdleTimeout);
    expect(backend.channels, hasLength(1));
    expect(backend.running.single.sent, ['{"type":"pause"}', '{"type":"resume"}']);
    // A deleted or closed session takes its cards, and their renderers, with it.
    await tester.pumpWidget(_app(const SizedBox(), backend: backend));
    expect(backend.running, isEmpty);
  });

  testWidgets('a visual left off screen is ended, and starts again with what it kept', (tester) async {
    final (backend, scroll) = await scrolled(tester);
    expect(backend.channels.single.start.state, isNull);
    backend.channels.single.say('{"type":"state","state":{"angle":3}}');
    scroll.jumpTo(2000);
    await _settle(tester);
    await tester.pump(visualIdleTimeout);
    expect(backend.running, isEmpty);
    scroll.jumpTo(0);
    await _settle(tester);
    expect(backend.running.single.start.state, {'angle': 3});
  });

  testWidgets('a frame of a browser ends with its view, so it is not kept idle', (tester) async {
    final (backend, scroll) = await scrolled(tester, backend: FakePaintedSandbox());
    scroll.jumpTo(2000);
    await _settle(tester);
    expect(backend.running, isEmpty);
  });

  testWidgets('the reader pauses, resumes and resets a visual, and a pause outlives its renderer', (tester) async {
    final (backend, scroll) = await scrolled(tester);
    final first = backend.channels.single..say('{"type":"state","state":{"angle":3}}');
    await tester.tap(find.byTooltip('Pause the visual'));
    await _settle(tester);
    expect(first.sent, ['{"type":"pause"}']);
    expect(find.textContaining('· paused'), findsOneWidget);

    scroll.jumpTo(2000);
    await _settle(tester);
    await tester.pump(visualIdleTimeout);
    scroll.jumpTo(0);
    await _settle(tester);
    final second = backend.running.single..ready();
    await _settle(tester);
    expect(second.start.state, {'angle': 3});
    expect(second.sent, ['{"type":"pause"}']);
    await tester.tap(find.byTooltip('Resume the visual'));
    await _settle(tester);
    expect(second.sent.last, '{"type":"resume"}');

    await tester.tap(find.byTooltip('Reset the visual'));
    await _settle(tester);
    expect(second.stopped, isTrue);
    expect(backend.running.single.start.state, isNull);
    expect(find.byTooltip('Pause the visual'), findsOneWidget);
  });

  testWidgets('a visual that does not move by itself has no pause', (tester) async {
    await scrolled(tester, source: 'onmessage = () => {};');
    expect(find.byTooltip('Pause the visual'), findsNothing);
    expect(find.byTooltip('Reset the visual'), findsOneWidget);
  });

  testWidgets('a visual keeps its room before it runs, so a jump past it stays put', (tester) async {
    final backend = FakeVisualSandbox();
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    final column = Column(children: [const SizedBox(height: 3000), _surface(_call()), const SizedBox(height: 3000)]);
    await tester.pumpWidget(_app(column, backend: backend, scroll: scroll));
    await _settle(tester);
    expect(backend.channels, isEmpty);
    final before = tester.getSize(find.byType(NativeSurface)).height;
    scroll.jumpTo(3000);
    await _settle(tester);
    backend.channels.single.ready();
    await tester.pump();
    expect(tester.getSize(find.byType(NativeSurface)).height, before);
  });

  testWidgets('at most three visuals run at once', (tester) async {
    tester.view.physicalSize = const Size(1200, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final backend = FakeVisualSandbox();
    final ids = ['a', 'b', 'c', 'd'];
    Widget column(List<String> shown) => _app(
      Column(children: [for (final id in shown) _surface(_call(id: id))]),
      backend: backend,
    );
    await tester.pumpWidget(column(ids));
    await _settle(tester);
    expect(backend.running, hasLength(3));
    expect(find.textContaining('already runs 3 visuals'), findsOneWidget);
    await tester.pumpWidget(column(ids.sublist(1)));
    await _settle(tester);
    expect(backend.running, hasLength(3));
    expect(find.textContaining('already runs'), findsNothing);
  });

  testWidgets('the backend is told which libraries the visual named, and no others', (tester) async {
    final backend = FakeVisualSandbox();
    await tester.pumpWidget(_app(_surface(_call(libraries: ['chartjs', 'd3'])), backend: backend));
    await _settle(tester);
    expect(backend.channels.single.start.libraries, [VisualLibrary.chartjs, VisualLibrary.d3]);
  });

  testWidgets('on web a visual that needs Mermaid or KaTeX shows which one, and why', (tester) async {
    final backend = FakeVisualSandbox();
    final call = _call(kind: 'document', libraries: ['d3', 'mermaid', 'katex']);
    await tester.pumpWidget(_app(_surface(call), backend: backend, platform: VisualPlatform.web));
    await _settle(tester);
    expect(
      find.textContaining('Mermaid and KaTeX need a document, which the web and iPhone app cannot run'),
      findsOneWidget,
    );
    expect(backend.channels, isEmpty);
  });

  testWidgets('a new revision stops the old program and starts the new one', (tester) async {
    final backend = FakeVisualSandbox();
    await tester.pumpWidget(_app(_surface(_call()), backend: backend));
    await _settle(tester);
    final first = backend.channels.single;
    final next = NativeSurface(
      key: const ValueKey('surface_orbit-1'),
      surface: GeneratedSurface.fromTool(_call(source: 'onmessage = 2;', revision: 2))!,
      scope: (_surface(_call()) as NativeSurface).scope,
    );
    await tester.pumpWidget(_app(next, backend: backend));
    await _settle(tester);
    expect(first.stopped, isTrue);
    expect(backend.running.single.start.source, 'onmessage = 2;');
  });

  testWidgets('a backend that cannot start leaves the fallback', (tester) async {
    final backend = FakeVisualSandbox()..startError = StateError('no runtime');
    await tester.pumpWidget(_app(_surface(_call()), backend: backend));
    await _settle(tester);
    expect(find.textContaining('could not start'), findsOneWidget);
  });

  test('forbidden, malformed, oversize and unpublished visuals are never shown as visuals', () {
    expect(GeneratedSurface.fromTool(_call())?.visual?.source, _source);
    Map<String, dynamic> with_(String key, Object? value) => {
      ..._definition(),
      'visual': {..._definition()['visual'] as Map<String, dynamic>, key: value},
    };
    var deep = <String, dynamic>{};
    for (var i = 0; i < 40; i++) {
      deep = {'next': deep};
    }
    final refused = <Map<String, dynamic>>[
      {..._definition(), 'actions': <Object>[]},
      {..._definition(), 'schemaVersion': 2},
      with_('url', 'https://example.com'),
      with_('kind', 'webgl'),
      with_('source', '  '),
      with_('source', 'a\u0000b'),
      with_('source', 'a${String.fromCharCode(0xD800)}b'),
      with_('source', 'x' * (1024 * 1024 + 1)),
      with_('source', '€' * (512 * 1024)),
      with_('data', [1]),
      with_('data', deep),
      with_('data', {'rows': 'x' * (2 * 1024 * 1024)}),
    ];
    for (final (index, args) in refused.indexed) {
      // Published, so its title and summary stay; there is no program to run.
      final surface = GeneratedSurface.fromTool(_call().copyWith(args: args));
      expect((surface?.title, surface?.visual), ('Orbit orbit', null), reason: '$index');
    }
    expect(GeneratedSurface.fromTool(_call(revision: null)), isNull);
    expect(GeneratedSurface.fromTool(_call().copyWith(isError: true)), isNull);
    expect(GeneratedSurface.fromTool(_call().copyWith(isRunning: true)), isNull);
    // A native tool cannot publish a program.
    expect(
      GeneratedSurface.fromTool(
        ToolExecutionState(toolCallId: 'n', toolName: 'ui_render', output: 'x', args: _definition()),
      )?.visual,
      isNull,
    );
  });

  test('history replays a visual only with the revision the daemon recorded', () {
    List<ToolExecutionState> replay({int? revision, bool isError = false}) => parseSessionEntries([
      {
        'role': 'assistant',
        'content': [
          {
            'type': 'toolCall',
            'id': 'a',
            'name': 'ui_visualize',
            'arguments': _definition(),
            'surfaceRevision': ?revision,
          },
        ],
      },
      {'role': 'toolResult', 'toolCallId': 'a', 'content': 'Orbit', 'isError': isError},
    ]).expand((entry) => entry.toolCalls).toList();
    expect(GeneratedSurface.fromTool(replay(revision: 2).single)?.revision, 2);
    expect(GeneratedSurface.fromTool(replay().single), isNull);
    expect(GeneratedSurface.fromTool(replay(revision: 2, isError: true).single), isNull);
  });

  test('while generating there is only compact progress, and a stopped run leaves no visual', () {
    var state = const SessionState(sessionId: 'live', cwd: '/repo');
    void receive(String type, [Map<String, Object> payload = const {}]) {
      state = reduceSessionState(
        state,
        PcpCodec.decodeEvent({'type': type, 'seq': state.lastAppliedSeq + 1, 'ts': 1, 'payload': payload}),
      );
    }

    List<PlacedSurface> placed() {
      final live = TranscriptLiveState.fromSession(state);
      return placeSurfaceAnswers(
        groupTranscript(entries: state.entries, mode: StepGroupingMode.always, live: live),
        live,
      ).answers.values.expand((parts) => parts).whereType<PlacedSurface>().toList();
    }

    const call = {'toolCallId': 'a', 'toolName': 'ui_visualize'};
    receive('run.started');
    receive('toolcall.started', call);
    expect(placed().map((part) => (part.pending, part.surface)), [(true, null)]);
    receive('message.completed', {
      'message': {
        'id': 'answer',
        'role': 'assistant',
        'content': [
          {'type': 'toolCall', 'id': 'a', 'name': 'ui_visualize', 'arguments': _definition()},
        ],
      },
    });
    receive('tool.started', {...call, 'args': _definition()});
    expect(placed().map((part) => (part.pending, part.surface)), [(true, null)]);
    expect(GeneratedSurface.hidesToolRow(state.activeToolCalls['a']!), isTrue);
    receive('run.settled');
    expect(placed(), isEmpty);
  });
}
