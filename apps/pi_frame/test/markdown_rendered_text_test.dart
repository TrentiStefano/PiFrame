import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame/domain/session/markdown_rendered_text.dart';

void main() {
  group('renderMarkdownText', () {
    test('drops bold markers and keeps the words', () {
      expect(renderMarkdownText('Read **this** now').text, 'Read this now');
    });

    test('keeps a link label and drops its URL', () {
      expect(renderMarkdownText('See [the guide](https://example.org) first').text, 'See the guide first');
    });

    test('keeps inline code and drops its backticks', () {
      expect(renderMarkdownText('Run `dart test` now').text, 'Run dart test now');
    });

    test('keeps the text of a code block and drops its fences', () {
      expect(
        renderMarkdownText('Before\n\n```dart\nvoid main() {}\n```\n\nAfter').text,
        'Before\nvoid main() {}\n\nAfter',
      );
    });

    test('keeps the cells of a table and drops the separator row', () {
      expect(renderMarkdownText('| a | b |\n|---|---|\n| 1 | **2** |').text, 'a\nb\n1\n2');
    });

    test('drops heading, list and quote markers', () {
      expect(renderMarkdownText('## Title\n\n- item\n\n1. step\n\n> quoted').text, 'Title\nitem\nstep\nquoted');
    });

    test('has no text for a task notification', () {
      const source = 'Done.\n\n<task-notification><task-id>1</task-id><status>ok</status></task-notification>';
      expect(renderMarkdownText(source, isTaskNotification: (_) => true).text, 'Done.');
    });

    test('maps rendered positions back to the source', () {
      const source = 'Read **this** now';
      final rendered = renderMarkdownText(source);
      expect(rendered.text, 'Read this now');
      expect(rendered.sourceOffset(5), source.indexOf('this'));
      expect(rendered.sourceOffset(10), source.indexOf('now'));
      expect(rendered.sourceOffset(rendered.text.length), source.length);
    });

    test('maps a link label to its position in the source', () {
      const source = 'See [the guide](https://example.org)';
      final rendered = renderMarkdownText(source);
      expect(rendered.sourceOffset(4), source.indexOf('the guide'));
    });
  });
}
