import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import 'package:pi_frame/data/daemon/daemon_providers.dart';
import 'package:pi_frame/data/daemon/pcp_client.dart';
import 'package:pi_frame/domain/session/session_state.dart';
import 'package:pi_frame/features/workspace/git/git_changes_pane.dart';

/// Git status with the commits to pull and to push that the daemon reads from
/// `git status -b` (#277); null counts mean the branch has no live upstream.
class _StatusClient extends PcpClient {
  _StatusClient({this.ahead, this.behind}) : super(port: 1, token: 'test');

  final int? ahead;
  final int? behind;

  @override
  Future<Map<String, dynamic>> refreshWorkspace(String sessionId, {String? folder}) async => {
    'data': {
      'isRepository': true,
      'rootPath': '/repo',
      'branch': 'main',
      'files': const <Map<String, dynamic>>[],
      'totalAdditions': 0,
      'totalDeletions': 0,
      'ahead': ?ahead,
      'behind': ?behind,
    },
  };

  @override
  Future<WorkspaceListBranchesResult> listBranches(String sessionId, {String? folder}) async =>
      const WorkspaceListBranchesResult(branches: [], headShortSha: 'a1b2c3d');
}

void main() {
  const counts = ValueKey('git-sync-counts');

  Future<void> pumpPane(WidgetTester tester, _StatusClient client) async {
    tester.view.physicalSize = const Size(800, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          pcpClientProvider.overrideWithValue(client),
          sessionStateFamily('session-a').overrideWith(
            (ref) =>
                SessionStateNotifier('session-a', null)
                  ..state = const SessionState(sessionId: 'session-a', cwd: '/repo'),
          ),
        ],
        child: MaterialApp(
          theme: ThemeData.light().copyWith(extensions: const [FrameTokens.light]),
          home: const MediaQuery(
            data: MediaQueryData(size: Size(800, 900), disableAnimations: true),
            child: Scaffold(body: GitChangesPane(sessionId: 'session-a')),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('shows incoming and outgoing commits beside the sync buttons', (tester) async {
    await pumpPane(tester, _StatusClient(ahead: 0, behind: 1));

    expect(find.byKey(counts), findsOneWidget);
    expect(find.descendant(of: find.byKey(counts), matching: find.text('↓1 ↑0')), findsOneWidget);
    expect(find.byTooltip('1 incoming commit to pull, 0 outgoing to push'), findsOneWidget);
    // On the same row as the remote buttons, after Sync.
    final sync = tester.getRect(find.byKey(const ValueKey('git-sync-btn')));
    final indicator = tester.getRect(find.byKey(counts));
    expect(indicator.center.dy, closeTo(sync.center.dy, 1));
    expect(indicator.left, greaterThan(sync.right));
  });

  testWidgets('a committed but unpushed change shows as outgoing', (tester) async {
    await pumpPane(tester, _StatusClient(ahead: 2, behind: 0));

    expect(find.descendant(of: find.byKey(counts), matching: find.text('↓0 ↑2')), findsOneWidget);
    expect(find.byTooltip('0 incoming commits to pull, 2 outgoing to push'), findsOneWidget);
  });

  testWidgets('a branch without an upstream shows no counts', (tester) async {
    await pumpPane(tester, _StatusClient());

    expect(find.byKey(counts), findsNothing);
  });
}
