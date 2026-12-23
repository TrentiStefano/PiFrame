// A visual that fails to run is reported to the daemon, which decides whether the run that wrote it hears of it (#329).
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame/data/surfaces/visual_failure_report.dart';
import 'package:pi_frame/data/surfaces/visual_sandbox.dart';
import 'package:pi_frame/data/surfaces/visual_sandbox_registry.dart';
import 'package:pi_frame/domain/session/session_reducer.dart';
import 'package:pi_frame/domain/session/session_state.dart';
import 'package:pi_frame/domain/session/surface_placement.dart';
import 'package:pi_frame/domain/session/transcript_grouping.dart';
import 'package:pi_frame/features/transcript/native_surface.dart';
import 'package:pi_frame_protocol/pi_frame_protocol.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import 'support/fake_visual_sandbox.dart';

const _call = ToolExecutionState(
  toolCallId: 'call-1',
  toolName: 'ui_visualize',
  output: 'Orbit',
  surfaceRevision: 2,
  args: {
    'schemaVersion': 1,
    'title': 'Orbit',
    'alternative': 'One planet circles a star.',
    'visual': {'surfaceId': 'orbit', 'kind': 'canvas', 'source': 'onmessage = () => {};', 'data': <String, dynamic>{}},
  },
);

typedef _Report = ({String sessionId, VisualFailureReport report});

Future<List<_Report>> _show(WidgetTester tester, FakeVisualSandbox backend, {bool allowed = true}) async {
  final reports = <_Report>[];
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        visualPlatformProvider.overrideWithValue(VisualPlatform.windows),
        verifiedVisualBackendsProvider.overrideWithValue({VisualPlatform.windows: backend}),
        visualExecutionAllowedProvider.overrideWithValue(allowed),
        visualFailureReporterProvider.overrideWithValue(
          (sessionId, report) => reports.add((sessionId: sessionId, report: report)),
        ),
      ],
      child: MaterialApp(
        theme: ThemeData(extensions: const [FrameTokens.dark]),
        home: Scaffold(body: SingleChildScrollView(child: NativeSurface.fromTool(_call, 's')!)),
      ),
    ),
  );
  for (var i = 0; i < 4; i++) {
    await tester.pump();
  }
  return reports;
}

void main() {
  test('a refused call or a crashed worker leaves no progress line', () {
    for (final (end, payload) in [
      ('tool.completed', {'toolCallId': 'a', 'toolName': 'ui_visualize', 'result': 'Refused', 'isError': true}),
      ('worker.crashed', {'reason': 'exit'}),
    ]) {
      var state = const SessionState(sessionId: 'live', cwd: '/repo');
      void receive(String type, [Map<String, Object> event = const {}]) {
        state = reduceSessionState(
          state,
          PcpCodec.decodeEvent({'type': type, 'seq': state.lastAppliedSeq + 1, 'ts': 1, 'payload': event}),
        );
      }

      bool pending() {
        final live = TranscriptLiveState.fromSession(state);
        return placeSurfaceAnswers(
          groupTranscript(entries: state.entries, mode: StepGroupingMode.always, live: live),
          live,
        ).answers.values.expand((parts) => parts).whereType<PlacedSurface>().any((part) => part.pending);
      }

      receive('run.started');
      receive('toolcall.started', {'toolCallId': 'a', 'toolName': 'ui_visualize'});
      expect(pending(), isTrue);
      receive('tool.started', {'toolCallId': 'a', 'toolName': 'ui_visualize', 'args': _call.args});
      receive(end, payload);
      expect(pending(), isFalse, reason: end);
    }
  });

  testWidgets('a script error is reported with the visual\'s own words and the revision it ran', (tester) async {
    final backend = FakeVisualSandbox();
    final reports = await _show(tester, backend);
    backend.channels.single.say('{"type":"error","message":"x is not defined"}');
    await tester.pump();
    expect(reports, [
      (
        sessionId: 's',
        report: const VisualFailureReport(
          surfaceId: 'orbit',
          revision: 2,
          toolCallId: 'call-1',
          reason: 'error',
          message: 'x is not defined',
        ),
      ),
    ]);
  });

  testWidgets('no ready, an exit and a message the bridge refuses are each reported', (tester) async {
    for (final (act, reason) in [
      ((FakeVisualChannel channel) {}, 'notReady'),
      ((FakeVisualChannel channel) => channel.exit(), 'exited'),
      ((FakeVisualChannel channel) => channel.say('{"type":"prompt"}'), 'badMessage'),
    ]) {
      final backend = FakeVisualSandbox();
      final reports = await _show(tester, backend);
      act(backend.channels.single);
      await tester.pump(visualReadyTimeout);
      expect(reports.map((sent) => sent.report.reason), [reason]);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('a renderer this device cannot start is not the visual\'s failure', (tester) async {
    final broken = FakeVisualSandbox()..startError = StateError('no runtime');
    expect(await _show(tester, broken), isEmpty);
    await tester.pumpWidget(const SizedBox());

    final slow = FakeVisualSandbox()..gate = Completer<void>();
    final reports = await _show(tester, slow);
    await tester.pump(visualReadyTimeout);
    expect(reports, isEmpty);
    slow.gate!.complete();
  });

  testWidgets('a visual that was stopped, or is not allowed to run, reports nothing', (tester) async {
    final backend = FakeVisualSandbox();
    final reports = await _show(tester, backend);
    await tester.pumpWidget(const SizedBox());
    expect(backend.running, isEmpty);
    expect(await _show(tester, FakeVisualSandbox(), allowed: false), isEmpty);
    expect(reports, isEmpty);
  });
}
