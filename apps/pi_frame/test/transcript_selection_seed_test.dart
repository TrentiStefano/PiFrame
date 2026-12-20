import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame/features/transcript/transcript_selection.dart';

void main() {
  test('a single-line selection seeds the query with its text', () {
    expect(singleLineSelection('needle'), 'needle');
  });

  test('a multi-line selection, an empty one or none does not seed the query', () {
    expect(singleLineSelection('two\nlines'), isNull);
    expect(singleLineSelection(''), isNull);
    expect(singleLineSelection(null), isNull);
  });
}
