import 'dart:convert';
import 'dart:io';

import 'package:pi_frame/domain/session/generated_surface.dart';

import 'package:pi_frame/features/transcript/chat_search_provider.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame/data/daemon/daemon_providers.dart';
import 'package:pi_frame/data/transcript/step_grouping_settings.dart';
import 'package:pi_frame/domain/session/session_reducer.dart';
import 'package:pi_frame/domain/session/session_state.dart';
import 'package:pi_frame/domain/session/transcript_grouping.dart';
import 'package:pi_frame_protocol/pi_frame_protocol.dart';
import 'package:pi_frame/features/transcript/transcript_view.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

class _Session extends SessionStateNotifier {
  _Session() : super('a', null);
  final prompts = <String>[];

  @override
  Future<void> sendPrompt(String text, {String? streamingBehavior}) async => prompts.add(text);
}

Widget _wrap(Widget child) => MaterialApp(
  theme: ThemeData.dark().copyWith(extensions: const [FrameTokens.dark]),
  home: Scaffold(body: child),
);

void main() {
  test('saved prototype history survives and incompatible or cyclic calls stay ordinary tools', () {
    GeneratedSurface? decode(Map<String, dynamic> args) => GeneratedSurface.fromTool(
      ToolExecutionState(toolCallId: 'id', toolName: 'ui_render', args: args, output: 'alternative'),
    );
    expect(decode({'title': 'Old', 'summary': 'Summary', 'label': 'Show', 'detail': 'Detail'})?.alternative, 'Summary');
    final fixtures =
        jsonDecode(File('../../packages/pcp-spec/fixtures/surfaces.json').readAsStringSync()) as Map<String, dynamic>;
    expect(decode(fixtures['incompatible'] as Map<String, dynamic>), isNull);
    final valid = fixtures['valid'] as Map<String, dynamic>;
    final message = valid['message'] as Map<String, dynamic>;
    final create = message['createSurface'] as Map<String, dynamic>;
    create['components'] = [
      {
        'id': 'root',
        'component': 'Column',
        'children': ['root'],
      },
    ];
    expect(decode(valid), isNull);
  });
  testWidgets('a live surface moves into its final placement and keeps its open disclosure', (tester) async {
    final fixtures =
        jsonDecode(File('../../packages/pcp-spec/fixtures/surfaces.json').readAsStringSync()) as Map<String, dynamic>;
    final args = fixtures['valid'] as Map<String, dynamic>;
    const call = {'toolCallId': 'view', 'toolName': 'ui_render'};
    var state = const SessionState(sessionId: 'a', cwd: '/repo');
    final session = _Session()..state = state;
    void receive(String type, [Map<String, dynamic> payload = const {}]) {
      state = reduceSessionState(
        state,
        PcpCodec.decodeEvent({'type': type, 'ts': 1000, 'seq': state.lastAppliedSeq + 1, 'payload': payload}),
      );
      session.state = state;
    }

    final container = ProviderContainer(
      overrides: [
        daemonEndpointProvider.overrideWith((ref) async => null),
        sessionStateFamily('a').overrideWith((ref) => session),
        stepGroupingSettingsProvider.overrideWith(
          (ref) => StepGroupingSettingsNotifier()..setMode(StepGroupingMode.full),
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: _wrap(const TranscriptView(sessionId: 'a')),
      ),
    );
    receive('run.started');
    receive('toolcall.started', call);
    final rawArgs = jsonEncode(args);
    final nextComponent = rawArgs.indexOf(',{"id":"hit"');
    receive('toolcall.argsDelta', {'toolCallId': 'view', 'delta': rawArgs.substring(0, nextComponent)});
    await tester.pump();
    expect(find.text('Preparing visualization…'), findsOneWidget);
    expect(find.text('A cache serves repeated reads.'), findsOneWidget);
    expect(find.text('Show cache hit'), findsNothing);

    receive('message.completed', {
      'message': {
        'role': 'assistant',
        'content': [
          {'type': 'toolCall', 'id': 'view', 'name': 'ui_render', 'arguments': args},
        ],
      },
    });
    receive('tool.started', {...call, 'args': args});
    await tester.pump();
    expect(find.text('Request path'), findsOneWidget);
    await tester.tap(find.text('Show cache hit'));
    await tester.pump();

    receive('tool.completed', {
      ...call,
      'result': {
        'content': [
          {'type': 'text', 'text': args['alternative']},
        ],
      },
      'isError': false,
    });
    receive('tool.completed', {
      ...call,
      'result': {
        'content': [
          {'type': 'text', 'text': args['alternative']},
        ],
      },
      'isError': false,
    });
    final surfaceId = ((args['message'] as Map<String, dynamic>)['createSurface'] as Map<String, dynamic>)['surfaceId'];
    final answer =
        'Before the surface.\n\n[[surface:$surfaceId]]\n\nAfter the surface.\n\n[[surface:$surfaceId]]\n\n[[surface:missing]]';
    receive('message.started', {'messageId': 'answer', 'role': 'assistant'});
    receive('text.delta', {'contentIndex': 0, 'delta': answer});
    await tester.pump();
    expect(find.textContaining('[[surface:'), findsNothing);
    expect(find.text('The database receives no query.'), findsOneWidget);

    receive('message.completed', {
      'message': {
        'id': 'answer',
        'role': 'assistant',
        'content': [
          {'type': 'text', 'text': answer},
        ],
      },
    });
    await tester.pump();
    receive('run.settled');
    await tester.pumpAndSettle();
    expect(find.text('Request path'), findsOneWidget);
    expect(find.text('The database receives no query.'), findsOneWidget);
    expect(find.textContaining('[[surface:'), findsNothing);
    final titleY = tester.getTopLeft(find.text('Request path')).dy;
    expect(tester.getTopLeft(find.text('Before the surface.', findRichText: true)).dy, lessThan(titleY));
    expect(tester.getTopLeft(find.text('After the surface.', findRichText: true)).dy, greaterThan(titleY));
    // An unfinished call in a later prompt can reuse the provider's call ID.
    receive('message.completed', {
      'message': {'id': 'cancel-prompt', 'role': 'user', 'content': 'One more view.'},
    });
    receive('run.started');
    receive('toolcall.started', call);
    receive('toolcall.argsDelta', {'toolCallId': 'view', 'delta': rawArgs.substring(0, nextComponent)});
    await tester.pump();
    expect(find.text('Preparing visualization…'), findsOneWidget);
    receive('run.settled');
    await tester.pumpAndSettle();
    expect(find.text('Preparing visualization…'), findsNothing);
    expect(find.text('Request path'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final mode in [StepGroupingMode.off, StepGroupingMode.full]) {
    testWidgets('a successful ui_render reveals details locally in $mode', (tester) async {
      final fixtures =
          jsonDecode(File('../../packages/pcp-spec/fixtures/surfaces.json').readAsStringSync()) as Map<String, dynamic>;
      final args = fixtures['valid'] as Map<String, dynamic>;

      const call = {'toolCallId': 'view', 'toolName': 'ui_render'};
      var state = const SessionState(sessionId: 'a', cwd: '/repo');
      void receive(String type, [Map<String, dynamic> payload = const {}]) {
        state = reduceSessionState(
          state,
          PcpCodec.decodeEvent({'type': type, 'ts': 1000, 'seq': state.lastAppliedSeq + 1, 'payload': payload}),
        );
      }

      receive('run.started');
      receive('message.completed', {
        'message': {
          'role': 'assistant',
          'content': [
            {'type': 'toolCall', 'id': 'view', 'name': 'ui_render', 'arguments': args},
          ],
        },
      });
      receive('tool.started', {...call, 'args': args});
      receive('tool.completed', {
        ...call,
        'result': {
          'content': [
            {'type': 'text', 'text': args['alternative']},
          ],
        },
        'isError': false,
      });
      receive('run.settled');
      final session = _Session()..state = state;
      final container = ProviderContainer(
        overrides: [
          daemonEndpointProvider.overrideWith((ref) async => null),
          sessionStateFamily('a').overrideWith((ref) => session),
          stepGroupingSettingsProvider.overrideWith((ref) => StepGroupingSettingsNotifier()..setMode(mode)),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: _wrap(const TranscriptView(sessionId: 'a')),
        ),
      );
      await tester.pump();
      expect(find.text('Request path'), findsOneWidget);
      expect(find.text('A cache serves repeated reads.'), findsOneWidget);
      expect(find.text('The database receives no query.'), findsNothing);
      await tester.tap(find.text('Show cache hit'));
      await tester.pump();
      expect(find.text('The database receives no query.'), findsOneWidget);
      await tester.tap(find.text('Show cache hit'));
      await tester.pump();
      expect(find.text('The database receives no query.'), findsNothing);
      container.read(chatSearchProvider.notifier).open('a', query: 'bypass storage');
      await tester.pumpAndSettle();
      expect(container.read(chatSearchProvider).matches, hasLength(1));
      expect(session.prompts, isEmpty);
      expect(container.read(sessionStateFamily('a')), same(state));
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
