import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame/data/daemon/pcp_client.dart';

// #178 (part of #176): `workspace.listWorktrees` names the folders the workspace panes can show.
void main() {
  test('WorkspaceFolderInfo reads a folder from workspace.listWorktrees', () {
    final session = WorkspaceFolderInfo.fromJson({
      'path': '/repo',
      'branch': 'main',
      'state': 'ok',
      'isSessionFolder': true,
    });
    expect(session?.path, '/repo');
    expect(session?.branch, 'main');
    expect(session?.state, WorktreeState.ok);
    expect(session?.isSessionFolder, isTrue);

    final detached = WorkspaceFolderInfo.fromJson({'path': '/repo-side', 'branch': null, 'state': 'brokenLinks'});
    expect(detached?.branch, isNull);
    expect(detached?.state, WorktreeState.brokenLinks);
    expect(detached?.isSessionFolder, isFalse);
  });

  test('WorkspaceFolderInfo skips an entry without a path', () {
    expect(WorkspaceFolderInfo.fromJson({'branch': 'main'}), isNull);
    expect(WorkspaceFolderInfo.fromJson('not a folder'), isNull);
  });
}
