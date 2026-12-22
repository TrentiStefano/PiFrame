import 'surface_diagram.dart';

/// Why a Mermaid source is shown as text instead of a diagram.
enum MermaidReason { malformed, diagramType, unsupported, tooLarge }

sealed class MermaidResult {
  const MermaidResult();
}

final class MermaidGraph extends MermaidResult {
  const MermaidGraph(this.graph);
  final FlowGraph graph;
}

final class MermaidFailure extends MermaidResult implements Exception {
  const MermaidFailure(this.reason, {this.line = 1, this.construct = ''});

  final MermaidReason reason;

  /// The 1-based source line where reading stopped.
  final int line;

  /// The unsupported keyword or syntax, for the reasons that have one.
  final String construct;
}

/// Reads the flowchart subset described in the PCP specification. It is a hand-written scanner that only moves
/// forward. Anything it does not know fails the whole source, so a diagram is never partial or guessed, and nothing
/// in the source is ever run, opened or applied as styling.
MermaidResult parseMermaid(String source) {
  try {
    return MermaidGraph(_MermaidReader().read(source));
  } on MermaidFailure catch (failure) {
    return failure;
  }
}

const _directions = {
  'TD': FlowDirection.topDown,
  'TB': FlowDirection.topDown,
  'BT': FlowDirection.bottomUp,
  'LR': FlowDirection.leftRight,
  'RL': FlowDirection.rightLeft,
};

/// Statements that link, script or restyle. PiFrame refuses the source rather than drop them.
const _refusedStatements = {'click', 'href', 'style', 'classDef', 'class', 'linkStyle', 'accTitle', 'accDescr'};

class _Draft {
  _Draft(this.label, this.shape);
  String label;
  FlowShape shape;
  String? group;
}

class _MermaidReader {
  final _nodes = <String, _Draft>{};
  final _edges = <FlowEdge>[];
  final _groups = <String, String>{};
  String? _open;
  FlowDirection? _direction;

  var _line = 1;
  var _text = '';
  var _at = 0;

  Never _fail([MermaidReason reason = MermaidReason.malformed, String construct = '']) =>
      throw MermaidFailure(reason, line: _line, construct: construct);

  Never _refuse(String construct) => _fail(MermaidReason.unsupported, construct);

  FlowGraph read(String source) {
    final lines = source.split('\n');
    for (final (index, raw) in lines.indexed) {
      _line = index + 1;
      final line = raw.trim();
      if (line.startsWith('%%{')) _refuse('init');
      if (line.startsWith('%%')) continue;
      _text = line;
      _at = 0;
      _statements();
    }
    if (_open != null || _direction == null || _nodes.isEmpty) _fail();
    if (_groups.keys.any(_nodes.containsKey)) _refuse('subgraph link');
    return FlowGraph(
      direction: _direction!,
      nodes: [
        for (final MapEntry(key: id, value: node) in _nodes.entries)
          FlowNode(id: id, label: node.label, shape: node.shape),
      ],
      edges: _edges,
      groups: [
        for (final MapEntry(key: id, value: label) in _groups.entries)
          if (_nodes.values.any((node) => node.group == id))
            FlowGroup(
              id: id,
              label: label,
              nodes: [
                for (final MapEntry(:key, :value) in _nodes.entries)
                  if (value.group == id) key,
              ],
            ),
      ],
    );
  }

  bool get _done => _at >= _text.length;

  void _space() {
    while (!_done && (_text[_at] == ' ' || _text[_at] == '\t' || _text[_at] == '\r')) {
      _at++;
    }
  }

  bool _take(String token) {
    if (!_text.startsWith(token, _at)) return false;
    _at += token.length;
    return true;
  }

  void _statements() {
    _space();
    while (!_done) {
      if (!_take(';')) _statement();
      _space();
    }
  }

  void _end() {
    _space();
    if (!_done && !_take(';')) _fail();
  }

  String _word() {
    final start = _at;
    while (!_done && _isIdentifier(_text.codeUnitAt(_at))) {
      _at++;
    }
    return _text.substring(start, _at);
  }

  static bool _isIdentifier(int unit) =>
      (unit >= 0x30 && unit <= 0x39) ||
      (unit >= 0x41 && unit <= 0x5A) ||
      (unit >= 0x61 && unit <= 0x7A) ||
      unit == 0x5F ||
      (unit >= 0xC0 && !(unit >= 0x2000 && unit <= 0x206F) && unit != 0x3000 && unit != 0xFEFF);

  void _statement() {
    final start = _at;
    final word = _word();
    if (_direction == null) {
      if (word != 'flowchart' && word != 'graph') {
        // Another diagram type is named as such; anything else is not Mermaid.
        _at = start;
        var end = _at;
        while (end < _text.length && _text[end] != ' ') {
          end++;
        }
        final type = _text.substring(_at, end);
        if (type.endsWith('Diagram') || type.startsWith('stateDiagram') || _otherTypes.contains(type)) {
          _fail(MermaidReason.diagramType, type);
        }
        _fail();
      }
      _space();
      _direction = _directions[_word()] ?? _fail();
      _end();
      return;
    }
    final spaced = _done || _text[_at] == ' ' || _text[_at] == ';';
    if (spaced && _refusedStatements.contains(word)) _refuse(word);
    if (spaced && word == 'subgraph') return _subgraph();
    if (spaced && word == 'end') {
      if (_open == null) _fail();
      _open = null;
      _end();
      return;
    }
    if (spaced && word == 'direction') _refuse('direction');
    _at = start;
    _chain();
  }

  static const _otherTypes = {'gantt', 'pie', 'journey', 'gitGraph', 'mindmap', 'timeline', 'quadrantChart'};

  void _subgraph() {
    if (_open != null) _refuse('nested subgraph');
    _space();
    var id = _word();
    _space();
    var label = id;
    if (_take('[')) {
      if (id.isEmpty) _fail();
      label = _label(']');
    } else if (!_done && _text[_at] != ';') {
      // `subgraph Two words`: the title is also the name.
      final end = _text.indexOf(';', _at);
      final rest = _text.substring(_at, end < 0 ? _text.length : end);
      _at += rest.length;
      label = _checked('$id $rest'.trim(), maxFlowLabel);
      id = label;
    } else if (id.isEmpty) {
      _fail();
    }
    if (_groups.containsKey(id)) _fail();
    if (_groups.length == maxFlowGroups) _fail(MermaidReason.tooLarge);
    _groups[id] = _checked(label, maxFlowLabel);
    _open = id;
    _end();
  }

  /// `a --> b --> c`, or a single node.
  void _chain() {
    var from = _node();
    while (true) {
      _space();
      if (_done || _take(';')) return;
      final (kind, label) = _link();
      _space();
      final to = _node();
      if (_edges.length == maxFlowEdges) _fail(MermaidReason.tooLarge);
      _edges.add(FlowEdge(from: from, to: to, label: label, kind: kind));
      from = to;
    }
  }

  (FlowLink, String) _link() {
    FlowLink kind;
    var label = '';
    if (_take('-.->')) {
      kind = FlowLink.dotted;
    } else if (_take('==>')) {
      kind = FlowLink.thick;
    } else if (_take('-->')) {
      kind = FlowLink.arrow;
    } else if (_take('---')) {
      kind = FlowLink.line;
    } else if (_take('-- ')) {
      // `-- label -->`: the label runs to the first link that closes it.
      final arrow = _text.indexOf('-->', _at);
      final line = _text.indexOf('---', _at);
      final closesAsLine = line >= 0 && (arrow < 0 || line < arrow);
      final end = closesAsLine ? line : arrow;
      if (end < 0) _fail();
      label = _unquoted(_text.substring(_at, end).trim());
      _at = end + 3;
      kind = closesAsLine ? FlowLink.line : FlowLink.arrow;
    } else {
      _refuseSyntax();
    }
    // A longer or differently headed link would mean something this renderer does not draw.
    final next = _done ? '' : _text[_at];
    final head = kind == FlowLink.line && (next == 'o' || next == 'x');
    if (head || next != '' && '->.='.contains(next)) _refuse('link');
    _space();
    if (_take('|')) {
      final end = _text.indexOf('|', _at);
      if (end < 0 || label.isNotEmpty) _fail();
      label = _unquoted(_text.substring(_at, end).trim());
      _at = end + 1;
    }
    return (kind, label);
  }

  Never _refuseSyntax() {
    final rest = _text.substring(_at, _at + 3 > _text.length ? _text.length : _at + 3);
    if (rest.startsWith('&')) _refuse('&');
    if (rest.startsWith(':::')) _refuse(':::');
    if (rest.startsWith('--') ||
        rest.startsWith('-.') ||
        rest.startsWith('<') ||
        rest.startsWith('~~~') ||
        rest.startsWith('=')) {
      _refuse('link');
    }
    _fail();
  }

  String _node() {
    final id = _word();
    if (id.isEmpty || id == 'end' || id.length > 64) _fail();
    FlowShape? shape;
    var label = id;
    if (_take('((')) {
      shape = FlowShape.circle;
      label = _label('))');
    } else if (_take('([') || _take('[[') || _take('[(') || _take('{{') || _take('>')) {
      _refuse('node shape');
    } else if (_take('(')) {
      shape = FlowShape.rounded;
      label = _label(')');
    } else if (_take('[')) {
      shape = FlowShape.box;
      label = _label(']');
    } else if (_take('{')) {
      shape = FlowShape.diamond;
      label = _label('}');
    }
    if (_text.startsWith(':::', _at)) _refuse(':::');
    var node = _nodes[id];
    if (node == null) {
      if (_nodes.length == maxFlowNodes) _fail(MermaidReason.tooLarge);
      node = _nodes[id] = _Draft(id, FlowShape.box);
    }
    if (shape != null) {
      node.label = label;
      node.shape = shape;
    }
    final open = _open;
    if (open != null) {
      // A node drawn in two groups has no one place, so neither is guessed.
      if (node.group != null && node.group != open) _refuse('shared subgraph node');
      node.group = open;
    }
    return id;
  }

  String _label(String closer) {
    _space();
    if (_take('"')) {
      final end = _text.indexOf('"', _at);
      if (end < 0) _fail();
      final label = _checked(_text.substring(_at, end).trim(), maxFlowLabel);
      _at = end + 1;
      _space();
      if (!_take(closer)) _fail();
      return label;
    }
    final start = _at;
    while (!_done && !'[](){}|"'.contains(_text[_at])) {
      _at++;
    }
    final label = _text.substring(start, _at).trim();
    if (!_take(closer)) _fail();
    return _checked(label, maxFlowLabel);
  }

  String _unquoted(String label) {
    final quoted = label.length > 1 && label.startsWith('"') && label.endsWith('"');
    final text = quoted ? label.substring(1, label.length - 1) : label;
    if (!quoted && text.contains('"')) _fail();
    return _checked(text, maxFlowEdgeLabel);
  }

  /// Labels are drawn literally, so markup that Mermaid would interpret is refused, not shown as if it were text.
  String _checked(String label, int max) {
    if (label.trim().isEmpty) _fail();
    if (label.startsWith('`')) _refuse('markdown');
    for (var i = 0; i < label.length; i++) {
      final unit = label.codeUnitAt(i);
      final next = i + 1 < label.length ? label.codeUnitAt(i + 1) : 0;
      // `<b>`, `</b>` or `<!--`.
      if (unit == 0x3C && (next == 0x2F || next == 0x21 || (next | 0x20) >= 0x61 && (next | 0x20) <= 0x7A)) {
        _refuse('HTML');
      }
      if (unit == 0x23 && _isEntity(label, i + 1)) _refuse('entity');
      if (unit < 0x20 && unit != 0x09 || (unit >= 0x202A && unit <= 0x202E) || (unit >= 0x2066 && unit <= 0x2069)) {
        _fail();
      }
    }
    if (label.runes.length > max) _fail(MermaidReason.tooLarge);
    return label;
  }

  /// `#35;` or `#quot;`.
  static bool _isEntity(String label, int from) {
    for (var i = from; i < label.length && i < from + 12; i++) {
      final unit = label.codeUnitAt(i);
      if (unit == 0x3B) return i > from;
      if (!_isIdentifier(unit)) return false;
    }
    return false;
  }
}
