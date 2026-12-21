// Generated from surface.schema.json by pnpm run codegen.
part of 'surface.dart';

final class SurfaceDefinition {
  final int schemaVersion;
  final String title;
  final String alternative;
  final SurfaceMessage message;

  const SurfaceDefinition._(this.schemaVersion, this.title, this.alternative, this.message);

  static SurfaceDefinition parse(Object? value) {
    final map = _object(value, 4);
    return SurfaceDefinition._(
      _literal(map['schemaVersion'], 1),
      _string(map['title'], 1, 120, r'\S'),
      _string(map['alternative'], 1, 1000, r'\S'),
      SurfaceMessage.parse(map['message']),
    );
  }
}

final class SurfaceMessage {
  final String version;
  final SurfaceCreation createSurface;

  const SurfaceMessage._(this.version, this.createSurface);

  static SurfaceMessage parse(Object? value) {
    final map = _object(value, 2);
    return SurfaceMessage._(_literal(map['version'], '1.0'), SurfaceCreation.parse(map['createSurface']));
  }
}

final class SurfaceCreation {
  final String surfaceId;
  final String catalogId;
  final List<SurfaceComponent> components;

  const SurfaceCreation._(this.surfaceId, this.catalogId, this.components);

  static SurfaceCreation parse(Object? value) {
    final map = _object(value, 3);
    return SurfaceCreation._(
      _string(map['surfaceId'], 1, 64, r'^[a-zA-Z][a-zA-Z0-9_-]*$'),
      _literal(map['catalogId'], 'piframe:1'),
      _list(map['components'], 1, 200, (item) => SurfaceComponent.parse(item)),
    );
  }
}

sealed class SurfaceComponent {
  String get id;

  static SurfaceComponent parse(Object? value) => switch (value) {
    {'component': 'Column'} => SurfaceColumn.parse(value),
    {'component': 'Text'} => SurfaceText.parse(value),
    {'component': 'Disclosure'} => SurfaceDisclosure.parse(value),
    _ => throw const FormatException('Unknown component'),
  };
}

final class SurfaceColumn implements SurfaceComponent {
  @override
  final String id;
  final String component;
  final List<String> children;

  const SurfaceColumn._(this.id, this.component, this.children);

  static SurfaceColumn parse(Object? value) {
    final map = _object(value, 3);
    return SurfaceColumn._(
      _string(map['id'], 1, 64, r'^[a-zA-Z][a-zA-Z0-9_-]*$'),
      _literal(map['component'], 'Column'),
      _list(map['children'], 1, 200, (item) => _string(item, 1, 64, r'^[a-zA-Z][a-zA-Z0-9_-]*$')),
    );
  }
}

final class SurfaceText implements SurfaceComponent {
  @override
  final String id;
  final String component;
  final String text;

  const SurfaceText._(this.id, this.component, this.text);

  static SurfaceText parse(Object? value) {
    final map = _object(value, 3);
    return SurfaceText._(
      _string(map['id'], 1, 64, r'^[a-zA-Z][a-zA-Z0-9_-]*$'),
      _literal(map['component'], 'Text'),
      _string(map['text'], 1, 16384, r'\S'),
    );
  }
}

final class SurfaceDisclosure implements SurfaceComponent {
  @override
  final String id;
  final String component;
  final String label;
  final String child;

  const SurfaceDisclosure._(this.id, this.component, this.label, this.child);

  static SurfaceDisclosure parse(Object? value) {
    final map = _object(value, 4);
    return SurfaceDisclosure._(
      _string(map['id'], 1, 64, r'^[a-zA-Z][a-zA-Z0-9_-]*$'),
      _literal(map['component'], 'Disclosure'),
      _string(map['label'], 1, 120, r'\S'),
      _string(map['child'], 1, 64, r'^[a-zA-Z][a-zA-Z0-9_-]*$'),
    );
  }
}
