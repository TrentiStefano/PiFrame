import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';
import 'package:pi_frame/data/language/language_settings.dart';
import 'package:pi_frame/domain/session/markdown_rendered_text.dart';
import 'package:pi_frame/features/transcript/rich_content.dart';
import 'package:pi_frame/ui/code/code_block.dart';

void main() {
  Widget wrapWithTheme(Widget child) {
    return ProviderScope(
      overrides: [appLanguageProvider.overrideWith((ref) => AppLanguageNotifier()..state = AppLanguage.en)],
      child: MaterialApp(
        theme: ThemeData.dark().copyWith(extensions: const [FrameTokens.dark]),
        home: Scaffold(body: SingleChildScrollView(child: child)),
      ),
    );
  }

  /// The plain text of each drawn paragraph or cell, in the order the renderer draws them.
  Finder drawnText(String text) => find.byWidgetPredicate((w) => w is RichText && w.text.toPlainText() == text);

  testWidgets('drawn bold, link and inline code text equals the model text', (tester) async {
    const markdown = 'Read **this** and [the guide](https://example.org) with `cmd`.';
    final model = renderMarkdownText(markdown).text;
    expect(model, 'Read this and the guide with cmd.');

    await tester.pumpWidget(wrapWithTheme(const RichContent(text: markdown)));

    expect(drawnText(model), findsOneWidget);
  });

  testWidgets('drawn code block text equals the model text', (tester) async {
    const markdown = 'Before\n\n```dart\nvoid main() {}\n```';
    final model = renderMarkdownText(markdown).text;
    expect(model, 'Before\nvoid main() {}\n');

    await tester.pumpWidget(wrapWithTheme(const RichContent(text: markdown)));

    expect(tester.widget<CodeBlock>(find.byType(CodeBlock)).code, 'void main() {}\n');
    expect(drawnText('Before'), findsOneWidget);
  });

  testWidgets('drawn table cells equal the model text', (tester) async {
    const markdown = '| Name | **Value** |\n|---|---|\n| `alpha` | beta |';
    final model = renderMarkdownText(markdown).text;
    expect(model, 'Name\nValue\nalpha\nbeta');

    await tester.pumpWidget(wrapWithTheme(const RichContent(text: markdown)));

    for (final cell in model.split('\n')) {
      expect(drawnText(cell), findsOneWidget, reason: 'cell "$cell"');
    }
  });
}
