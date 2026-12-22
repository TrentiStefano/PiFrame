import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame/data/daemon/daemon_providers.dart';
import 'package:pi_frame/data/transcript/step_grouping_settings.dart';
import 'package:pi_frame/domain/session/transcript_grouping.dart';
import 'package:pi_frame/domain/session/generated_surface.dart';
import 'package:pi_frame/domain/session/session_state.dart';
import 'package:pi_frame/domain/session/snapshot_reducer.dart';
import 'package:pi_frame/features/transcript/transcript_view.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

class _Session extends SessionStateNotifier {
  _Session() : super('a', null);
}

const _notice = 'This version of PiFrame cannot display this view. Its saved summary is above.';

/// What the daemon sends for a definition it cannot read (PCP spec, Generated surfaces).
Map<String, dynamic> _summary(int schemaVersion) => {
  'schemaVersion': schemaVersion,
  'title': 'Queue plan',
  'alternative': 'Eight requests wait.',
  'message': {
    'createSurface': {'surfaceId': 'plan', 'components': <Object>[]},
  },
};

ToolExecutionState _tool(Map<String, dynamic> args, {int? revision, bool isRunning = false}) => ToolExecutionState(
  toolCallId: 'call',
  toolName: 'ui_render',
  args: args,
  output: 'Queue plan',
  isRunning: isRunning,
  surfaceRevision: revision,
);

void main() {
  test('a saved revision that cannot be drawn keeps its title and summary', () {
    for (final version in [1, 7]) {
      final surface = GeneratedSurface.fromTool(_tool(_summary(version), revision: 2))!;
      expect((surface.title, surface.alternative), ('Queue plan', 'Eight requests wait.'));
      expect((surface.surfaceId, surface.revision), ('plan', 2));
      expect(surface.components, isEmpty);
    }
  });

  test('only a published revision has a summary to fall back on', () {
    expect(GeneratedSurface.fromTool(_tool(_summary(7))), isNull);
    expect(GeneratedSurface.fromTool(_tool(_summary(7), revision: 1, isRunning: true)), isNull);
    expect(GeneratedSurface.fromTool(_tool({'surfaceId': 'plan', 'title': 'Queue plan'}, revision: 2)), isNull);
  });

  testWidgets('a reopened answer shows the saved summary where the view was', (tester) async {
    tester.view.physicalSize = const Size(900, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final session = _Session();
    session.state = SessionState(
      sessionId: 'a',
      cwd: '/repo',
      entries: parseSessionEntries([
        {'id': 'u', 'role': 'user', 'content': 'Ask'},
        {
          'id': 'a',
          'role': 'assistant',
          'content': [
            {'type': 'toolCall', 'id': 'call', 'name': 'ui_render', 'arguments': _summary(7), 'surfaceRevision': 1},
          ],
        },
        {'id': 'r', 'role': 'toolResult', 'toolCallId': 'call', 'content': 'Queue plan'},
        {'id': 'f', 'role': 'assistant', 'content': 'Here is the plan:\n\n[[surface:plan]]\n\nDone.'},
      ]),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          daemonEndpointProvider.overrideWith((ref) async => null),
          sessionStateFamily('a').overrideWith((ref) => session),
          stepGroupingSettingsProvider.overrideWith(
            (ref) => StepGroupingSettingsNotifier()..setMode(StepGroupingMode.full),
          ),
        ],
        child: MaterialApp(
          theme: ThemeData(extensions: const [FrameTokens.dark]),
          home: const Scaffold(body: TranscriptView(sessionId: 'a')),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Queue plan'), findsOneWidget);
    expect(find.text('Eight requests wait.'), findsOneWidget);
    expect(find.text(_notice), findsOneWidget);
    expect(find.textContaining('[[surface:'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
