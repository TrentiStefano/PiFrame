// Opening, revising and leaving custom visuals (#328): what history gives back, what is fetched on its own, and that
// nothing of an earlier revision keeps running.
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame/data/daemon/daemon_providers.dart';
import 'package:pi_frame/data/daemon/pcp_client.dart';
import 'package:pi_frame/data/surfaces/surface_device_settings.dart';
import 'package:pi_frame/data/surfaces/visual_sandbox_registry.dart';
import 'package:pi_frame/domain/session/generated_surface.dart';
import 'package:pi_frame/domain/session/session_state.dart';
import 'package:pi_frame/features/transcript/expanded_surface.dart';
import 'package:pi_frame/features/transcript/expanded_surface_view.dart';
import 'package:pi_frame/features/transcript/native_surface.dart';
import 'package:pi_frame_protocol/pi_frame_protocol.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import 'support/fake_visual_sandbox.dart';

Map<String, dynamic> _definition(int revision, {Map<String, dynamic> change = const {}}) => {
  'schemaVersion': 1,
  'title': 'Orbit',
  'alternative': 'One planet circles a star.',
  'visual': {
    'surfaceId': 'orbit',
    'kind': 'canvas',
    'source': 'onmessage = () => $revision;',
    'data': {'period': revision},
    ...change,
  },
};

/// What a snapshot holds for a visual too large to send with it.
const _deferred = <String, dynamic>{
  'schemaVersion': 1,
  'title': 'Orbit',
  'alternative': 'One planet circles a star.',
  'deferred': true,
  'visual': {'surfaceId': 'orbit'},
};

ToolExecutionState _call(int revision, {Map<String, dynamic>? args, String tool = 'ui_visualize'}) =>
    ToolExecutionState(
      toolCallId: 'call-$revision',
      toolName: tool,
      output: 'Orbit',
      args: args ?? _definition(revision),
      surfaceRevision: revision,
    );

/// A daemon that holds three revisions and refuses every command but reading them.
class _Daemon extends PcpClient {
  _Daemon() : super(port: 0, token: 'test');

  final fetched = <String>[];
  final commands = <String>[];
  var missing = false;
  Completer<void>? gate;

  @override
  Future<Map<String, dynamic>> sendCommand(PcpCommand command) async {
    commands.add(command.type);
    final payload = command.payload;
    if (command.type == 'session.listSurfaces') {
      return {
        'data': {
          'surfaces': [
            {
              'surfaceId': 'orbit',
              'title': 'Orbit',
              'revisions': [
                for (var i = 1; i <= 3; i++) {'revision': i, 'entryId': 'e$i', 'toolCallId': 'call-$i'},
              ],
            },
          ],
          'truncated': false,
        },
      };
    }
    fetched.add(payload['toolCallId'] as String);
    await gate?.future;
    if (missing) throw StateError('gone');
    final revision = payload['revision'] as int;
    return {
      'data': {'toolName': 'ui_visualize', 'definition': _definition(revision)},
    };
  }
}

class _Session extends SessionStateNotifier {
  _Session() : super('s', null) {
    state = SessionState(sessionId: 's', cwd: '/repo');
  }
}

Widget _app(Widget child, {required _Daemon daemon, FakeVisualSandbox? backend, bool allowed = true}) => ProviderScope(
  overrides: [
    visualPlatformProvider.overrideWithValue(VisualPlatform.windows),
    verifiedVisualBackendsProvider.overrideWithValue({VisualPlatform.windows: ?backend}),
    visualExecutionAllowedProvider.overrideWithValue(allowed),
    pcpClientProvider.overrideWithValue(daemon),
    sessionStateFamily('s').overrideWith((ref) => _Session()),
  ],
  child: MaterialApp(
    theme: ThemeData(extensions: const [FrameTokens.dark]),
    home: Scaffold(body: child),
  ),
);

Widget _card(ToolExecutionState call) => SingleChildScrollView(child: NativeSurface.fromTool(call, 's')!);

/// The expanded view as the shell hosts it, on the latest revision.
Widget _viewer() => Consumer(
  builder: (context, ref, _) {
    final expanded = ref.watch(expandedSurfaceProvider);
    if (expanded == null) {
      return TextButton(
        onPressed: () => openExpandedSurface(ref, 's', GeneratedSurface.fromTool(_call(3))!),
        child: const Text('open'),
      );
    }
    return ExpandedSurfaceView(expanded: expanded);
  },
);

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

final _previous = find.byKey(const ValueKey('surface-revision-previous'));
final _next = find.byKey(const ValueKey('surface-revision-next'));

void main() {
  test('a revision made by edits is the visual its result holds, and the running edit shows no source', () {
    final edited = _call(2, tool: 'ui_update');
    expect(GeneratedSurface.fromTool(edited)?.visual?.source, 'onmessage = () => 2;');
    final running = ToolExecutionState(
      toolCallId: 'u',
      toolName: 'ui_update',
      args: const {
        'surfaceId': 'orbit',
        'baseRevision': 1,
        'edits': [
          {'oldText': 'a', 'newText': 'b'},
        ],
      },
      isRunning: true,
    );
    expect(GeneratedSurface.fromTool(running), isNull);
    expect(GeneratedSurface.hidesToolRow(running), isTrue);
  });

  testWidgets('a visual left out of history is fetched once when shown, then runs', (tester) async {
    final daemon = _Daemon();
    final backend = FakeVisualSandbox();
    await tester.pumpWidget(
      _app(
        _card(_call(2, args: _deferred)),
        daemon: daemon,
        backend: backend,
      ),
    );
    await _settle(tester);
    expect(daemon.fetched, ['call-2']);
    expect(backend.running.single.start.source, 'onmessage = () => 2;');
    expect(find.text('Orbit'), findsOneWidget);
    // Reading is all that opening history does.
    expect(daemon.commands, ['session.getSurface']);
  });

  testWidgets('a visual that cannot be fetched keeps its summary and offers to try again', (tester) async {
    final daemon = _Daemon()..missing = true;
    final backend = FakeVisualSandbox();
    await tester.pumpWidget(
      _app(
        _card(_call(2, args: _deferred)),
        daemon: daemon,
        backend: backend,
      ),
    );
    await _settle(tester);
    expect(find.text('One planet circles a star.'), findsOneWidget);
    expect(find.text('This visual could not be loaded.'), findsOneWidget);
    expect(backend.channels, isEmpty);
    daemon.missing = false;
    await tester.tap(find.text('Try again'));
    await _settle(tester);
    expect(backend.running, hasLength(1));
  });

  for (final (name, args) in [
    ('kind', _definition(1, change: {'kind': 'webgl'})),
    (
      'library',
      _definition(
        1,
        change: {
          'libraries': ['lodash'],
        },
      ),
    ),
    (
      'schema version',
      <String, dynamic>{
        'schemaVersion': 2,
        'title': 'Orbit',
        'alternative': 'One planet circles a star.',
        'visual': {'surfaceId': 'orbit', 'source': 'onmessage = () => 1;'},
      },
    ),
  ]) {
    testWidgets('a visual with an unsupported $name shows its title, summary and source', (tester) async {
      final backend = FakeVisualSandbox();
      await tester.pumpWidget(
        _app(
          _card(_call(1, args: args)),
          daemon: _Daemon(),
          backend: backend,
        ),
      );
      await _settle(tester);
      expect(find.text('Orbit'), findsOneWidget);
      expect(find.text('One planet circles a star.'), findsOneWidget);
      expect(find.textContaining('cannot display this view'), findsOneWidget);
      await tester.tap(find.text('Show source'));
      await tester.pump();
      expect(find.textContaining('onmessage = () => 1;', findRichText: true), findsOneWidget);
      expect(backend.channels, isEmpty);
    });
  }

  testWidgets('switching revisions quickly leaves only the shown one running', (tester) async {
    final daemon = _Daemon();
    final backend = FakeVisualSandbox();
    await tester.pumpWidget(_app(_viewer(), daemon: daemon, backend: backend));
    await tester.tap(find.text('open'));
    await _settle(tester);
    // Every start is now held back, so each choice leaves a renderer still starting.
    backend.gate = Completer();
    for (final button in [_previous, _previous, _next, _previous]) {
      await tester.tap(button);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 50));
    }
    backend.gate!.complete();
    await _settle(tester);
    expect(backend.running.single.start.source, 'onmessage = () => 1;');
    await tester.pumpWidget(const SizedBox());
    expect(backend.running, isEmpty);
    expect(daemon.commands.toSet(), {'session.listSurfaces', 'session.getSurface'});
  });

  testWidgets('switching revisions starts nothing where scripts are off, and keeps to the limit', (tester) async {
    for (final allowed in [false, true]) {
      final backend = FakeVisualSandbox();
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(_app(_viewer(), daemon: _Daemon(), backend: backend, allowed: allowed));
      final container = ProviderScope.containerOf(tester.element(find.byType(Consumer).first));
      // Every place is taken by others.
      if (allowed) {
        final limit = container.read(surfaceDeviceSettingsProvider).maxActiveRenderers;
        for (var i = 0; i < limit; i++) {
          container.read(visualRendererPoolProvider).acquire(i, limit);
        }
      }
      await tester.tap(find.text('open'));
      await _settle(tester);
      await tester.tap(_previous);
      await _settle(tester);
      await tester.tap(_previous);
      await _settle(tester);
      expect(backend.channels, isEmpty, reason: 'allowed: $allowed');
      expect(find.textContaining(allowed ? 'already runs' : 'custom scripts are off'), findsOneWidget);
      container.read(expandedSurfaceProvider.notifier).state = null;
      await tester.pump();
    }
  });
}
