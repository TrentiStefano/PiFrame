import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import 'package:pi_frame/data/daemon/daemon_providers.dart';
import 'package:pi_frame/data/daemon/pcp_client.dart';
import 'package:pi_frame/domain/session/session_state.dart';
import 'package:pi_frame/features/workspace/repository_workspace.dart';

// #179 (part of #176): Git Changes and the repository pane show one folder per session, the session folder or
// another worktree of its repository, picked beside the path row.

/// A repository at /repo with the worktree /repo-side on branch side, and a worktree whose folder is gone.
class _WorktreeClient extends PcpClient {
  _WorktreeClient({this.withWorktrees = true}) : super(port: 1, token: 'test');

  final bool withWorktrees;

  /// The `folder` of each call, by command, in order.
  final calls = <String, List<String?>>{};
  void _record(String command, String? folder) => (calls[command] ??= []).add(folder);

  @override
  Future<List<WorkspaceFolderInfo>> listWorktrees(String sessionId) async => [
    const WorkspaceFolderInfo(path: '/repo', branch: 'main', isSessionFolder: true),
    if (withWorktrees) ...const [
      WorkspaceFolderInfo(path: '/repo-side', branch: 'side'),
      WorkspaceFolderInfo(path: r'\\server\share\very-long-folder\project\feature-worktree', branch: 'feature'),
      WorkspaceFolderInfo(path: '/one/target', branch: 'a'),
      WorkspaceFolderInfo(path: '/two/target', branch: 'b'),
      WorkspaceFolderInfo(path: '/repo-gone', branch: 'gone', state: WorktreeState.missing),
    ],
  ];

  @override
  Future<Map<String, dynamic>> refreshWorkspace(String sessionId, {String? folder}) async {
    _record('refresh', folder);
    final side = folder == '/repo-side';
    return {
      'data': {
        'isRepository': true,
        'rootPath': folder ?? '/repo',
        'branch': side ? 'side' : 'main',
        'files': [
          {'path': side ? 'side.txt' : 'main.txt', 'status': 'modified', 'staged': false, 'unstaged': true},
        ],
        'totalAdditions': 1,
        'totalDeletions': 0,
      },
    };
  }

  @override
  Future<Map<String, dynamic>> listWorkspaceFiles(String sessionId, {String? folder}) async {
    _record('listFiles', folder);
    return {
      'data': {
        'rootPath': folder ?? '/repo',
        'files': [
          {'path': folder == '/repo-side' ? 'side_only.dart' : 'main_only.dart', 'sizeBytes': 10},
        ],
        'truncated': false,
      },
    };
  }

  @override
  Future<Map<String, dynamic>> readWorkspaceFile(String sessionId, String path, {String? folder}) async => {
    'data': {'rootPath': folder ?? '/repo', 'path': path, 'content': 'text', 'revision': 'r1', 'sizeBytes': 4},
  };

  @override
  Future<Map<String, dynamic>> workspaceGitAction(
    String sessionId,
    Map<String, dynamic> payload, {
    String? folder,
  }) async {
    _record('gitAction', folder);
    return {
      'data': {'status': <String, dynamic>{}},
    };
  }

  @override
  Future<WorkspaceListBranchesResult> listBranches(String sessionId, {String? folder}) async {
    _record('listBranches', folder);
    return const WorkspaceListBranchesResult(branches: [], headShortSha: 'a1b2c3d');
  }
}

void main() {
  Future<ProviderContainer> pumpPanes(
    WidgetTester tester,
    _WorktreeClient client, {
    SessionState session = const SessionState(sessionId: 'session-a', cwd: '/repo'),
  }) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          pcpClientProvider.overrideWithValue(client),
          sessionStateFamily('session-a')
              .overrideWith((ref) => SessionStateNotifier('session-a', null)..state = session),
        ],
        child: MaterialApp(
          theme: ThemeData.light().copyWith(extensions: const [FrameTokens.light]),
          home: const MediaQuery(
            data: MediaQueryData(size: Size(1400, 900), disableAnimations: true),
            child: Scaffold(
              body: Row(
                children: [
                  Expanded(child: RepositoryPane(sessionId: 'session-a')),
                  Expanded(child: GitChangesPane(sessionId: 'session-a')),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return ProviderScope.containerOf(tester.element(find.byType(GitChangesPane)));
  }

  Finder picker(String pane) => find.descendant(
    of: find.byKey(ValueKey('$pane-folder-bar')),
    matching: find.byKey(const ValueKey('workspace-folder-picker')),
  );

  Future<void> showSide(WidgetTester tester) async {
    await tester.tap(picker('git'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('workspace-folder-repo-side')).last);
    await tester.pumpAndSettle();
  }

  testWidgets('without other worktrees the path rows have no picker', (tester) async {
    await pumpPanes(tester, _WorktreeClient(withWorktrees: false));
    expect(find.byKey(const ValueKey('workspace-folder-picker')), findsNothing);
    expect(find.byKey(const ValueKey('workspace-folder-worktree-tag')), findsNothing);
  });

  testWidgets('the picker lists the worktrees and a folder that is gone cannot be chosen', (tester) async {
    await pumpPanes(tester, _WorktreeClient());
    expect(picker('git'), findsOneWidget);
    expect(picker('repository'), findsOneWidget);

    await tester.tap(picker('git'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('workspace-folder-session')), findsOneWidget);
    expect(find.byKey(const ValueKey('workspace-folder-repo-side')), findsOneWidget);
    expect(find.text('feature-worktree'), findsOneWidget);
    expect(find.text('one/target'), findsOneWidget);
    expect(find.text('two/target'), findsOneWidget);
    expect(find.byTooltip(r'\\server\share\very-long-folder\project\feature-worktree'), findsOneWidget);
    final gone = find.byKey(const ValueKey('workspace-folder-repo-gone'));
    final ink = find.descendant(of: gone, matching: find.byType(InkWell));
    expect(tester.widget<InkWell>(ink).onTap, isNull);
    await tester.tap(gone);
    await tester.pumpAndSettle();
    expect(gone, findsOneWidget);
  });

  testWidgets('choosing a worktree switches both panes, and their calls carry the folder', (tester) async {
    final client = _WorktreeClient();
    await pumpPanes(tester, client);
    expect(find.text('main.txt'), findsOneWidget);
    expect(find.text('main_only.dart'), findsOneWidget);

    await showSide(tester);

    expect(client.calls['refresh']!.last, '/repo-side');
    expect(client.calls['listFiles']!.last, '/repo-side');
    expect(find.text('side.txt'), findsOneWidget, reason: 'Git Changes shows the worktree');
    expect(find.text('side_only.dart'), findsOneWidget, reason: 'the repository pane shows the worktree');
    expect(find.byKey(const ValueKey('workspace-folder-worktree-tag')), findsNWidgets(2));

    await tester.tap(find.byKey(const ValueKey('git-unstaged-toggle-side.txt')));
    await tester.pumpAndSettle();
    expect(client.calls['gitAction']?.last, '/repo-side', reason: 'staging acts on the worktree');
  });

  testWidgets('the back button returns both panes to the session folder', (tester) async {
    final client = _WorktreeClient();
    await pumpPanes(tester, client);
    await showSide(tester);

    await tester.tap(find.byKey(const ValueKey('workspace-folder-back')).first);
    await tester.pumpAndSettle();

    expect(client.calls['refresh']!.last, isNull);
    expect(client.calls['listFiles']!.last, isNull);
    expect(find.text('main.txt'), findsOneWidget);
    expect(find.byKey(const ValueKey('workspace-folder-worktree-tag')), findsNothing);
  });

  testWidgets('unsaved edits in the repository pane block showing another folder', (tester) async {
    final container = await pumpPanes(tester, _WorktreeClient());
    final repository = container.read(repositoryStateProvider('session-a').notifier);
    await repository.selectFile('main_only.dart');
    repository.edit('main_only.dart', 'edited');
    await tester.pumpAndSettle();

    await tester.tap(picker('git'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('workspace-folder-repo-side')), findsNothing, reason: 'the picker stays shut');
  });

  // #180: the agent's writes in a worktree bring a notice that offers to show it.
  const agentInSide = SessionState(
    sessionId: 'session-a',
    cwd: '/repo',
    entries: [
      SessionEntry(
        id: 'agent-write',
        role: 'assistant',
        text: '',
        timestamp: 1,
        toolCalls: [
          ToolExecutionState(toolCallId: 'w1', toolName: 'write', args: {'path': '/repo-side/side.txt'}),
        ],
      ),
    ],
  );

  testWidgets('no notice while the agent writes only in the session folder', (tester) async {
    await pumpPanes(tester, _WorktreeClient());
    expect(find.byKey(const ValueKey('agent-worktree-notice')), findsNothing);
  });

  testWidgets('a write in a worktree shows the notice, and Show switches both panes', (tester) async {
    final client = _WorktreeClient();
    await pumpPanes(tester, client, session: agentInSide);
    expect(find.byKey(const ValueKey('agent-worktree-notice')), findsOneWidget);
    expect(find.text('Agent is working in repo-side'), findsOneWidget);
    expect(find.text('main.txt'), findsOneWidget, reason: 'the pane does not switch by itself');

    await tester.tap(find.byKey(const ValueKey('agent-worktree-show')));
    await tester.pumpAndSettle();

    expect(client.calls['refresh']!.last, '/repo-side');
    expect(client.calls['listFiles']!.last, '/repo-side');
    expect(find.text('side.txt'), findsOneWidget);
    expect(find.byKey(const ValueKey('agent-worktree-notice')), findsNothing, reason: 'the worktree is shown now');
  });

  testWidgets('the picker marks the worktree the agent wrote to', (tester) async {
    await pumpPanes(tester, _WorktreeClient(), session: agentInSide);
    await tester.tap(picker('git'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('workspace-folder-agent-repo-side')), findsOneWidget);
    expect(find.byKey(const ValueKey('workspace-folder-agent-repo-gone')), findsNothing);
  });

  testWidgets('dismissing the notice hides it without switching', (tester) async {
    final client = _WorktreeClient();
    await pumpPanes(tester, client, session: agentInSide);
    await tester.tap(find.byKey(const ValueKey('agent-worktree-dismiss')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('agent-worktree-notice')), findsNothing);
    expect(client.calls['refresh']!.every((folder) => folder == null), isTrue);
  });
}
