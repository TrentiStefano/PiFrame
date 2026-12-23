import 'dart:convert';

import 'package:pi_frame_protocol/pi_frame_protocol.dart';

/// A script for an `OffscreenCanvas` in a worker, or a complete HTML document.
enum VisualKind { canvas, document }

/// The libraries PiFrame ships for a visual to name: a closed list, with no address and no version of the model's.
enum VisualLibrary {
  d3('D3'),
  chartjs('Chart.js'),
  mermaid('Mermaid', needsDocument: true),
  three('Three.js'),
  katex('KaTeX', needsDocument: true);

  const VisualLibrary(this.label, {this.needsDocument = false});

  final String label;

  /// It measures text and builds elements, so a canvas worker, which has no document, cannot run it.
  final bool needsDocument;
}

const maxVisualSourceBytes = 1024 * 1024;
const maxVisualDataBytes = 2 * 1024 * 1024;
const _maxVisualDataDepth = 32;

/// The model-written program of a custom visual and the values it may see. It is untrusted text: only a verified
/// sandbox backend may ever run it.
final class SurfaceVisualPayload {
  const SurfaceVisualPayload(this.kind, this.source, this.data, {this.libraries = const []});

  final VisualKind kind;
  final String source;
  final Map<String, dynamic> data;
  final List<VisualLibrary> libraries;
}

/// Checks a `ui_visualize` definition, independently of the worker that wrote it. Null shows the fallback.
({SurfaceVisualDefinition definition, SurfaceVisualPayload payload})? decodeSurfaceVisual(Object? args) {
  try {
    final definition = SurfaceVisualDefinition.parse(args);
    final SurfaceVisual(:kind, :source, :data, :libraries) = definition.visual;
    if (libraries.toSet().length != libraries.length) return null;
    if (source.length > maxVisualSourceBytes || utf8.encode(source).length > maxVisualSourceBytes) return null;
    // NUL and unpaired surrogates are not text.
    if (source.runes.any((rune) => rune == 0 || (rune >= 0xD800 && rune <= 0xDFFF))) return null;
    if (!_shallow(data) || utf8.encode(jsonEncode(data)).length > maxVisualDataBytes) return null;
    final payload = SurfaceVisualPayload(
      VisualKind.values.byName(kind),
      source,
      data,
      libraries: [for (final name in libraries) VisualLibrary.values.byName(name)],
    );
    return (definition: definition, payload: payload);
  } on FormatException {
    return null;
  }
}

/// Walks without recursion, so that hostile nesting cannot exhaust the stack before it is refused.
bool _shallow(Object? data) {
  final pending = [(data, 1)];
  while (pending.isNotEmpty) {
    final (value, depth) = pending.removeLast();
    final children = switch (value) {
      Map<Object?, Object?>() => value.values,
      List<Object?>() => value,
      _ => null,
    };
    if (children == null) continue;
    if (depth > _maxVisualDataDepth) return false;
    pending.addAll([for (final child in children) (child, depth + 1)]);
  }
  return true;
}
