import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame/data/daemon/daemon_providers.dart';
import 'package:pi_frame/data/transcript/step_grouping_settings.dart';
import 'package:pi_frame/domain/session/session_reducer.dart';
import 'package:pi_frame/domain/session/session_state.dart';
import 'package:pi_frame/domain/session/snapshot_reducer.dart';
import 'package:pi_frame/domain/session/surface_placement.dart';
import 'package:pi_frame/domain/session/transcript_grouping.dart';
import 'package:pi_frame/features/transcript/transcript_view.dart';
import 'package:pi_frame_protocol/pi_frame_protocol.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

class _Session extends SessionStateNotifier {
  _Session() : super('a', null);
}

const _newer = 'Newer version later in this chat';

Map<String, dynamic> _plan({String text = 'Eight requests wait.', String owner = 'Ada', int max = 20}) => {
  'schemaVersion': 1,
  'title': 'Queue plan',
  'alternative': text,
  'message': {
    'version': '1.0',
    'createSurface': {
      'surfaceId': 'plan',
      'catalogId': 'piframe:1',
      'components': [
        {
          'id': 'root',
          'component': 'Column',
          'children': ['intro', 'owner', 'limit'],
        },
        {'id': 'intro', 'component': 'Text', 'text': text},
        {
          'id': 'owner',
          'component': 'TextField',
          'label': 'Owner',
          'value': owner,
          'required': true,
          'maxLength': 40,
          'disabled': false,
        },
        {
          'id': 'limit',
          'component': 'Slider',
          'label': 'Queue limit',
          'min': 1,
          'max': max,
          'value': 4,
          'disabled': false,
        },
      ],
    },
  },
};

/// Drives the reducer the way the daemon's events do.
class _Chat {
  var state = const SessionState(sessionId: 'a', cwd: '/repo');
  final session = _Session();
  var _calls = 0;

  void receive(String type, [Map<String, dynamic> payload = const {}]) {
    state = reduceSessionState(
      state,
      PcpCodec.decodeEvent({'type': type, 'ts': 1000, 'seq': state.lastAppliedSeq + 1, 'payload': payload}),
    );
    session.state = state;
  }

  void ask(String prompt) {
    receive('run.started');
    receive('message.completed', {
      'message': {'id': prompt, 'role': 'user', 'content': prompt},
    });
  }

  /// One surface call. A null revision is a failed one.
  void call(String name, Map<String, dynamic> args, {int? revision, Map<String, dynamic>? definition}) {
    final id = 'call-${_calls++}';
    receive('message.completed', {
      'message': {
        'id': 'assistant-$id',
        'role': 'assistant',
        'content': [
          {'type': 'toolCall', 'id': id, 'name': name, 'arguments': args},
        ],
      },
    });
    receive('tool.started', {'toolCallId': id, 'toolName': name, 'args': args});
    receive('tool.completed', {
      'toolCallId': id,
      'toolName': name,
      'isError': revision == null,
      'result': {
        'content': [
          {'type': 'text', 'text': 'Queue plan'},
        ],
        if (revision != null) 'details': {'revision': revision, 'definition': definition ?? args},
      },
    });
  }

  List<PlacedSurface> get surfaces {
    final live = TranscriptLiveState.fromSession(state);
    final blocks = TranscriptGrouper().group(entries: state.entries, mode: StepGroupingMode.full, live: live);
    return [for (final parts in placeSurfaceAnswers(blocks, live).answers.values) ...parts.whereType<PlacedSurface>()];
  }
}

const _patch = {'surfaceId': 'plan', 'baseRevision': 1, 'data': <Object>[]};

void main() {
  test('each answer names the revision and tool call it was made with', () {
    final chat = _Chat()..ask('Plan');
    chat.call('ui_render', _plan(), revision: 1);
    chat.receive('run.settled');
    chat.ask('Add workers');
    chat.call('ui_update', _patch, revision: 2, definition: _plan(text: 'Two workers.'));
    chat.call('ui_update', _patch);
    chat.receive('run.settled');

    List<Object?> named(List<PlacedSurface> surfaces) => [
      for (final placed in surfaces)
        (placed.surface!.surfaceId, placed.surface!.revision, placed.surface!.toolCallId, placed.superseded),
    ];
    final expected = [('plan', 1, 'call-0', true), ('plan', 2, 'call-1', false)];
    expect(named(chat.surfaces), expected);

    // A reopened session reads the definitions the daemon restored into the calls.
    final entries = parseSessionEntries([
      for (final (index, revision) in [_plan(), _plan(text: 'Two workers.')].indexed) ...[
        {'id': 'u$index', 'role': 'user', 'content': 'Ask $index'},
        {
          'id': 'a$index',
          'role': 'assistant',
          'content': [
            {
              'type': 'toolCall',
              'id': 'call-$index',
              'name': index == 0 ? 'ui_render' : 'ui_update',
              'arguments': revision,
              'surfaceRevision': index + 1,
            },
          ],
        },
        {'id': 'r$index', 'role': 'toolResult', 'toolCallId': 'call-$index', 'content': 'Queue plan'},
      ],
    ]);
    chat.state = SessionState(sessionId: 'a', cwd: '/repo', entries: entries);
    expect(named(chat.surfaces), expected);
  });

  Future<_Chat> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(900, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final chat = _Chat();
    final container = ProviderContainer(
      overrides: [
        daemonEndpointProvider.overrideWith((ref) async => null),
        sessionStateFamily('a').overrideWith((ref) => chat.session),
        stepGroupingSettingsProvider.overrideWith(
          (ref) => StepGroupingSettingsNotifier()..setMode(StepGroupingMode.full),
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: ThemeData.dark().copyWith(extensions: const [FrameTokens.dark]),
          home: const Scaffold(body: TranscriptView(sessionId: 'a')),
        ),
      ),
    );
    return chat;
  }

  String owner(WidgetTester tester, Finder field) =>
      tester.widget<EditableText>(find.descendant(of: field, matching: find.byType(EditableText))).controller.text;
  double limit(WidgetTester tester, int index) => tester.widget<Slider>(find.byType(Slider).at(index)).value;

  testWidgets('a later revision keeps compatible edits and marks the earlier answer', (tester) async {
    final semantics = tester.ensureSemantics();
    final chat = await open(tester);
    chat.ask('Plan');
    chat.call('ui_render', _plan(), revision: 1);
    chat.receive('run.settled');
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), 'Grace');
    tester.widget<Slider>(find.byType(Slider)).onChanged!(15);
    await tester.pumpAndSettle();
    expect(find.text(_newer), findsNothing);

    chat.ask('Add workers');
    chat.call(
      'ui_update',
      _patch,
      revision: 2,
      definition: _plan(text: 'Two workers.', owner: 'Lin', max: 10),
    );
    chat.receive('run.settled');
    await tester.pumpAndSettle();
    final fields = find.byType(TextFormField);
    expect(fields, findsNWidgets(2));
    expect(find.text('Eight requests wait.'), findsWidgets);
    expect(find.text('Two workers.'), findsWidgets);
    expect([owner(tester, fields.first), owner(tester, fields.last)], ['Grace', 'Grace']);
    // 15 no longer fits, so the new revision starts from its own value.
    expect([limit(tester, 0), limit(tester, 1)], [15, 4]);
    expect(find.text(_newer), findsOneWidget);
    expect(find.bySemanticsLabel(_newer), findsOneWidget);
    expect(tester.getTopLeft(find.text(_newer)).dy, lessThan(tester.getTopLeft(find.text('Two workers.').last).dy));

    chat.ask('Break it');
    chat.call('ui_update', _patch);
    chat.receive('run.settled');
    await tester.pumpAndSettle();
    expect(find.byType(TextFormField), findsNWidgets(2));
    expect(find.text(_newer), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('an update during a run changes the answer in place', (tester) async {
    final chat = await open(tester);
    chat.ask('Watch the queue');
    chat.call('ui_render', _plan(), revision: 1);
    await tester.pump();
    await tester.enterText(find.byType(TextFormField), 'Grace');
    chat.call(
      'ui_update',
      _patch,
      revision: 2,
      definition: _plan(text: 'Two workers.', owner: 'Lin'),
    );
    await tester.pump();
    chat.receive('run.settled');
    await tester.pumpAndSettle();
    expect(find.byType(TextFormField), findsOneWidget);
    expect(find.text('Eight requests wait.'), findsNothing);
    expect(find.text('Two workers.'), findsWidgets);
    expect(owner(tester, find.byType(TextFormField)), 'Grace');
    expect(find.text(_newer), findsNothing);
  });
}
