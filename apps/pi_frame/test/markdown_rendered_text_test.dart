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

    test('gives each block the offset where its drawn text starts', () {
      const source = 'Intro\n\n- item one\n\n<task-notification>x</task-notification>\n\nEnd';
      final rendered = renderMarkdownText(source, isTaskNotification: (_) => true);
      expect(rendered.text, 'Intro\nitem one\nEnd');
      expect(rendered.blocks.map((block) => block.text).toList(), ['Intro', 'item one', '', 'End']);
      expect(rendered.blockStarts, [0, 6, 14, 15]);
      for (var b = 0; b < rendered.blocks.length; b++) {
        final text = rendered.blocks[b].text;
        if (text.isNotEmpty) {
          expect(rendered.text.substring(rendered.blockStarts[b], rendered.blockStarts[b] + text.length), text);
        }
      }
    });

    test('gives each table cell the offset where it starts in the table text', () {
      final table = renderMarkdownText('| a | bb |\n|---|---|\n| ccc | d |').blocks.single as MarkdownTableBlock;
      expect(table.cellStarts, [0, 2, 5, 9]);
      expect(table.text, 'a\nbb\nccc\nd');
    });
  });

  group('lineStartOffsets', () {
    test('gives the offset of each line, lines being separated by one newline', () {
      expect(lineStartOffsets('ab\n\ncde'), [0, 3, 4]);
    });

    test('gives a code block the offset of each of its lines', () {
      final fence = parseMarkdownBlocks('```diff\n+a\n-bc\n```').single as MarkdownFenceBlock;
      expect(fence.lineStarts, [0, 3, 7]);
    });
  });
}
