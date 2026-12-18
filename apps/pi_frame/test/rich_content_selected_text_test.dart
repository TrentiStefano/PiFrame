import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame/features/transcript/rich_content.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('a word selected in a final answer reports its text', (tester) async {
    String? reported;
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: ThemeData.dark().copyWith(extensions: const [FrameTokens.dark]),
          home: Scaffold(
            body: RichContent(text: 'alpha beta gamma', onSelectionChanged: (content) => reported = content?.plainText),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final word = tester.getTopLeft(
      find.byWidgetPredicate((w) => w is RichText && w.text.toPlainText().contains('alpha')),
    );
    await tester.tapAt(word + const Offset(6, 6));
    await tester.pump();
    await tester.tapAt(word + const Offset(6, 6));
    await tester.pump();

    expect(reported, 'alpha');
  });
}
