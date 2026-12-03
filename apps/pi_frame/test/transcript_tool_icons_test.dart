import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame/features/tool_timeline/tool_card.dart';

void main() {
  group('getToolIcon draws tool glyphs from the Phosphor Regular set', () {
    test('a file read uses the file glyph', () {
      expect(getToolIcon('read'), const IconData(0xe23a, fontFamily: 'PhosphorRegular', fontPackage: 'pi_frame_theme'));
      expect(
        getToolIcon('read_file'),
        const IconData(0xe23a, fontFamily: 'PhosphorRegular', fontPackage: 'pi_frame_theme'),
      );
    });

    test('a file write uses the floppy disk glyph', () {
      expect(
        getToolIcon('write'),
        const IconData(0xe248, fontFamily: 'PhosphorRegular', fontPackage: 'pi_frame_theme'),
      );
    });

    test('an edit uses the pencil glyph', () {
      expect(getToolIcon('edit'), const IconData(0xe3b4, fontFamily: 'PhosphorRegular', fontPackage: 'pi_frame_theme'));
    });

    test('a shell command uses the terminal glyph', () {
      expect(getToolIcon('bash'), const IconData(0xe47e, fontFamily: 'PhosphorRegular', fontPackage: 'pi_frame_theme'));
      expect(
        getToolIcon('Shell'),
        const IconData(0xe47e, fontFamily: 'PhosphorRegular', fontPackage: 'pi_frame_theme'),
      );
    });

    test('a search uses the magnifying glass glyph', () {
      expect(getToolIcon('grep'), const IconData(0xe30c, fontFamily: 'PhosphorRegular', fontPackage: 'pi_frame_theme'));
    });

    test('any other tool uses the wrench glyph', () {
      expect(
        getToolIcon('mcp_custom'),
        const IconData(0xe5d4, fontFamily: 'PhosphorRegular', fontPackage: 'pi_frame_theme'),
      );
    });
  });
}
