import 'dart:async';
// The Windows backend (#324) against a helper that is only its protocol: the self-test gates it, and the model's
// program travels over the pipe alone.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame/data/surfaces/visual_sandbox.dart';
import 'package:pi_frame/data/surfaces/visual_sandbox_registry.dart';
import 'package:pi_frame/data/surfaces/windows_visual_providers.dart';
import 'package:pi_frame/data/surfaces/windows_visual_host.dart';
import 'package:pi_frame/data/surfaces/windows_visual_sandbox.dart';
import 'package:pi_frame/domain/session/surface_visual.dart';

import 'support/fake_surface_host.dart';

const _start = VisualStart(
  kind: VisualKind.canvas,
  source: 'onmessage = () => postMessage({type: "ready"});',
  data: {'period': 4},
  theme: {'dark': true, 'background': '#000000'},
  width: 400,
  height: 300,
  label: 'Orbit',
);

void main() {
  late FakeSurfaceHost helper;
  late Directory temp;

  setUp(() {
    helper = FakeSurfaceHost();
    temp = Directory.systemTemp.createTempSync('visual-host');
  });
  tearDown(() => temp.deleteSync(recursive: true));

  WindowsVisualHost host() => WindowsVisualHost(launch: helper.call, cache: File('${temp.path}/self-test.json'));

  test('the self-test runs once per runtime and helper build', () async {
    final first = host();
    await first.check();
    expect((first.status.state, first.status.runtime), (VisualHostState.verified, '1.0'));
    await host().check();
    expect(helper.modes, ['--identity', '--self-test', '--identity']);

    helper.answers['--identity'] = ['runtime=2.0', 'build=abc'];
    helper.answers['--self-test'] = ['runtime=2.0', 'selftest=pass'];
    await host().check();
    helper.answers['--identity'] = ['runtime=2.0', 'build=def'];
    await host().check();
    expect(helper.modes.where((mode) => mode == '--self-test'), hasLength(3));
  });

  test(
    'a probe that gets through, cannot run or says nothing leaves the backend unverified, with the reason',
    () async {
      helper.answers['--self-test'] = ['runtime=1.0', 'selftest=fail the stun probe got through'];
      final failed = host();
      await failed.check();
      expect((failed.status.state, failed.status.reason), (VisualHostState.failed, 'the stun probe got through'));

      helper.answers['--self-test'] = ['runtime=1.0'];
      final silent = host();
      await silent.check();
      expect(silent.status.state, VisualHostState.failed);

      // A pass for another runtime than the one asked about is not a pass.
      helper.answers['--self-test'] = ['runtime=0.9', 'selftest=pass'];
      final other = host();
      await other.check();
      expect(other.status.state, VisualHostState.failed);

      helper.error = const ProcessException('PiFrameSurfaceHost.exe', [], 'not found');
      final absent = host();
      await absent.check();
      expect(absent.status.state, VisualHostState.failed);
      expect(absent.status.reason, contains('not found'));
      // A failure is never cached: the next start tries again.
      expect(File('${temp.path}/self-test.json').existsSync(), isFalse);
    },
  );

  group('a running visual', () {
    late WindowsVisualSandbox backend;
    var changed = 0;

    setUp(() {
      changed = 0;
      backend = WindowsVisualSandbox(
        launch: helper.call,
        runtime: '1.0',
        parentPid: 42,
        view: (surface, label) => Text(label),
        onRuntimeChanged: () => changed++,
      );
    });

    test('gets its program over the pipe, and its start message once loaded', () async {
      final channel = await backend.start(_start);
      final process = helper.processes.single;
      expect(process.args, ['--flutter-parent', '42', '--expect-runtime', '1.0']);
      channel.send('{"type":"theme","theme":{}}');
      expect(process.sent.single, startsWith('load '));
      expect(jsonDecode(process.sent.single.substring(5)), {
        'kind': 'canvas',
        'source': _start.source,
        'title': 'Orbit',
      });

      process.say('loaded');
      final posted = process.sent.skip(1).toList();
      expect(posted.every((line) => line.startsWith('post ')), isTrue);
      expect(posted.map((line) => jsonDecode(line.substring(5))), [
        {'type': 'start', 'width': 400, 'height': 300, 'theme': _start.theme, 'data': _start.data},
        {'type': 'theme', 'theme': <String, Object>{}},
      ]);
    });

    test('passes on only the visual\'s messages, and ends when the helper says it is gone', () async {
      final channel = await backend.start(_start);
      final process = helper.processes.single;
      final received = <String>[];
      var done = false;
      channel.messages.listen(received.add, onDone: () => done = true);
      process
        ..say('runtime=1.0')
        ..say('placed=1x1')
        ..say('message ${jsonEncode('{"type":"ready"}')}')
        ..say('message not json')
        ..say('gone=unresponsive');
      await pumpEventQueue();
      expect(received, ['{"type":"ready"}', '']);
      expect((done, changed), (true, 0));
    });

    test('a runtime that changed since the self-test is reported, and stop ends the process', () async {
      final channel = await backend.start(_start);
      helper.processes.single.say('gone=runtime-changed');
      expect(changed, 1);
      await channel.stop();
      expect(helper.processes.single.closed, isTrue);
    });
  });

  test('the text of the libraries it asked for goes over the pipe with the program', () async {
    final asked = <List<VisualLibrary>>[];
    final backend = WindowsVisualSandbox(
      launch: helper.call,
      runtime: '1.0',
      parentPid: 1,
      view: (port, label) => const SizedBox(),
      onRuntimeChanged: () {},
      loadLibraries: (libraries) async {
        asked.add(libraries);
        return [for (final library in libraries) '// ${library.name}'];
      },
    );
    await backend.start(
      const VisualStart(
        kind: VisualKind.document,
        source: '<p></p>',
        data: {},
        theme: {},
        width: 1,
        height: 1,
        libraries: [VisualLibrary.katex, VisualLibrary.d3],
      ),
    );
    final load = jsonDecode(helper.processes.single.sent.single.substring(5)) as Map<String, dynamic>;
    expect(load['libraries'], ['// katex', '// d3']);
    expect(asked, [
      [VisualLibrary.katex, VisualLibrary.d3],
    ]);
  });

  test('a visual left while its libraries load starts no helper', () async {
    final libraries = Completer<List<String>>();
    final backend = WindowsVisualSandbox(
      launch: helper.call,
      runtime: '1.0',
      parentPid: 1,
      view: (port, label) => const SizedBox(),
      onRuntimeChanged: () {},
      loadLibraries: (_) => libraries.future,
    );
    late final VisualSandboxSession session;
    session = VisualSandboxSession(
      backend,
      VisualStart(
        kind: VisualKind.canvas,
        source: '',
        data: const {},
        theme: const {},
        width: 1,
        height: 1,
        abandoned: () => session.isOver,
      ),
    );
    final opening = session.open();
    session.stop();
    libraries.complete(const []);
    await opening;
    expect(helper.processes, isEmpty);
    expect(session.phase, VisualSandboxPhase.stopped);
  });

  test('it is registered on Windows only where custom scripts are allowed', () {
    final backend = WindowsVisualSandbox(
      launch: helper.call,
      runtime: '1.0',
      parentPid: 1,
      view: (port, label) => const SizedBox(),
      onRuntimeChanged: () {},
    );
    Map<VisualPlatform, VisualSandboxBackend> registered({required bool allowed}) {
      final container = ProviderContainer(
        overrides: [
          visualPlatformProvider.overrideWithValue(VisualPlatform.windows),
          visualExecutionAllowedProvider.overrideWithValue(allowed),
          windowsVisualSandboxProvider.overrideWithValue(backend),
        ],
      );
      addTearDown(container.dispose);
      return container.read(verifiedVisualBackendsProvider);
    }

    expect(registered(allowed: false), isEmpty);
    expect(registered(allowed: true), {VisualPlatform.windows: backend});
  });
}
