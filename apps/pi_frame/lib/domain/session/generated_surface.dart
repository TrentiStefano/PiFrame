import 'dart:convert';

import 'package:pi_frame_protocol/pi_frame_protocol.dart';

import 'session_state.dart';

/// Native surfaces are validated before they are presented.
/// Validate replayed history independently of the worker that wrote it.
final class GeneratedSurface {
  final String? surfaceId;
  final String title;
  final String alternative;
  final Map<String, SurfaceComponent> components;
  const GeneratedSurface._(this.surfaceId, this.title, this.alternative, this.components);

  static final _history = Expando<(GeneratedSurface?,)>();

  static GeneratedSurface? fromTool(ToolExecutionState tool) {
    if (tool.toolName != 'ui_render' || tool.isError || (!tool.isRunning && tool.output.isEmpty)) return null;
    if (tool.isRunning) return _decode(tool.args);
    return (_history[tool] ??= (_decode(tool.args),)).$1;
  }

  /// Display complete components from the tool arguments while Pi is writing the rest.
  static GeneratedSurface? preview(String raw) {
    if (raw.isEmpty || raw.length > _maxBytes) return null;
    try {
      return _decode(jsonDecode(raw));
    } on FormatException {
      final prefix = _completeComponentPrefix(raw);
      if (prefix == null) return null;
      try {
        return _decode(jsonDecode(prefix), incomplete: true);
      } on FormatException {
        return null;
      }
    }
  }

  static GeneratedSurface? _decode(Object? args, {bool incomplete = false}) {
    try {
      if (utf8.encode(jsonEncode(args)).length > _maxBytes) return null;
      final legacy = _legacy(args);
      final definition = SurfaceDefinition.parse(legacy ?? args);
      final nodes = definition.message.createSurface.components;
      final index = {for (final node in nodes) node.id: node};
      if (nodes.length != index.length) return null;
      final seen = <String>{};
      final visible = <String, SurfaceComponent>{};

      bool visit(String id, int depth) {
        if (depth > 20 || !seen.add(id)) throw const FormatException('Invalid component tree');
        final node = index[id];
        if (node == null) return false;
        final children = _children(node).toList();
        final available = [
          for (final child in children)
            if (visit(child, depth + 1)) child,
        ];
        if (available.length == children.length) {
          visible[id] = node;
        } else if (incomplete && available.isNotEmpty && node is SurfaceColumn) {
          visible[id] = SurfaceColumn.parse({'id': id, 'component': 'Column', 'children': available});
        }
        return visible.containsKey(id);
      }

      if (!visit('root', 1) || (!incomplete && visible.length != nodes.length)) return null;
      return GeneratedSurface._(
        legacy == null ? definition.message.createSurface.surfaceId : null,
        definition.title,
        definition.alternative,
        visible,
      );
    } on FormatException {
      return null;
    }
  }

  static Iterable<String> _children(SurfaceComponent node) => switch (node) {
    SurfaceColumn(:final children) => children,
    SurfaceDisclosure(:final child) => [child],
    SurfaceText() => const [],
  };

  /// Pi history from the four-field prototype is still readable.
  static Map<String, Object>? _legacy(Object? args) {
    if (args case {'title': String title, 'summary': String summary, 'label': String label, 'detail': String detail}) {
      if ((args as Map).length != 4 || summary.length > 1000 || detail.length > 1000) return null;
      return {
        'schemaVersion': 1,
        'title': title,
        'alternative': summary,
        'message': {
          'version': '1.0',
          'createSurface': {
            'surfaceId': 'legacy',
            'catalogId': 'piframe:1',
            'components': [
              {'id': 'root', 'component': 'Disclosure', 'label': label, 'child': 'detail'},
              {'id': 'detail', 'component': 'Text', 'text': detail},
            ],
          },
        },
      };
    }
    return null;
  }
}

const _maxBytes = 2 * 1024 * 1024;
final _componentList = RegExp(r'"components"\s*:\s*$');

/// Close the JSON at the last complete component. Strings and escapes can contain
/// delimiters, and unfinished component objects are never passed to the decoder.
String? _completeComponentPrefix(String raw) {
  final closers = <String>[];
  var inString = false;
  var escaped = false;
  var componentArray = false;
  var lastComponentEnd = -1;
  for (var i = 0; i < raw.length; i++) {
    final char = raw[i];
    if (inString) {
      if (!escaped && char == '"') inString = false;
      escaped = !escaped && char == r'\';
      continue;
    }
    switch (char) {
      case '"':
        inString = true;
      case '{':
        closers.add('}');
      case '[':
        if (closers.length == 3 && _componentList.hasMatch(raw.substring(0, i))) {
          componentArray = true;
        }
        closers.add(']');
      case '}' || ']':
        if (closers.isEmpty || closers.removeLast() != char) return null;
        if (componentArray && char == '}' && closers.length == 4) {
          lastComponentEnd = i + 1;
        }
        if (componentArray && closers.length == 3) componentArray = false;
    }
    if (closers.length > 10) return null;
  }
  if (lastComponentEnd < 0) return null;
  return raw.substring(0, lastComponentEnd) + ']}}}';
}
