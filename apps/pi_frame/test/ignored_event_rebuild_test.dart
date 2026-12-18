// An event that changes nothing on screen rebuilds nothing (#300). Pi streams
// a tool call's arguments as thousands of toolcall.argsDelta events per reply;
// each one used to hand the session a new state, so the whole transcript
// rebuilt for every streamed character of a file edit.
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame/app/app_shell.dart';
import 'package:pi_frame/data/daemon/daemon_providers.dart';
import 'package:pi_frame/data/daemon/pcp_client.dart';
import 'package:pi_frame/data/theme/theme_providers.dart';
import 'package:pi_frame/domain/session/agent_status.dart';
import 'package:pi_frame/domain/session/session_reducer.dart';
import 'package:pi_frame/domain/session/session_state.dart';
import 'package:pi_frame/features/transcript/transcript_view.dart';
import 'package:pi_frame_protocol/pi_frame_protocol.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

const _sid = 'sess_ignored_events';

ToolCallArgsDeltaEvent _argsDelta(int seq, String delta) => ToolCallArgsDeltaEvent(
  protocol: 1,
  id: 'evt_$seq',
  ts: 2000 + seq,
  sessionId: _sid,
  seq: seq,
  payload: {'contentIndex': 0, 'toolCallId': 'call_write', 'delta': delta},
);

void main() {
  tearDown(() => debugOnRebuildDirtyWidget = null);

  test('an argument delta leaves the session state as it is', () {
    const state = SessionState(sessionId: _sid, cwd: '/repo', lastAppliedSeq: 4, agentStatus: AgentStatus.working);
    expect(identical(reduceSessionState(state, _argsDelta(5, '{"path"')), state), isTrue);
  });

  testWidgets('streamed tool arguments do not rebuild the transcript', (tester) async {
    tester.view.physicalSize = const Size(1920, 1032);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final json = File('assets/themes/piframe-dark.json').readAsStringSync();
    final repo = ThemeRepository()
      ..registerThemeJson(json)
      ..setActiveTheme('piframe-dark');
    final notifier = SessionStateNotifier(_sid, null)
      ..state = const SessionState(
        sessionId: _sid,
        sessionName: 'Ignored events',
        cwd: '/repo',
        agentStatus: AgentStatus.working,
        lastAppliedSeq: 1,
        entries: [
          SessionEntry(id: 'u1', role: 'user', text: 'Write the notes', timestamp: 1000),
          SessionEntry(id: 'a1', role: 'assistant', text: 'Writing **notes.md** now.', timestamp: 1001),
        ],
      );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          themeRepositoryProvider.overrideWithValue(repo),
          daemonEndpointProvider.overrideWith((ref) async => null),
          connectionStateProvider.overrideWith((ref) => Stream.value(DaemonConnectionState.connected)),
          activeSessionIdProvider.overrideWith((ref) => _sid),
          sessionStateFamily(_sid).overrideWith((ref) => notifier),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: repo.activeTheme.toThemeData(),
          home: const AppShell(),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(TranscriptView), findsOneWidget);

    var transcriptBuilds = 0;
    debugOnRebuildDirtyWidget = (element, _) {
      if (element.widget is TranscriptView) transcriptBuilds++;
    };

    // The arguments of a file write, streamed a few characters at a time.
    for (var seq = 2; seq < 42; seq++) {
      notifier.state = reduceSessionState(notifier.state, _argsDelta(seq, 'line $seq '));
      await tester.pump(const Duration(milliseconds: 16));
    }

    expect(transcriptBuilds, 0, reason: 'nothing on screen changed, so the transcript keeps its rows');

    debugOnRebuildDirtyWidget = null;
    await tester.pumpWidget(const SizedBox());
  });
}
