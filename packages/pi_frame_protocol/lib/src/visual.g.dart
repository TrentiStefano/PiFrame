// Generated from visual.schema.json by pnpm run codegen.
part of 'surface.dart';

final class SurfaceVisualDefinition {
  final int schemaVersion;
  final String title;
  final String alternative;
  final SurfaceVisual visual;

  const SurfaceVisualDefinition._(this.schemaVersion, this.title, this.alternative, this.visual);

  static SurfaceVisualDefinition parse(Object? value) {
    final map = _object(value, 4);
    return SurfaceVisualDefinition._(
      _literal(map['schemaVersion'], 1),
      _string(map['title'], 1, 120, r'\S'),
      _string(map['alternative'], 1, 1000, r'\S'),
      SurfaceVisual.parse(map['visual']),
    );
  }
}

final class SurfaceVisual {
  final String surfaceId;
  final String kind;
  final String source;
  final Map<String, dynamic> data;
  final List<String> libraries;

  const SurfaceVisual._(this.surfaceId, this.kind, this.source, this.data, this.libraries);

  static SurfaceVisual parse(Object? value) {
    final map = _object(value, 4 + _present(value, 'libraries'));
    return SurfaceVisual._(
      _string(map['surfaceId'], 1, 64, r'^[a-zA-Z][a-zA-Z0-9_-]*$'),
      _choice(map['kind'], [(value) => _literal(value, 'canvas'), (value) => _literal(value, 'document')]),
      _string(map['source'], 1, 1048576, r'\S'),
      _json(map['data']),
      map.containsKey('libraries')
          ? _list(
              map['libraries'],
              0,
              5,
              (item) => _choice(item, [
                (value) => _literal(value, 'd3'),
                (value) => _literal(value, 'chartjs'),
                (value) => _literal(value, 'mermaid'),
                (value) => _literal(value, 'three'),
                (value) => _literal(value, 'katex'),
              ]),
            )
          : const [],
    );
  }
}
