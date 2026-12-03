import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Every icon-only button in the app is a `FrameIconAction`, or a
/// `FrameIconMenu` when it opens a menu (DESIGN.md, Shapes; #167). A raw
/// `IconButton` or an icon `PopupMenuButton` draws Material's round 40 px
/// hover circle and its own glyph size, so neighbouring buttons stop matching.
/// Only the shared widgets in lib/ui/frame_icon_action.dart may build one. A
/// `PopupMenuButton` whose `child` is a labelled or framed control (it holds a
/// `Text` or draws its own `decoration`) is a menu chip, not an icon button,
/// and is allowed.
final _rawIconButton = RegExp(r'(?<![A-Za-z_])IconButton(\(|\.\w+\()');
final _popupMenuButton = RegExp(r'(?<![A-Za-z_])PopupMenuButton(<[^(]*>)?\(');
const _allowed = 'frame_icon_action.dart';

/// The argument list of the call whose `(` is at [open], or null when the
/// parentheses do not close.
String? _arguments(String source, int open) {
  var depth = 0;
  for (var i = open; i < source.length; i++) {
    final c = source[i];
    if (c == '(') depth++;
    if (c == ')') {
      depth--;
      if (depth == 0) return source.substring(open + 1, i);
    }
  }
  return null;
}

/// Whether [arguments] has a top-level `child:` argument that holds text or
/// draws its own frame.
bool _hasLabelledChild(String arguments) {
  var depth = 0;
  for (var i = 0; i < arguments.length; i++) {
    final c = arguments[i];
    if (c == '(' || c == '[' || c == '{') depth++;
    if (c == ')' || c == ']' || c == '}') depth--;
    if (depth == 0 && arguments.startsWith('child:', i)) {
      return arguments.substring(i).contains(RegExp(r'(?<![A-Za-z_])(Text(\.rich)?\(|decoration:)'));
    }
  }
  return false;
}

/// The violations in one Dart [source] file, as `line: text`.
List<String> violationsIn(String source) {
  final violations = <String>[];
  final lines = source.split('\n');
  final lineStarts = <int>[0];
  for (var i = 0; i < source.length; i++) {
    if (source[i] == '\n') lineStarts.add(i + 1);
  }
  int lineOf(int offset) => lineStarts.lastIndexWhere((start) => start <= offset);
  bool inComment(int line) {
    final trimmed = lines[line].trim();
    return trimmed.startsWith('//') || trimmed.startsWith('*');
  }

  for (final match in _rawIconButton.allMatches(source)) {
    final line = lineOf(match.start);
    if (!inComment(line)) violations.add('${line + 1}: ${lines[line].trim()}');
  }
  for (final match in _popupMenuButton.allMatches(source)) {
    final line = lineOf(match.start);
    if (inComment(line)) continue;
    final arguments = _arguments(source, match.end - 1);
    if (arguments == null || !_hasLabelledChild(arguments)) violations.add('${line + 1}: ${lines[line].trim()}');
  }
  return violations;
}

void main() {
  test('icon buttons in apps/pi_frame/lib use FrameIconAction or FrameIconMenu', () {
    final violations = <String>[];
    for (final file in Directory('lib').listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart') || file.path.endsWith(_allowed)) continue;
      for (final violation in violationsIn(file.readAsStringSync())) {
        violations.add('${file.path}:$violation');
      }
    }
    expect(
      violations,
      isEmpty,
      reason:
          'Use FrameIconAction (or FrameIconMenu for a menu) from lib/ui/frame_icon_action.dart, so every icon '
          'button has the same size and hover tint. Found:\n${violations.join('\n')}',
    );
  });

  test('the check catches raw icon buttons and spares the shared widgets and menu chips', () {
    expect(violationsIn('IconButton(onPressed: f, icon: x)'), hasLength(1));
    expect(violationsIn('style: IconButton.styleFrom(padding: p)'), hasLength(1));
    expect(violationsIn('IconButton.filled(onPressed: f, icon: x)'), hasLength(1));
    expect(violationsIn('PopupMenuButton<String>(icon: Icon(a), itemBuilder: b)'), hasLength(1));
    expect(violationsIn('PopupMenuButton<String>(itemBuilder: b)'), hasLength(1));
    expect(violationsIn('PopupMenuButton<int>(itemBuilder: b, child: Padding(child: Icon(a)))'), hasLength(1));
    expect(
      violationsIn('PopupMenuButton<int>(itemBuilder: (c) => [Text(x)], child: Row(children: [Text(l)]))'),
      isEmpty,
    );
    expect(
      violationsIn('PopupMenuButton<int>(itemBuilder: b, child: Container(decoration: d, child: Icon(a)))'),
      isEmpty,
    );
    expect(violationsIn('FrameIconAction(icon: FrameIcons.close)'), isEmpty);
    expect(violationsIn('FrameIconMenu<String>(icon: FrameIcons.more)'), isEmpty);
    expect(violationsIn('// IconButton( in a comment'), isEmpty);
  });
}
