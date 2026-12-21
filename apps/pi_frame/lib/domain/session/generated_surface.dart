import 'dart:convert';

import 'package:pi_frame_protocol/pi_frame_protocol.dart';

import 'session_state.dart';

/// Only completed, valid tools are presented outside the tool timeline.
/// Validate replayed history independently of the worker that wrote it.
final class GeneratedSurface {
  final String title;
  final String alternative;
  final Map<String, SurfaceComponent> components;
  const GeneratedSurface._(this.title, this.alternative, this.components);

  static GeneratedSurface? fromTool(ToolExecutionState tool) {
    if (tool.toolName != 'ui_render' || tool.isRunning || tool.isError || tool.output.isEmpty) return null;
    final args = tool.args;
    try {
      final definition = SurfaceDefinition.parse(_legacy(args) ?? args);
      final nodes = definition.message.createSurface.components;
      final index = {for (final node in nodes) node.id: node};
      if (nodes.length != index.length) return null;
      final seen = <String>{};
      bool visit(String id, int depth) {
        if (depth > 20 || !seen.add(id)) return false;
        return switch (index[id]) {
          SurfaceColumn(:final children) => children.every((child) => visit(child, depth + 1)),
          SurfaceDisclosure(:final child) => visit(child, depth + 1),
          SurfaceText() => true,
          null => false,
        };
      }

      if (!visit('root', 1) || seen.length != nodes.length || utf8.encode(jsonEncode(args)).length > 2 * 1024 * 1024) {
        return null;
      }
      return GeneratedSurface._(definition.title, definition.alternative, index);
    } on FormatException {
      return null;
    }
  }

  /// Pi history from the four-field prototype is still readable.
  static Map<String, Object>? _legacy(Map<String, dynamic> args) {
    if (args case {'title': String title, 'summary': String summary, 'label': String label, 'detail': String detail}) {
      if (args.length != 4 || summary.length > 1000 || detail.length > 1000) return null;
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
