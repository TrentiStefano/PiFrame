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
    {'component': 'Row'} => SurfaceRow.parse(value),
    {'component': 'Grid'} => SurfaceGrid.parse(value),
    {'component': 'Card'} => SurfaceCard.parse(value),
    {'component': 'Divider'} => SurfaceDivider.parse(value),
    {'component': 'Tabs'} => SurfaceTabs.parse(value),
    {'component': 'Accordion'} => SurfaceAccordion.parse(value),
    {'component': 'Markdown'} => SurfaceMarkdown.parse(value),
    {'component': 'CodeBlock'} => SurfaceCodeBlock.parse(value),
    {'component': 'Badge'} => SurfaceBadge.parse(value),
    {'component': 'Icon'} => SurfaceIcon.parse(value),
    {'component': 'Image'} => SurfaceImage.parse(value),
    {'component': 'Table'} => SurfaceTable.parse(value),
    {'component': 'Statistic'} => SurfaceStatistic.parse(value),
    {'component': 'Progress'} => SurfaceProgress.parse(value),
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

final class SurfaceRow implements SurfaceComponent {
  @override
  final String id;
  final String component;
  final List<String> children;

  const SurfaceRow._(this.id, this.component, this.children);

  static SurfaceRow parse(Object? value) {
    final map = _object(value, 3);
    return SurfaceRow._(
      _string(map['id'], 1, 64, r'^[a-zA-Z][a-zA-Z0-9_-]*$'),
      _literal(map['component'], 'Row'),
      _list(map['children'], 1, 200, (item) => _string(item, 1, 64, r'^[a-zA-Z][a-zA-Z0-9_-]*$')),
    );
  }
}

final class SurfaceGrid implements SurfaceComponent {
  @override
  final String id;
  final String component;
  final List<String> children;

  const SurfaceGrid._(this.id, this.component, this.children);

  static SurfaceGrid parse(Object? value) {
    final map = _object(value, 3);
    return SurfaceGrid._(
      _string(map['id'], 1, 64, r'^[a-zA-Z][a-zA-Z0-9_-]*$'),
      _literal(map['component'], 'Grid'),
      _list(map['children'], 1, 200, (item) => _string(item, 1, 64, r'^[a-zA-Z][a-zA-Z0-9_-]*$')),
    );
  }
}

final class SurfaceCard implements SurfaceComponent {
  @override
  final String id;
  final String component;
  final String child;

  const SurfaceCard._(this.id, this.component, this.child);

  static SurfaceCard parse(Object? value) {
    final map = _object(value, 3);
    return SurfaceCard._(
      _string(map['id'], 1, 64, r'^[a-zA-Z][a-zA-Z0-9_-]*$'),
      _literal(map['component'], 'Card'),
      _string(map['child'], 1, 64, r'^[a-zA-Z][a-zA-Z0-9_-]*$'),
    );
  }
}

final class SurfaceDivider implements SurfaceComponent {
  @override
  final String id;
  final String component;

  const SurfaceDivider._(this.id, this.component);

  static SurfaceDivider parse(Object? value) {
    final map = _object(value, 2);
    return SurfaceDivider._(
      _string(map['id'], 1, 64, r'^[a-zA-Z][a-zA-Z0-9_-]*$'),
      _literal(map['component'], 'Divider'),
    );
  }
}

final class SurfaceTabs implements SurfaceComponent {
  @override
  final String id;
  final String component;
  final List<SurfaceSection> tabs;

  const SurfaceTabs._(this.id, this.component, this.tabs);

  static SurfaceTabs parse(Object? value) {
    final map = _object(value, 3);
    return SurfaceTabs._(
      _string(map['id'], 1, 64, r'^[a-zA-Z][a-zA-Z0-9_-]*$'),
      _literal(map['component'], 'Tabs'),
      _list(map['tabs'], 1, 12, (item) => SurfaceSection.parse(item)),
    );
  }
}

final class SurfaceSection {
  final String label;
  final String child;

  const SurfaceSection._(this.label, this.child);

  static SurfaceSection parse(Object? value) {
    final map = _object(value, 2);
    return SurfaceSection._(
      _string(map['label'], 1, 120, r'\S'),
      _string(map['child'], 1, 64, r'^[a-zA-Z][a-zA-Z0-9_-]*$'),
    );
  }
}

final class SurfaceAccordion implements SurfaceComponent {
  @override
  final String id;
  final String component;
  final List<SurfaceSection> items;

  const SurfaceAccordion._(this.id, this.component, this.items);

  static SurfaceAccordion parse(Object? value) {
    final map = _object(value, 3);
    return SurfaceAccordion._(
      _string(map['id'], 1, 64, r'^[a-zA-Z][a-zA-Z0-9_-]*$'),
      _literal(map['component'], 'Accordion'),
      _list(map['items'], 1, 12, (item) => SurfaceSection.parse(item)),
    );
  }
}

final class SurfaceMarkdown implements SurfaceComponent {
  @override
  final String id;
  final String component;
  final String text;

  const SurfaceMarkdown._(this.id, this.component, this.text);

  static SurfaceMarkdown parse(Object? value) {
    final map = _object(value, 3);
    return SurfaceMarkdown._(
      _string(map['id'], 1, 64, r'^[a-zA-Z][a-zA-Z0-9_-]*$'),
      _literal(map['component'], 'Markdown'),
      _string(map['text'], 1, 16384, r'\S'),
    );
  }
}

final class SurfaceCodeBlock implements SurfaceComponent {
  @override
  final String id;
  final String component;
  final String code;
  final String language;

  const SurfaceCodeBlock._(this.id, this.component, this.code, this.language);

  static SurfaceCodeBlock parse(Object? value) {
    final map = _object(value, 4);
    return SurfaceCodeBlock._(
      _string(map['id'], 1, 64, r'^[a-zA-Z][a-zA-Z0-9_-]*$'),
      _literal(map['component'], 'CodeBlock'),
      _string(map['code'], 1, 16384, r'\S'),
      _string(map['language'], 1, 24, r'^[a-zA-Z0-9_+#-]+$'),
    );
  }
}

final class SurfaceBadge implements SurfaceComponent {
  @override
  final String id;
  final String component;
  final String text;
  final String tone;

  const SurfaceBadge._(this.id, this.component, this.text, this.tone);

  static SurfaceBadge parse(Object? value) {
    final map = _object(value, 4);
    return SurfaceBadge._(
      _string(map['id'], 1, 64, r'^[a-zA-Z][a-zA-Z0-9_-]*$'),
      _literal(map['component'], 'Badge'),
      _string(map['text'], 1, 120, r'\S'),
      _string(map['tone'], 1, 7, r'^(neutral|info|success|warning|danger)$'),
    );
  }
}

final class SurfaceIcon implements SurfaceComponent {
  @override
  final String id;
  final String component;
  final String name;
  final String label;

  const SurfaceIcon._(this.id, this.component, this.name, this.label);

  static SurfaceIcon parse(Object? value) {
    final map = _object(value, 4);
    return SurfaceIcon._(
      _string(map['id'], 1, 64, r'^[a-zA-Z][a-zA-Z0-9_-]*$'),
      _literal(map['component'], 'Icon'),
      _string(map['name'], 1, 9, r'^(info|warning|check|file|folder|branch)$'),
      _string(map['label'], 1, 120, r'\S'),
    );
  }
}

final class SurfaceImage implements SurfaceComponent {
  @override
  final String id;
  final String component;
  final String png;
  final String alt;

  const SurfaceImage._(this.id, this.component, this.png, this.alt);

  static SurfaceImage parse(Object? value) {
    final map = _object(value, 4);
    return SurfaceImage._(
      _string(map['id'], 1, 64, r'^[a-zA-Z][a-zA-Z0-9_-]*$'),
      _literal(map['component'], 'Image'),
      _string(map['png'], 12, 65536, r'^iVBORw0KGgo[A-Za-z0-9+/]*={0,2}$'),
      _string(map['alt'], 1, 120, r'\S'),
    );
  }
}

final class SurfaceTable implements SurfaceComponent {
  @override
  final String id;
  final String component;
  final List<SurfaceTableColumn> columns;
  final List<SurfaceTableRow> rows;

  const SurfaceTable._(this.id, this.component, this.columns, this.rows);

  static SurfaceTable parse(Object? value) {
    final map = _object(value, 4);
    return SurfaceTable._(
      _string(map['id'], 1, 64, r'^[a-zA-Z][a-zA-Z0-9_-]*$'),
      _literal(map['component'], 'Table'),
      _list(map['columns'], 1, 16, (item) => SurfaceTableColumn.parse(item)),
      _list(map['rows'], 0, 200, (item) => SurfaceTableRow.parse(item)),
    );
  }
}

final class SurfaceTableColumn {
  final String label;
  final String kind;
  final bool total;

  const SurfaceTableColumn._(this.label, this.kind, this.total);

  static SurfaceTableColumn parse(Object? value) {
    final map = _object(value, 3);
    return SurfaceTableColumn._(
      _string(map['label'], 1, 120, r'\S'),
      _string(map['kind'], 4, 7, r'^(text|number|boolean)$'),
      _boolean(map['total']),
    );
  }
}

final class SurfaceTableRow {
  final String id;
  final List<Object?> cells;

  const SurfaceTableRow._(this.id, this.cells);

  static SurfaceTableRow parse(Object? value) {
    final map = _object(value, 2);
    return SurfaceTableRow._(
      _string(map['id'], 1, 64, r'^[a-zA-Z][a-zA-Z0-9_-]*$'),
      _list(
        map['cells'],
        0,
        16,
        (item) => _choice(item, [
          (value) => _string(value, 0, 256, r''),
          (value) => _number(value, -1000000000000000, 1000000000000000),
          (value) => _boolean(value),
          (value) => _literal(value, null),
        ]),
      ),
    );
  }
}

final class SurfaceStatistic implements SurfaceComponent {
  @override
  final String id;
  final String component;
  final String label;
  final String value;

  const SurfaceStatistic._(this.id, this.component, this.label, this.value);

  static SurfaceStatistic parse(Object? value) {
    final map = _object(value, 4);
    return SurfaceStatistic._(
      _string(map['id'], 1, 64, r'^[a-zA-Z][a-zA-Z0-9_-]*$'),
      _literal(map['component'], 'Statistic'),
      _string(map['label'], 1, 120, r'\S'),
      _string(map['value'], 1, 120, r'\S'),
    );
  }
}

final class SurfaceProgress implements SurfaceComponent {
  @override
  final String id;
  final String component;
  final String label;
  final num value;

  const SurfaceProgress._(this.id, this.component, this.label, this.value);

  static SurfaceProgress parse(Object? value) {
    final map = _object(value, 4);
    return SurfaceProgress._(
      _string(map['id'], 1, 64, r'^[a-zA-Z][a-zA-Z0-9_-]*$'),
      _literal(map['component'], 'Progress'),
      _string(map['label'], 1, 120, r'\S'),
      _number(map['value'], 0, 1),
    );
  }
}
