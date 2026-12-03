import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame_protocol/pi_frame_protocol.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import 'package:pi_frame/data/daemon/daemon_providers.dart';
import 'package:pi_frame/data/daemon/pcp_client.dart';
import 'package:pi_frame/domain/session/session_state.dart';
import 'package:pi_frame/features/workspace/git/git_changes_pane.dart';

/// A daemon whose Git status and session events the test sets by hand.
class _LiveClient extends PcpClient {
  _LiveClient() : super(port: 1, token: 'test');

  List<String> changedPaths = ['a.txt'];
  int refreshes = 0;
  final _events = StreamController<PcpEvent>.broadcast();

  @override
  Stream<PcpEvent> events(String sessionId) => _events.stream.where((event) => event.sessionId == sessionId);

  void send(PcpEvent event) => _events.add(event);

  @override
  Future<Map<String, dynamic>> refreshWorkspace(String sessionId, {String? folder}) async {
    refreshes++;
    return {
      'data': {
        'isRepository': true,
        'rootPath': '/repo',
        'branch': 'main',
        'files': [
          for (final path in changedPaths) {'path': path, 'status': 'modified', 'staged': false, 'unstaged': true},
        ],
        'totalAdditions': changedPaths.length,
        'totalDeletions': 0,
      },
    };
  }

  @override
  Future<WorkspaceListBranchesResult> listBranches(String sessionId, {String? folder}) async =>
      const WorkspaceListBranchesResult(branches: [], headShortSha: 'a1b2c3d');
}

WorkspaceChangedEvent _changed(String sessionId) => WorkspaceChangedEvent(
  protocol: 1,
  id: 'evt_test',
  ts: 0,
  sessionId: sessionId,
  seq: 0,
  payload: const {'rootPath': '/repo'},
);

void main() {
  Finder row(String path) => find.byKey(ValueKey('git-row-unstaged-$path'));

  Future<_LiveClient> pumpPane(WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final client = _LiveClient();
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
    return client;
  }

  testWidgets('the list updates when the daemon reports a changed workspace (#161)', (tester) async {
    final client = await pumpPane(tester);
    expect(row('a.txt'), findsOneWidget);

    client.changedPaths = ['a.txt', 'b.txt'];
    client.send(_changed('session-a'));
    await tester.pumpAndSettle();

    expect(row('b.txt'), findsOneWidget);
  });

  testWidgets("another session's workspace change does not refresh this pane", (tester) async {
    final client = await pumpPane(tester);
    final before = client.refreshes;

    client.send(_changed('session-b'));
    await tester.pumpAndSettle();

    expect(client.refreshes, before);
  });
}
