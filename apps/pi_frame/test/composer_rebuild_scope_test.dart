import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame/data/daemon/daemon_providers.dart';
import 'package:pi_frame/features/composer/composer.dart';
import 'package:pi_frame/features/composer/composer_review_button.dart';
import 'package:pi_frame/features/session_changes/session_changes_provider.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

class _QuietSession extends SessionStateNotifier {
  _QuietSession() : super('rebuild-scope', null);
}

/// Counts the rebuilds of the composer's outer parts while [action] and the frame it causes run.
Future<Map<String, int>> _rebuildsDuring(WidgetTester tester, Future<void> Function() action) async {
  final counts = <String, int>{'Composer': 0, 'AnimatedContainer': 0};
  final previous = debugOnRebuildDirtyWidget;
  debugOnRebuildDirtyWidget = (element, builtOnce) {
    final name = element.widget.runtimeType.toString();
    if (counts.containsKey(name)) counts[name] = counts[name]! + 1;
  };
  try {
    await action();
    await tester.pump();
  } finally {
    debugOnRebuildDirtyWidget = previous;
  }
  return counts;
}

void main() {
  testWidgets('a width-only resize still switches the review button between label and icon', (tester) async {
    final width = ValueNotifier<double>(700);
    addTearDown(width.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionStateFamily('rebuild-scope').overrideWith((ref) => _QuietSession()),
          sessionHasModifiedFilesProvider('rebuild-scope').overrideWithValue(true),
        ],
        child: MaterialApp(
          theme: ThemeData.dark().copyWith(extensions: const [FrameTokens.dark]),
          home: Scaffold(
            body: ValueListenableBuilder<double>(
              valueListenable: width,
              builder: (_, value, child) => SizedBox(width: value, child: child),
              child: const Composer(sessionId: 'rebuild-scope'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    bool labelVisible() => tester.widget<ComposerReviewButton>(find.byType(ComposerReviewButton)).showLabel;
    expect(labelVisible(), isTrue);
    width.value = 420;
    await tester.pumpAndSettle();
    expect(labelVisible(), isFalse);
    width.value = 700;
    await tester.pumpAndSettle();
    expect(labelVisible(), isTrue);
  });

  testWidgets('a keystroke does not rebuild the composer parts that do not depend on the text', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [sessionStateFamily('rebuild-scope').overrideWith((ref) => _QuietSession())],
        child: MaterialApp(
          theme: ThemeData.dark().copyWith(extensions: const [FrameTokens.dark]),
          home: const Scaffold(body: Composer(sessionId: 'rebuild-scope')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final field = find.byKey(const ValueKey('composer-text-field'));
    await tester.tap(field);
    await tester.pumpAndSettle();

    // The first character is the costly one: it turns the draft from empty to non-empty.
    final firstKey = await _rebuildsDuring(tester, () => tester.enterText(field, 'h'));
    final nextKey = await _rebuildsDuring(tester, () => tester.enterText(field, 'he'));

    expect(firstKey['Composer'], 0, reason: 'first keystroke rebuilds: $firstKey');
    expect(firstKey['AnimatedContainer'], 0, reason: 'first keystroke rebuilds: $firstKey');
    expect(nextKey['Composer'], 0, reason: 'next keystroke rebuilds: $nextKey');
    expect(nextKey['AnimatedContainer'], 0, reason: 'next keystroke rebuilds: $nextKey');
  });
}
