import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame/data/daemon/pcp_client.dart';
import 'package:pi_frame/domain/session/session_state.dart';
import 'package:pi_frame/features/workspace/workspace_change_paths.dart';

// #180 (part of #176): the worktrees the agent writes to, found from its write and edit tool calls.

SessionState _session(String cwd, List<(String tool, String path, bool error)> calls) => SessionState(
  sessionId: 's',
  cwd: cwd,
  entries: [
    SessionEntry(
      id: 'e',
      role: 'assistant',
      text: '',
      timestamp: 1,
      toolCalls: [
        for (final (i, call) in calls.indexed)
          ToolExecutionState(toolCallId: 't$i', toolName: call.$1, args: {'path': call.$2}, isError: call.$3),
      ],
    ),
  ],
);

List<String> _found(SessionState session, List<WorkspaceFolderInfo> folders) =>
    agentWorktrees(session, folders).map((folder) => folder.path).toList();

void main() {
  const unix = [
    WorkspaceFolderInfo(path: '/work/repo', branch: 'main', isSessionFolder: true),
    WorkspaceFolderInfo(path: '/work/repo-a', branch: 'a'),
    WorkspaceFolderInfo(path: '/work/repo-b', branch: 'b'),
    WorkspaceFolderInfo(path: '/work/repo/.worktrees/nested', branch: 'nested'),
  ];

  test('an absolute write in a worktree finds it; writes in the session folder find none', () {
    expect(_found(_session('/work/repo', [('write', '/work/repo-a/src/x.ts', false)]), unix), ['/work/repo-a']);
    expect(_found(_session('/work/repo', [('edit', '/work/repo/src/x.ts', false)]), unix), isEmpty);
    expect(_found(_session('/work/repo', [('write', '/elsewhere/x.ts', false)]), unix), isEmpty);
  });

  test('a relative path resolves against the session folder, including ../ into a sibling worktree', () {
    expect(_found(_session('/work/repo', [('edit', '../repo-b/README.md', false)]), unix), ['/work/repo-b']);
    expect(_found(_session('/work/repo', [('edit', 'src/x.ts', false)]), unix), isEmpty);
  });

  test('a worktree nested in the session folder counts as itself', () {
    expect(_found(_session('/work/repo', [('write', '.worktrees/nested/a.txt', false)]), unix), [
      '/work/repo/.worktrees/nested',
    ]);
  });

  test('several worktrees come most recent write first; failed calls and other tools do not count', () {
    final session = _session('/work/repo', [
      ('write', '/work/repo-a/1.txt', false),
      ('edit', '/work/repo-b/2.txt', false),
      ('write', '/work/repo-a/3.txt', false),
      ('edit', '/work/repo-b/4.txt', true),
      ('read', '/work/repo-b/5.txt', false),
    ]);
    expect(_found(session, unix), ['/work/repo-a', '/work/repo-b']);
  });

  test('Windows paths match with either slash and in any case', () {
    const windows = [
      WorkspaceFolderInfo(path: r'C:\Work\Repo', branch: 'main', isSessionFolder: true),
      WorkspaceFolderInfo(path: 'C:/Work/Repo-A', branch: 'a'),
    ];
    expect(_found(_session(r'C:\Work\Repo', [('write', r'c:\work\repo-a\x.ts', false)]), windows), ['C:/Work/Repo-A']);
  });

  test('a WSL worktree listed as a UNC path matches the Linux path the agent writes', () {
    const wsl = [
      WorkspaceFolderInfo(path: r'\\wsl.localhost\Ubuntu\home\me\repo', branch: 'main', isSessionFolder: true),
      WorkspaceFolderInfo(path: r'\\wsl.localhost\Ubuntu\home\me\repo-side', branch: 'side'),
    ];
    final session = _session(r'\\wsl.localhost\Ubuntu\home\me\repo', [('write', '/home/me/repo-side/x.ts', false)]);
    expect(_found(session, wsl), [r'\\wsl.localhost\Ubuntu\home\me\repo-side']);
  });

  test('piTouchedPaths is relative to the folder shown, so badges mark files in a worktree', () {
    final session = _session('/work/repo', [('write', '/work/repo-a/src/x.ts', false), ('edit', 'lib/y.dart', false)]);
    expect(piTouchedPaths(session), {'lib/y.dart'});
    expect(piTouchedPaths(session, root: '/work/repo-a'), {'src/x.ts'});
  });
}
