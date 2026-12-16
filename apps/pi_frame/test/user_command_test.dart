import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame/domain/session/user_command.dart';

/// #284: the command a user message ran, from the text Pi stored for it.
void main() {
  String? describe(String text, [Map<String, String> templates = const {}]) {
    final command = userCommandOf(text, templates);
    return command == null ? null : '${command.source} /${command.name} [${command.args}]';
  }

  const grill = '# Grill With Docs\n\nInterview the user about the plan, citing a documentation URL each time.';
  const review =
      'Review the following change carefully for bugs and risks:\n\n\$ARGUMENTS\n\nList findings by severity.';

  test('a skill command, as the transcript gives an expanded skill', () {
    expect(describe('/skill:to-spec yes I agree'), 'skill /skill:to-spec [yes I agree]');
    expect(describe('/skill:bugfix'), 'skill /skill:bugfix []');
  });

  test('a prompt template expanded by Pi, with and without arguments', () {
    final templates = {'grill-with-docs': grill, 'review': review};
    expect(describe(grill, templates), 'prompt /grill-with-docs []');
    expect(
      describe(review.replaceFirst(r'$ARGUMENTS', 'the login flow\nand its tests'), templates),
      'prompt /review [the login flow\nand its tests]',
    );
  });

  test('a prompt template written as a command', () {
    expect(
      describe('/grill-with-docs the drawer plan', {'grill-with-docs': grill}),
      'prompt /grill-with-docs [the drawer plan]',
    );
  });

  test('ordinary messages, unknown commands and near-empty templates are not commands', () {
    final templates = {'grill-with-docs': grill, 'echo': r'$ARGUMENTS'};
    expect(describe('An ordinary message', templates), isNull);
    expect(describe('/unknown thing', templates), isNull);
    expect(describe('$grill\n\nand more', templates), isNull);
    expect(describe('/skill:', templates), isNull);
  });
}
