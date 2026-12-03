import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import 'package:pi_frame/data/daemon/daemon_providers.dart';
import 'package:pi_frame/data/daemon/pcp_client.dart';
import 'package:pi_frame/domain/session/session_state.dart';
import 'package:pi_frame/features/workspace/git/git_changes_pane.dart';

/// Git status the test answers by hand: each refresh waits until the test
/// completes it with a list of changed paths.
class _SlowStatusClient extends PcpClient {
  _SlowStatusClient() : super(port: 1, token: 'test');

  final List<Completer<List<String>>> pending = [];

  @override
  Future<Map<String, dynamic>> refreshWorkspace(String sessionId, {String? folder}) async {
    final reply = Completer<List<String>>();
    pending.add(reply);
    final paths = await reply.future;
    return {
      'data': {
        'isRepository': true,
        'rootPath': '/repo',
        'branch': 'main',
        'files': [
          for (final path in paths) {'path': path, 'status': 'modified', 'staged': false, 'unstaged': true},
        ],
        'totalAdditions': paths.length,
        'totalDeletions': 0,
      },
    };
  }

  /// Answers the oldest refresh still waiting.
  void answer(List<String> paths) => pending.removeAt(0).complete(paths);

  @override
  Future<WorkspaceListBranchesResult> listBranches(String sessionId, {String? folder}) async =>
      const WorkspaceListBranchesResult(branches: [], headShortSha: 'a1b2c3d');
}

void main() {
  const loadingRows = ValueKey('git-loading');
  Finder row(String path) => find.byKey(ValueKey('git-row-unstaged-$path'));

  late _SlowStatusClient client;
  late StateSetter setShown;
  var shown = true;

  Future<void> pumpPane(WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    client = _SlowStatusClient();
    shown = true;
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
          home: MediaQuery(
            data: const MediaQueryData(size: Size(800, 900), disableAnimations: true),
            child: Scaffold(
              // The app shell removes the pane while it is collapsed.
              body: StatefulBuilder(
                builder: (context, setState) {
                  setShown = setState;
                  return shown ? const GitChangesPane(sessionId: 'session-a') : const SizedBox.shrink();
                },
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> setPaneShown(WidgetTester tester, bool value) async {
    setShown(() => shown = value);
    await tester.pump();
  }

  testWidgets('a reopened pane shows the last list at once, then updates it in place (#160)', (tester) async {
    await pumpPane(tester);
    // Nothing is known yet: the first load shows the loading rows.
    expect(find.byKey(loadingRows), findsOneWidget);
    client.answer(['a.txt']);
    await tester.pumpAndSettle();
    expect(row('a.txt'), findsOneWidget);

    await setPaneShown(tester, false);
    await setPaneShown(tester, true);

    // The refresh is still running, and the last list stays on screen.
    expect(client.pending, hasLength(1));
    expect(find.byKey(loadingRows), findsNothing);
    expect(row('a.txt'), findsOneWidget);

    client.answer(['a.txt', 'b.txt']);
    await tester.pumpAndSettle();
    expect(row('a.txt'), findsOneWidget);
    expect(row('b.txt'), findsOneWidget);
  });

  testWidgets('a manual refresh keeps the list on screen while it runs (#160)', (tester) async {
    await pumpPane(tester);
    client.answer(['a.txt']);
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Refresh Git status'));
    await tester.pump();

    expect(client.pending, hasLength(1));
    expect(find.byKey(loadingRows), findsNothing);
    expect(row('a.txt'), findsOneWidget);

    client.answer([]);
    await tester.pumpAndSettle();
    expect(row('a.txt'), findsNothing);
  });

  testWidgets('a refresh that lands after the pane closed is shown when it reopens (#160)', (tester) async {
    await pumpPane(tester);
    client.answer(['a.txt']);
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Refresh Git status'));
    await tester.pump();
    await setPaneShown(tester, false);
    client.answer(['b.txt']);
    await tester.pumpAndSettle();

    await setPaneShown(tester, true);
    expect(row('b.txt'), findsOneWidget);
    expect(row('a.txt'), findsNothing);
    client.answer(['b.txt']);
    await tester.pumpAndSettle();
  });
}
