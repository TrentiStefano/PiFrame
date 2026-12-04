import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame/data/daemon/daemon_providers.dart';
import 'package:pi_frame/features/composer/composer.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

class AcceptingSession extends SessionStateNotifier {
  int sent = 0;
  AcceptingSession() : super('enlarge', null);

  @override
  Future<void> sendPrompt(String text, {String? streamingBehavior}) async {
    sent++;
  }
}

void main() {
  testWidgets('the enlarged input returns to its normal size after a message is sent', (tester) async {
    final session = AcceptingSession();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [sessionStateFamily('enlarge').overrideWith((ref) => session)],
        child: MaterialApp(
          theme: ThemeData.dark().copyWith(extensions: const [FrameTokens.dark]),
          home: const Scaffold(body: Composer(sessionId: 'enlarge')),
        ),
      ),
    );
    await tester.pumpAndSettle();

    int minLinesOfInput() => tester.widget<TextField>(find.byKey(const ValueKey('composer-text-field'))).minLines!;
    final normalMinLines = minLinesOfInput();

    // A long message shows the enlarge button; enlarging makes the input taller.
    await tester.enterText(find.byKey(const ValueKey('composer-text-field')), 'x' * 120);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('composer-enlarge-prompt-btn')));
    await tester.pumpAndSettle();
    expect(minLinesOfInput(), greaterThan(normalMinLines));

    await tester.tap(find.byIcon(FrameIcons.send.regular));
    await tester.pumpAndSettle();

    expect(session.sent, 1);
    expect(minLinesOfInput(), normalMinLines);
  });
}
