import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame/data/daemon/daemon_providers.dart';
import 'package:pi_frame/data/daemon/pcp_client.dart';
import 'package:pi_frame/data/language/language_settings.dart';
import 'package:pi_frame/data/language/strings_transcript.dart';
import 'package:pi_frame/domain/session/generated_surface.dart';
import 'package:pi_frame/domain/session/session_state.dart';
import 'package:pi_frame/domain/session/surface_submission.dart';
import 'package:pi_frame/features/transcript/native_surface.dart';
import 'package:pi_frame/features/transcript/native_surface_drafts.dart';
import 'package:pi_frame/features/workspace/repository_state.dart';
import 'package:pi_frame/features/workspace/workspace_pane.dart';
import 'package:pi_frame/ui/code/diff_block.dart';
import 'package:pi_frame_protocol/pi_frame_protocol.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

class _Client extends PcpClient {
  _Client() : super(port: 0, token: 'test');

  final read = <String>[];

  @override
  Stream<PcpEvent> events(String sessionId) => const Stream.empty();

  @override
  Stream<PcpSnapshot> snapshots(String sessionId) => const Stream.empty();

  @override
  void attach(String sessionId, {int? lastSeq}) {}

  @override
  Future<Map<String, dynamic>> readWorkspaceFile(String sessionId, String path, {String? folder}) async {
    read.add(path);
    if (path.contains('missing')) throw StateError('File does not exist.');
    return {'content': 'class Store {}', 'revision': 'r1', 'rootPath': '/repo'};
  }
}

final _fixtures =
    jsonDecode(File('../../packages/pcp-spec/fixtures/surfaces.json').readAsStringSync()) as Map<String, Object?>;

Map<String, Object?> _review([List<Object?>? components]) {
  final review = jsonDecode(jsonEncode(_fixtures['review'])) as Map<String, Object?>;
  if (components != null) {
    ((review['message'] as Map)['createSurface'] as Map)['components'] = components;
  }
  return review;
}

ToolExecutionState _tool(Map<String, Object?> args) =>
    ToolExecutionState(toolCallId: 'review', toolName: 'ui_render', output: 'A change review.', args: args);

void main() {
  late _Client client;
  late ProviderContainer container;

  Future<void> show(WidgetTester tester, Map<String, Object?> args, {double width = 780}) async {
    client = _Client();
    final surface = NativeSurface.fromTool(_tool(args), 'session');
    expect(surface, isNotNull);
    container = ProviderContainer(overrides: [pcpClientProvider.overrideWithValue(client)]);
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: ThemeData(extensions: [FrameTokens.dark]),
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: width,
                child: SingleChildScrollView(child: surface),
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

  test('a saved review rejects unsafe paths, diffs and ticks', () {
    expect(GeneratedSurface.fromTool(_tool(_review())), isNotNull);
    for (final rejected in (_fixtures['rejectedReviews'] as List<Object?>).cast<Map<String, Object?>>()) {
      expect(
        GeneratedSurface.fromTool(_tool(_review([rejected['component']]))),
        isNull,
        reason: rejected['reason'] as String,
      );
    }
  });

  test('ticked items are sent with a form and carried to a later revision that still lists them', () {
    Map<String, Object?> checklist(List<String> ids) => {
      'id': 'todo',
      'component': 'Checklist',
      'label': 'Follow-up work',
      'value': <String>[],
      'options': [
        for (final id in ids) {'value': id, 'label': 'Do $id'},
      ],
      'disabled': false,
    };
    final component = SurfaceComponent.parse(checklist(['docs', 'tests']));
    final draft = NativeSurfaceDraft()..update(component, ['tests']);

    final sent = composeSurfaceSubmission(
      title: 'Cache change',
      surfaceId: 'cache-change',
      revision: 1,
      toolCallId: 'review',
      components: [component],
      intent: 'Do these.',
      valueOf: draft.value,
      wording: const AppStrings(AppLanguage.defaultLanguage).surfaceSubmissionWording,
    );
    expect(sent.data['values'], {
      'todo': ['tests'],
    });
    expect(sent.message, contains('- "Follow-up work": "Do tests"'));

    Object carried(List<String> ids) =>
        NativeSurfaceDraft.carry(draft, {'todo': SurfaceComponent.parse(checklist(ids))}).value('todo', <String>[]);
    expect(carried(['tests', 'more']), ['tests']);
    expect(carried(['more']), isEmpty);
  });

  testWidgets('a file tree keeps selected files by path while folders close and open', (tester) async {
    await show(tester, _review());
    expect(find.text('Cache.test.ts'), findsOneWidget);
    await tap(tester, 'surface-tree-tree-select-src/cache/test/Cache.test.ts');
    expect(find.text('1 of 3 files selected'), findsOneWidget);

    await tap(tester, 'surface-tree-tree-folder-src');
    expect(find.text('Cache.test.ts'), findsNothing);
    expect(find.text('1 of 3 files selected'), findsOneWidget);
    await tap(tester, 'surface-tree-tree-folder-src');
    expect(
      tester
          .widget<Checkbox>(find.byKey(const ValueKey('surface-tree-tree-select-src/cache/test/Cache.test.ts')))
          .value,
      true,
    );
    expect(client.read, isEmpty);
  });

  testWidgets('diff hunks are selected and collapsed locally', (tester) async {
    await show(tester, _review());
    expect(find.byType(DiffBlock), findsNWidgets(2));
    await tap(tester, 'surface-diff-diff-hunk-1');
    expect(find.text('1 of 2 hunks selected'), findsOneWidget);
    await tap(tester, 'surface-diff-diff-toggle-1');
    expect(find.byType(DiffBlock), findsOneWidget);
    expect(find.text('1 of 2 hunks selected'), findsOneWidget);
    expect(client.read, isEmpty);
  });

  testWidgets('an indented list line in a hunk stays context', (tester) async {
    await show(tester, _review());
    expect(find.textContaining('  - not a removal', findRichText: true), findsOneWidget);
  });

  testWidgets('a large diff starts closed, shows its first lines and says what is cut', (tester) async {
    final lines = [for (var i = 0; i < 450; i++) '+line $i'].join('\n');
    final path = 'packages/${'very-long-folder-name/' * 8}generated_file.dart';
    await show(
      tester,
      _review([
        {'id': 'root', 'component': 'Diff', 'path': path, 'diff': '@@ -0,0 +1,450 @@\n$lines', 'truncated': true},
      ]),
      width: 290,
    );
    expect(find.byType(DiffBlock), findsNothing);
    expect(find.text('Pi sent only part of this diff.'), findsOneWidget);
    await tap(tester, 'surface-diff-root-toggle-0');
    expect(find.textContaining('line 199', findRichText: true), findsOneWidget);
    expect(find.textContaining('line 200', findRichText: true), findsNothing);
    expect(find.text('Showing 200 of 450 lines'), findsOneWidget);
    await tap(tester, 'surface-diff-root-more-0');
    expect(find.textContaining('line 399', findRichText: true), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ticks are local and reading a file takes an explicit action', (tester) async {
    await show(tester, _review(), width: 290);
    expect(find.text('1 of 3 done'), findsOneWidget);
    await tap(tester, 'surface-field-todo-docs');
    expect(find.text('2 of 3 done'), findsOneWidget);
    expect(client.read, isEmpty);
    expect(container.read(revealPaneProvider), isNull);

    await tap(tester, 'surface-file-open-source');
    expect(client.read, ['src/store/Store.ts']);
    expect(container.read(repositoryStateProvider('session')).selectedPath, 'src/store/Store.ts');
    expect(container.read(revealPaneProvider)?.pane, WorkspacePane.repository);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a missing file says so and leaves the Files pane alone', (tester) async {
    await show(
      tester,
      _review([
        {'id': 'root', 'component': 'FileReference', 'label': 'Gone', 'path': 'src/missing.ts'},
      ]),
    );
    await tap(tester, 'surface-file-open-root');
    expect(find.textContaining('src/missing.ts was not opened'), findsOneWidget);
    expect(container.read(repositoryStateProvider('session')).selectedPath, isNull);
    expect(container.read(revealPaneProvider), isNull);
  });
}
