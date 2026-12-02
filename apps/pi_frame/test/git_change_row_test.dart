import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame/data/language/language_settings.dart';
import 'package:pi_frame/features/workspace/git/git_change_row.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

// Desktop pointer layout: flutter_test defaults to Android, where the row
// actions are always visible and keep their own width.
final _desktop = TargetPlatformVariant.only(TargetPlatform.windows);

const _rowWidth = 360.0;
const _path = 'docs/LEGACY_PARITY_IMPLEMENTATION_PLAN.md';

Widget _host({ValueChanged<String>? onDiscard}) {
  return MaterialApp(
    theme: ThemeData(extensions: const [FrameTokens.dark]),
    home: Scaffold(
      body: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: _rowWidth,
          child: GitChangeRow(
            file: const {'path': _path, 'status': 'modified'},
            isStaged: false,
            hasUnstagedEdit: false,
            piTouchedPaths: const {_path},
            manualSavedPaths: const {},
            blocked: false,
            working: false,
            strings: const AppStrings(AppLanguage.en),
            onShowDiff: (_) {},
            onStage: (_) {},
            onUnstage: (_) {},
            onDiscard: onDiscard ?? (_) {},
          ),
        ),
      ),
    ),
  );
}

void main() {
  // Regression for #142: the hidden stage and discard actions kept their
  // width, so the status badge sat ~70 px from the right edge and the file
  // name lost that width.
  testWidgets('status badge sits at the right edge while the actions are hidden', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_host());
    await tester.pumpAndSettle();

    final badgeRight = tester.getTopRight(find.text('M')).dx;
    // Row padding is FrameSpace.x2 on each side; the badge is the last thing in the row.
    expect(badgeRight, moreOrLessEquals(_rowWidth - FrameSpace.x2, epsilon: 1));
  }, variant: _desktop);

  testWidgets('hover shows the actions without moving the badge', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    String? discarded;
    await tester.pumpWidget(_host(onDiscard: (path) => discarded = path));
    await tester.pumpAndSettle();
    final before = tester.getTopRight(find.text('M'));

    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);
    await gesture.moveTo(tester.getCenter(find.byType(GitChangeRow)));
    await tester.pumpAndSettle();

    final stage = find.byKey(const ValueKey('git-unstaged-toggle-$_path'));
    final discard = find.byKey(const ValueKey('git-unstaged-discard-$_path'));
    expect(tester.getTopRight(find.text('M')), before);
    // The actions sit left of the origin marker and the badge, inside the row.
    final origin = find.byKey(const ValueKey('git-origin-unstaged-$_path'));
    expect(tester.getTopRight(discard).dx <= tester.getTopLeft(origin).dx, isTrue);
    expect(tester.getTopLeft(stage).dx >= 0, isTrue);

    await tester.tap(discard);
    expect(discarded, _path);
  }, variant: _desktop);
}
