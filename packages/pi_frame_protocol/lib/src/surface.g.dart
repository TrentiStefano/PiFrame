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
    {'component': 'TextField'} => SurfaceTextField.parse(value),
    {'component': 'Checkbox'} => SurfaceCheckbox.parse(value),
    {'component': 'Switch'} => SurfaceSwitch.parse(value),
    {'component': 'Select'} => SurfaceSelect.parse(value),
    {'component': 'MultiSelect'} => SurfaceMultiSelect.parse(value),
    {'component': 'Slider'} => SurfaceSlider.parse(value),
    {'component': 'DatePicker'} => SurfaceDatePicker.parse(value),
    {'component': 'TimePicker'} => SurfaceTimePicker.parse(value),
    {'component': 'Button'} => SurfaceButton.parse(value),
    {'component': 'ButtonGroup'} => SurfaceButtonGroup.parse(value),
    {'component': 'Chart'} => SurfaceChart.parse(value),
    {'component': 'PieChart'} => SurfacePieChart.parse(value),
    {'component': 'ScatterChart'} => SurfaceScatterChart.parse(value),
    {'component': 'FileTree'} => SurfaceFileTree.parse(value),
    {'component': 'FileReference'} => SurfaceFileReference.parse(value),
    {'component': 'Diff'} => SurfaceDiff.parse(value),
    {'component': 'Checklist'} => SurfaceChecklist.parse(value),
    {'component': 'Flowchart'} => SurfaceFlowchart.parse(value),
    {'component': 'Timeline'} => SurfaceTimeline.parse(value),
    {'component': 'Mermaid'} => SurfaceMermaid.parse(value),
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

final class SurfaceTextField implements SurfaceComponent {
  @override
  final String id;
  final String component;
  final String label;
  final String value;
  final bool required;
  final int maxLength;
  final bool disabled;

  const SurfaceTextField._(
    this.id,
    this.component,
    this.label,
    this.value,
    this.required,
    this.maxLength,
    this.disabled,
  );

  static SurfaceTextField parse(Object? value) {
    final map = _object(value, 7);
    return SurfaceTextField._(
      _string(map['id'], 1, 64, r'^[a-zA-Z][a-zA-Z0-9_-]*$'),
      _literal(map['component'], 'TextField'),
      _string(map['label'], 1, 120, r'\S'),
      _string(map['value'], 0, 2000, r'[\s\S]*'),
      _boolean(map['required']),
      _number(map['maxLength'], 1, 2000, integer: true).toInt(),
      _boolean(map['disabled']),
    );
  }
}

final class SurfaceCheckbox implements SurfaceComponent {
  @override
  final String id;
  final String component;
  final String label;
  final bool value;
  final bool disabled;

  const SurfaceCheckbox._(this.id, this.component, this.label, this.value, this.disabled);

  static SurfaceCheckbox parse(Object? value) {
    final map = _object(value, 5);
    return SurfaceCheckbox._(
      _string(map['id'], 1, 64, r'^[a-zA-Z][a-zA-Z0-9_-]*$'),
      _literal(map['component'], 'Checkbox'),
      _string(map['label'], 1, 120, r'\S'),
      _boolean(map['value']),
      _boolean(map['disabled']),
    );
  }
}

final class SurfaceSwitch implements SurfaceComponent {
  @override
  final String id;
  final String component;
  final String label;
  final bool value;
  final bool disabled;

  const SurfaceSwitch._(this.id, this.component, this.label, this.value, this.disabled);

  static SurfaceSwitch parse(Object? value) {
    final map = _object(value, 5);
    return SurfaceSwitch._(
      _string(map['id'], 1, 64, r'^[a-zA-Z][a-zA-Z0-9_-]*$'),
      _literal(map['component'], 'Switch'),
      _string(map['label'], 1, 120, r'\S'),
      _boolean(map['value']),
      _boolean(map['disabled']),
    );
  }
}

final class SurfaceSelect implements SurfaceComponent {
  @override
  final String id;
  final String component;
  final String label;
  final String value;
  final List<SurfaceOption> options;
  final bool disabled;

  const SurfaceSelect._(this.id, this.component, this.label, this.value, this.options, this.disabled);

  static SurfaceSelect parse(Object? value) {
    final map = _object(value, 6);
    return SurfaceSelect._(
      _string(map['id'], 1, 64, r'^[a-zA-Z][a-zA-Z0-9_-]*$'),
      _literal(map['component'], 'Select'),
      _string(map['label'], 1, 120, r'\S'),
      _string(map['value'], 1, 64, r'^[a-zA-Z][a-zA-Z0-9_-]*$'),
      _list(map['options'], 1, 16, (item) => SurfaceOption.parse(item)),
      _boolean(map['disabled']),
    );
  }
}

final class SurfaceOption {
  final String value;
  final String label;

  const SurfaceOption._(this.value, this.label);

  static SurfaceOption parse(Object? value) {
    final map = _object(value, 2);
    return SurfaceOption._(
      _string(map['value'], 1, 64, r'^[a-zA-Z][a-zA-Z0-9_-]*$'),
      _string(map['label'], 1, 120, r'\S'),
    );
  }
}

final class SurfaceMultiSelect implements SurfaceComponent {
  @override
  final String id;
  final String component;
  final String label;
  final List<String> value;
  final List<SurfaceOption> options;
  final bool disabled;

  const SurfaceMultiSelect._(this.id, this.component, this.label, this.value, this.options, this.disabled);

  static SurfaceMultiSelect parse(Object? value) {
    final map = _object(value, 6);
    return SurfaceMultiSelect._(
      _string(map['id'], 1, 64, r'^[a-zA-Z][a-zA-Z0-9_-]*$'),
      _literal(map['component'], 'MultiSelect'),
      _string(map['label'], 1, 120, r'\S'),
      _list(map['value'], 0, 16, (item) => _string(item, 1, 64, r'^[a-zA-Z][a-zA-Z0-9_-]*$')),
      _list(map['options'], 1, 16, (item) => SurfaceOption.parse(item)),
      _boolean(map['disabled']),
    );
  }
}

final class SurfaceSlider implements SurfaceComponent {
  @override
  final String id;
  final String component;
  final String label;
  final int value;
  final int min;
  final int max;
  final bool disabled;

  const SurfaceSlider._(this.id, this.component, this.label, this.value, this.min, this.max, this.disabled);

  static SurfaceSlider parse(Object? value) {
    final map = _object(value, 7);
    return SurfaceSlider._(
      _string(map['id'], 1, 64, r'^[a-zA-Z][a-zA-Z0-9_-]*$'),
      _literal(map['component'], 'Slider'),
      _string(map['label'], 1, 120, r'\S'),
      _number(map['value'], -1000, 1000, integer: true).toInt(),
      _number(map['min'], -1000, 1000, integer: true).toInt(),
      _number(map['max'], -1000, 1000, integer: true).toInt(),
      _boolean(map['disabled']),
    );
  }
}

final class SurfaceDatePicker implements SurfaceComponent {
  @override
  final String id;
  final String component;
  final String label;
  final String value;
  final bool disabled;

  const SurfaceDatePicker._(this.id, this.component, this.label, this.value, this.disabled);

  static SurfaceDatePicker parse(Object? value) {
    final map = _object(value, 5);
    return SurfaceDatePicker._(
      _string(map['id'], 1, 64, r'^[a-zA-Z][a-zA-Z0-9_-]*$'),
      _literal(map['component'], 'DatePicker'),
      _string(map['label'], 1, 120, r'\S'),
      _string(map['value'], 10, 10, r'^(19[0-9]{2}|20[0-9]{2}|2100)-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])$'),
      _boolean(map['disabled']),
    );
  }
}

final class SurfaceTimePicker implements SurfaceComponent {
  @override
  final String id;
  final String component;
  final String label;
  final String value;
  final bool disabled;

  const SurfaceTimePicker._(this.id, this.component, this.label, this.value, this.disabled);

  static SurfaceTimePicker parse(Object? value) {
    final map = _object(value, 5);
    return SurfaceTimePicker._(
      _string(map['id'], 1, 64, r'^[a-zA-Z][a-zA-Z0-9_-]*$'),
      _literal(map['component'], 'TimePicker'),
      _string(map['label'], 1, 120, r'\S'),
      _string(map['value'], 5, 5, r'^([01][0-9]|2[0-3]):[0-5][0-9]$'),
      _boolean(map['disabled']),
    );
  }
}

final class SurfaceButton implements SurfaceComponent {
  @override
  final String id;
  final String component;
  final String label;
  final Object? action;
  final bool disabled;

  const SurfaceButton._(this.id, this.component, this.label, this.action, this.disabled);

  static SurfaceButton parse(Object? value) {
    final map = _object(value, 5);
    return SurfaceButton._(
      _string(map['id'], 1, 64, r'^[a-zA-Z][a-zA-Z0-9_-]*$'),
      _literal(map['component'], 'Button'),
      _string(map['label'], 1, 120, r'\S'),
      _choice(map['action'], [
        (value) => _literal(value, 'validate'),
        (value) => _literal(value, 'reset'),
        (value) => SurfaceSubmit.parse(value),
      ]),
      _boolean(map['disabled']),
    );
  }
}

final class SurfaceSubmit {
  final String type;
  final String intent;

  const SurfaceSubmit._(this.type, this.intent);

  static SurfaceSubmit parse(Object? value) {
    final map = _object(value, 2);
    return SurfaceSubmit._(_literal(map['type'], 'submit'), _string(map['intent'], 1, 500, r'\S'));
  }
}

final class SurfaceButtonGroup implements SurfaceComponent {
  @override
  final String id;
  final String component;
  final List<String> children;

  const SurfaceButtonGroup._(this.id, this.component, this.children);

  static SurfaceButtonGroup parse(Object? value) {
    final map = _object(value, 3);
    return SurfaceButtonGroup._(
      _string(map['id'], 1, 64, r'^[a-zA-Z][a-zA-Z0-9_-]*$'),
      _literal(map['component'], 'ButtonGroup'),
      _list(map['children'], 1, 8, (item) => _string(item, 1, 64, r'^[a-zA-Z][a-zA-Z0-9_-]*$')),
    );
  }
}

final class SurfaceChart implements SurfaceComponent {
  @override
  final String id;
  final String component;
  final String kind;
  final bool stacked;
  final String label;
  final String xLabel;
  final String yLabel;
  final List<String> categories;
  final List<SurfaceChartSeries> series;

  const SurfaceChart._(
    this.id,
    this.component,
    this.kind,
    this.stacked,
    this.label,
    this.xLabel,
    this.yLabel,
    this.categories,
    this.series,
  );

  static SurfaceChart parse(Object? value) {
    final map = _object(value, 9);
    return SurfaceChart._(
      _string(map['id'], 1, 64, r'^[a-zA-Z][a-zA-Z0-9_-]*$'),
      _literal(map['component'], 'Chart'),
      _string(map['kind'], 3, 4, r'^(line|bar|area)$'),
      _boolean(map['stacked']),
      _string(map['label'], 1, 120, r'\S'),
      _string(map['xLabel'], 0, 80, r''),
      _string(map['yLabel'], 0, 80, r''),
      _list(map['categories'], 0, 100, (item) => _string(item, 1, 80, r'\S')),
      _list(map['series'], 1, 6, (item) => SurfaceChartSeries.parse(item)),
    );
  }
}

final class SurfaceChartSeries {
  final String label;
  final List<Object?> values;

  const SurfaceChartSeries._(this.label, this.values);

  static SurfaceChartSeries parse(Object? value) {
    final map = _object(value, 2);
    return SurfaceChartSeries._(
      _string(map['label'], 1, 80, r'\S'),
      _list(
        map['values'],
        0,
        100,
        (item) => _choice(item, [
          (value) => _number(value, -1000000000000000, 1000000000000000),
          (value) => _literal(value, null),
        ]),
      ),
    );
  }
}

final class SurfacePieChart implements SurfaceComponent {
  @override
  final String id;
  final String component;
  final String kind;
  final String label;
  final List<SurfaceChartSlice> slices;

  const SurfacePieChart._(this.id, this.component, this.kind, this.label, this.slices);

  static SurfacePieChart parse(Object? value) {
    final map = _object(value, 5);
    return SurfacePieChart._(
      _string(map['id'], 1, 64, r'^[a-zA-Z][a-zA-Z0-9_-]*$'),
      _literal(map['component'], 'PieChart'),
      _string(map['kind'], 3, 5, r'^(pie|donut)$'),
      _string(map['label'], 1, 120, r'\S'),
      _list(map['slices'], 0, 8, (item) => SurfaceChartSlice.parse(item)),
    );
  }
}

final class SurfaceChartSlice {
  final String label;
  final num value;

  const SurfaceChartSlice._(this.label, this.value);

  static SurfaceChartSlice parse(Object? value) {
    final map = _object(value, 2);
    return SurfaceChartSlice._(_string(map['label'], 1, 80, r'\S'), _number(map['value'], 0, 1000000000000000));
  }
}

final class SurfaceScatterChart implements SurfaceComponent {
  @override
  final String id;
  final String component;
  final String label;
  final String xLabel;
  final String yLabel;
  final List<SurfaceScatterSeries> series;

  const SurfaceScatterChart._(this.id, this.component, this.label, this.xLabel, this.yLabel, this.series);

  static SurfaceScatterChart parse(Object? value) {
    final map = _object(value, 6);
    return SurfaceScatterChart._(
      _string(map['id'], 1, 64, r'^[a-zA-Z][a-zA-Z0-9_-]*$'),
      _literal(map['component'], 'ScatterChart'),
      _string(map['label'], 1, 120, r'\S'),
      _string(map['xLabel'], 0, 80, r''),
      _string(map['yLabel'], 0, 80, r''),
      _list(map['series'], 1, 6, (item) => SurfaceScatterSeries.parse(item)),
    );
  }
}

final class SurfaceScatterSeries {
  final String label;
  final List<SurfacePoint> points;

  const SurfaceScatterSeries._(this.label, this.points);

  static SurfaceScatterSeries parse(Object? value) {
    final map = _object(value, 2);
    return SurfaceScatterSeries._(
      _string(map['label'], 1, 80, r'\S'),
      _list(map['points'], 0, 200, (item) => SurfacePoint.parse(item)),
    );
  }
}

final class SurfacePoint {
  final num x;
  final num y;

  const SurfacePoint._(this.x, this.y);

  static SurfacePoint parse(Object? value) {
    final map = _object(value, 2);
    return SurfacePoint._(
      _number(map['x'], -1000000000000000, 1000000000000000),
      _number(map['y'], -1000000000000000, 1000000000000000),
    );
  }
}

final class SurfaceFileTree implements SurfaceComponent {
  @override
  final String id;
  final String component;
  final String label;
  final List<SurfaceTreeFile> files;

  const SurfaceFileTree._(this.id, this.component, this.label, this.files);

  static SurfaceFileTree parse(Object? value) {
    final map = _object(value, 4);
    return SurfaceFileTree._(
      _string(map['id'], 1, 64, r'^[a-zA-Z][a-zA-Z0-9_-]*$'),
      _literal(map['component'], 'FileTree'),
      _string(map['label'], 1, 120, r'\S'),
      _list(map['files'], 1, 200, (item) => SurfaceTreeFile.parse(item)),
    );
  }
}

final class SurfaceTreeFile {
  final String path;
  final String status;

  const SurfaceTreeFile._(this.path, this.status);

  static SurfaceTreeFile parse(Object? value) {
    final map = _object(value, 2);
    return SurfaceTreeFile._(
      _string(
        map['path'],
        1,
        512,
        r'^(?!/)(?!.*(^|/)\.{1,2}(/|$))(?!.*//)(?!.*/$)[^\\:\u0000-\u001f\u007f-\u009f\u061c\u200b-\u200f\u2028-\u202e\u2060-\u2069\ufeff]+$',
      ),
      _string(map['status'], 5, 9, r'^(added|modified|deleted|renamed|unchanged)$'),
    );
  }
}

final class SurfaceFileReference implements SurfaceComponent {
  @override
  final String id;
  final String component;
  final String label;
  final String path;

  const SurfaceFileReference._(this.id, this.component, this.label, this.path);

  static SurfaceFileReference parse(Object? value) {
    final map = _object(value, 4);
    return SurfaceFileReference._(
      _string(map['id'], 1, 64, r'^[a-zA-Z][a-zA-Z0-9_-]*$'),
      _literal(map['component'], 'FileReference'),
      _string(map['label'], 1, 120, r'\S'),
      _string(
        map['path'],
        1,
        512,
        r'^(?!/)(?!.*(^|/)\.{1,2}(/|$))(?!.*//)(?!.*/$)[^\\:\u0000-\u001f\u007f-\u009f\u061c\u200b-\u200f\u2028-\u202e\u2060-\u2069\ufeff]+$',
      ),
    );
  }
}

final class SurfaceDiff implements SurfaceComponent {
  @override
  final String id;
  final String component;
  final String path;
  final String diff;
  final bool truncated;

  const SurfaceDiff._(this.id, this.component, this.path, this.diff, this.truncated);

  static SurfaceDiff parse(Object? value) {
    final map = _object(value, 5);
    return SurfaceDiff._(
      _string(map['id'], 1, 64, r'^[a-zA-Z][a-zA-Z0-9_-]*$'),
      _literal(map['component'], 'Diff'),
      _string(
        map['path'],
        1,
        512,
        r'^(?!/)(?!.*(^|/)\.{1,2}(/|$))(?!.*//)(?!.*/$)[^\\:\u0000-\u001f\u007f-\u009f\u061c\u200b-\u200f\u2028-\u202e\u2060-\u2069\ufeff]+$',
      ),
      _string(map['diff'], 1, 65536, r'^[^\u0000\u202a-\u202e\u2066-\u2069]*$'),
      _boolean(map['truncated']),
    );
  }
}

final class SurfaceChecklist implements SurfaceComponent {
  @override
  final String id;
  final String component;
  final String label;
  final List<String> value;
  final List<SurfaceOption> options;
  final bool disabled;

  const SurfaceChecklist._(this.id, this.component, this.label, this.value, this.options, this.disabled);

  static SurfaceChecklist parse(Object? value) {
    final map = _object(value, 6);
    return SurfaceChecklist._(
      _string(map['id'], 1, 64, r'^[a-zA-Z][a-zA-Z0-9_-]*$'),
      _literal(map['component'], 'Checklist'),
      _string(map['label'], 1, 120, r'\S'),
      _list(map['value'], 0, 50, (item) => _string(item, 1, 64, r'^[a-zA-Z][a-zA-Z0-9_-]*$')),
      _list(map['options'], 1, 50, (item) => SurfaceOption.parse(item)),
      _boolean(map['disabled']),
    );
  }
}

final class SurfaceFlowchart implements SurfaceComponent {
  @override
  final String id;
  final String component;
  final String label;
  final String summary;
  final String direction;
  final List<SurfaceFlowNode> nodes;
  final List<SurfaceFlowEdge> edges;
  final List<SurfaceFlowGroup> groups;

  const SurfaceFlowchart._(
    this.id,
    this.component,
    this.label,
    this.summary,
    this.direction,
    this.nodes,
    this.edges,
    this.groups,
  );

  static SurfaceFlowchart parse(Object? value) {
    final map = _object(value, 8);
    return SurfaceFlowchart._(
      _string(map['id'], 1, 64, r'^[a-zA-Z][a-zA-Z0-9_-]*$'),
      _literal(map['component'], 'Flowchart'),
      _string(map['label'], 1, 120, r'\S'),
      _string(map['summary'], 1, 1000, r'\S'),
      _string(map['direction'], 2, 2, r'^(TB|BT|LR|RL)$'),
      _list(map['nodes'], 1, 60, (item) => SurfaceFlowNode.parse(item)),
      _list(map['edges'], 0, 120, (item) => SurfaceFlowEdge.parse(item)),
      _list(map['groups'], 0, 8, (item) => SurfaceFlowGroup.parse(item)),
    );
  }
}

final class SurfaceFlowNode {
  final String id;
  final String label;
  final String detail;
  final String shape;

  const SurfaceFlowNode._(this.id, this.label, this.detail, this.shape);

  static SurfaceFlowNode parse(Object? value) {
    final map = _object(value, 4);
    return SurfaceFlowNode._(
      _string(map['id'], 1, 64, r'^[a-zA-Z][a-zA-Z0-9_-]*$'),
      _string(
        map['label'],
        1,
        120,
        r'^(?=.*\S)[^\u0000-\u001f\u007f-\u009f\u061c\u200b\u200e\u200f\u2028-\u202e\u2060-\u2069\ufeff]+$',
      ),
      _string(map['detail'], 0, 500, r'^[^\u0000\u202a-\u202e\u2066-\u2069]*$'),
      _string(map['shape'], 3, 7, r'^(box|rounded|diamond|circle)$'),
    );
  }
}

final class SurfaceFlowEdge {
  final String from;
  final String to;
  final String label;
  final String kind;

  const SurfaceFlowEdge._(this.from, this.to, this.label, this.kind);

  static SurfaceFlowEdge parse(Object? value) {
    final map = _object(value, 4);
    return SurfaceFlowEdge._(
      _string(map['from'], 1, 64, r'^[a-zA-Z][a-zA-Z0-9_-]*$'),
      _string(map['to'], 1, 64, r'^[a-zA-Z][a-zA-Z0-9_-]*$'),
      _string(
        map['label'],
        0,
        60,
        r'^[^\u0000-\u001f\u007f-\u009f\u061c\u200b\u200e\u200f\u2028-\u202e\u2060-\u2069\ufeff]*$',
      ),
      _string(map['kind'], 4, 6, r'^(arrow|line|dotted|thick)$'),
    );
  }
}

final class SurfaceFlowGroup {
  final String id;
  final String label;
  final List<String> nodes;

  const SurfaceFlowGroup._(this.id, this.label, this.nodes);

  static SurfaceFlowGroup parse(Object? value) {
    final map = _object(value, 3);
    return SurfaceFlowGroup._(
      _string(map['id'], 1, 64, r'^[a-zA-Z][a-zA-Z0-9_-]*$'),
      _string(
        map['label'],
        1,
        120,
        r'^(?=.*\S)[^\u0000-\u001f\u007f-\u009f\u061c\u200b\u200e\u200f\u2028-\u202e\u2060-\u2069\ufeff]+$',
      ),
      _list(map['nodes'], 1, 60, (item) => _string(item, 1, 64, r'^[a-zA-Z][a-zA-Z0-9_-]*$')),
    );
  }
}

final class SurfaceTimeline implements SurfaceComponent {
  @override
  final String id;
  final String component;
  final String label;
  final String summary;
  final List<SurfaceTimelineEntry> entries;

  const SurfaceTimeline._(this.id, this.component, this.label, this.summary, this.entries);

  static SurfaceTimeline parse(Object? value) {
    final map = _object(value, 5);
    return SurfaceTimeline._(
      _string(map['id'], 1, 64, r'^[a-zA-Z][a-zA-Z0-9_-]*$'),
      _literal(map['component'], 'Timeline'),
      _string(map['label'], 1, 120, r'\S'),
      _string(map['summary'], 1, 1000, r'\S'),
      _list(map['entries'], 1, 50, (item) => SurfaceTimelineEntry.parse(item)),
    );
  }
}

final class SurfaceTimelineEntry {
  final String time;
  final String title;
  final String detail;
  final String status;

  const SurfaceTimelineEntry._(this.time, this.title, this.detail, this.status);

  static SurfaceTimelineEntry parse(Object? value) {
    final map = _object(value, 4);
    return SurfaceTimelineEntry._(
      _string(
        map['time'],
        1,
        60,
        r'^(?=.*\S)[^\u0000-\u001f\u007f-\u009f\u061c\u200b\u200e\u200f\u2028-\u202e\u2060-\u2069\ufeff]+$',
      ),
      _string(
        map['title'],
        1,
        120,
        r'^(?=.*\S)[^\u0000-\u001f\u007f-\u009f\u061c\u200b\u200e\u200f\u2028-\u202e\u2060-\u2069\ufeff]+$',
      ),
      _string(map['detail'], 0, 500, r'^[^\u0000\u202a-\u202e\u2066-\u2069]*$'),
      _string(map['status'], 4, 8, r'^(none|done|current|upcoming|problem)$'),
    );
  }
}

final class SurfaceMermaid implements SurfaceComponent {
  @override
  final String id;
  final String component;
  final String label;
  final String summary;
  final String source;

  const SurfaceMermaid._(this.id, this.component, this.label, this.summary, this.source);

  static SurfaceMermaid parse(Object? value) {
    final map = _object(value, 5);
    return SurfaceMermaid._(
      _string(map['id'], 1, 64, r'^[a-zA-Z][a-zA-Z0-9_-]*$'),
      _literal(map['component'], 'Mermaid'),
      _string(map['label'], 1, 120, r'\S'),
      _string(map['summary'], 1, 1000, r'\S'),
      _string(map['source'], 1, 8000, r'^[^\u0000\u202a-\u202e\u2066-\u2069]*$'),
    );
  }
}
