import 'session_state.dart';

/// The Pi command a user message ran, so the transcript shows it as the composer
/// does: the command as a chip, then the user's own text (#284).
class UserCommand {
  const UserCommand({required this.name, required this.source, required this.args});

  /// The command name without its slash, such as `skill:bugfix` or `grill-with-docs`.
  final String name;

  /// `skill` or `prompt`, as Pi's command list names the source.
  final String source;

  /// What the user wrote after the command; empty when nothing.
  final String args;
}

/// Pi's prompt template placeholders (`substituteArgs`): `$1`, `$@`, `$ARGUMENTS`,
/// `${@:2}`, `${@:2:1}` and `${1:-default}`.
final RegExp _placeholder = RegExp(r'\$\{(\d+|ARGUMENTS|@):-([^}]*)\}|\$\{@:(\d+)(?::(\d+))?\}|\$(ARGUMENTS|@|\d+)');

/// A template needs this much fixed text to be told apart from an ordinary
/// message; a template that is little more than `$ARGUMENTS` is never matched.
const int _minimumTemplateText = 24;

final RegExp _slashCommand = RegExp(r'^/(\S+)(?:\s+([\s\S]*))?$');

/// The command [text] ran: a skill (`/skill:name args`, or the `<skill>` block
/// Pi expands it into), a prompt template written as `/name args`, or the body
/// Pi expanded a prompt template into. [templates] maps each prompt template
/// name to its body. Null for any other message.
UserCommand? userCommandOf(String text, Map<String, String> templates) {
  final slash = _slashCommand.firstMatch(userMessageDisplayText(text).trim());
  if (slash != null) {
    final name = slash.group(1)!;
    final args = slash.group(2)?.trim() ?? '';
    if (name.startsWith('skill:') && name.length > 'skill:'.length) {
      return UserCommand(name: name, source: 'skill', args: args);
    }
    if (templates.containsKey(name)) return UserCommand(name: name, source: 'prompt', args: args);
  }

  UserCommand? best;
  var bestText = 0;
  for (final MapEntry(key: name, value: body) in templates.entries) {
    final fixedText = body.replaceAll(_placeholder, '').replaceAll(RegExp(r'\s'), '').length;
    if (fixedText < _minimumTemplateText || fixedText <= bestText) continue;
    final args = _argsOfExpansion(text, body);
    if (args == null) continue;
    best = UserCommand(name: name, source: 'prompt', args: args);
    bestText = fixedText;
  }
  return best;
}

/// The arguments [text] filled into template [body], or null when [text] is not
/// an expansion of [body].
String? _argsOfExpansion(String text, String body) {
  final pattern = StringBuffer('^');
  final kinds = <bool>[]; // true: the placeholder takes all arguments
  var last = 0;
  for (final match in _placeholder.allMatches(body)) {
    pattern
      ..write(RegExp.escape(body.substring(last, match.start)))
      ..write(r'([\s\S]*?)');
    final target = match.group(1) ?? match.group(5);
    kinds.add(target == '@' || target == 'ARGUMENTS' || match.group(3) != null);
    last = match.end;
  }
  pattern
    ..write(RegExp.escape(body.substring(last)))
    ..write(r'$');
  final match = RegExp(pattern.toString()).firstMatch(text);
  if (match == null) return null;
  final values = [for (var i = 1; i <= match.groupCount; i++) match.group(i)!.trim()];
  final whole = [
    for (var i = 0; i < values.length; i++)
      if (kinds[i] && values[i].isNotEmpty) values[i],
  ];
  if (whole.isNotEmpty) return whole.first;
  return values.where((value) => value.isNotEmpty).join(' ');
}
