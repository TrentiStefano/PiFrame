import 'dart:convert';
import 'dart:typed_data';

import 'package:pi_frame_protocol/pi_frame_protocol.dart';

import 'session_state.dart';
import 'surface_chart.dart';
import 'surface_diagram.dart';
import 'surface_review.dart';
import 'surface_visual.dart';

/// Native surfaces are validated before they are presented.
/// Validate replayed history independently of the worker that wrote it.
final class GeneratedSurface {
  final String? surfaceId;
  final String title;
  final String alternative;

  /// Empty for a saved revision this version cannot draw: only its title and summary are shown.
  final Map<String, SurfaceComponent> components;

  /// The program of a custom visual, which has no [components].
  final SurfaceVisualPayload? visual;

  /// The history named this revision without its definition: the daemon is asked for it when it is shown.
  final bool deferred;

  /// The program of a visual this version cannot run, to read.
  final String? unsupportedSource;

  /// The saved definition as the daemon sent it, for a published revision that is here in full: what a copy or an
  /// export holds and an edit starts from. Never changed.
  final Map<String, dynamic>? definition;

  /// The immutable revision and the call that published it, to name them in a request.
  /// Both are null while the call is still being written.
  final int? revision;
  final String? toolCallId;

  /// Names the surface across its revisions. The prototype had no surface ID, so its call stands in.
  String? get identity => surfaceId ?? toolCallId;

  const GeneratedSurface._(
    this.surfaceId,
    this.title,
    this.alternative,
    this.components, {
    this.revision,
    this.toolCallId,
    this.visual,
    this.deferred = false,
    this.unsupportedSource,
    this.definition,
  });

  /// A revision named without its definition, which the daemon is asked for when it is shown.
  factory GeneratedSurface.saved({
    required String surfaceId,
    required String title,
    required String alternative,
    required int revision,
    required String toolCallId,
  }) => GeneratedSurface._(
    surfaceId,
    title,
    alternative,
    const {},
    revision: revision,
    toolCallId: toolCallId,
    deferred: true,
  );

  /// A complete definition decoded as a published revision is, under [toolCallId].
  static GeneratedSurface? ofDefinition(
    Map<String, dynamic> definition, {
    required int revision,
    required String toolCallId,
  }) => fromTool(
    ToolExecutionState(
      toolCallId: toolCallId,
      toolName: definition['visual'] is Map ? _visualTool : 'ui_render',
      args: definition,
      output: '${definition['title']}',
      surfaceRevision: revision,
    ),
  );

  /// The tools whose successful results publish a surface revision.
  static bool isSurfaceTool(String name) => name == 'ui_render' || name == 'ui_update' || name == _visualTool;

  static const _visualTool = 'ui_visualize';

  /// Whether the transcript leaves out this call's own tool row. A visual being published never lists its source.
  static bool hidesToolRow(ToolExecutionState tool) =>
      (tool.isRunning && (tool.toolName == _visualTool || _editsVisual(tool.args))) || fromTool(tool) != null;

  static bool _editsVisual(Map<String, dynamic> args) => args.containsKey('edits') || args.containsKey('visualData');

  static final _history = Expando<(GeneratedSurface?,)>();

  static GeneratedSurface? fromTool(ToolExecutionState tool) {
    if (!isSurfaceTool(tool.toolName) || tool.isError || (!tool.isRunning && tool.output.isEmpty)) return null;
    // A visual is shown only as the complete definition a successful call published and numbered. ui_update
    // publishes one too, when it edits a visual.
    if (tool.toolName == _visualTool || tool.args['visual'] is Map) {
      if (tool.isRunning || tool.surfaceRevision == null) return null;
      return (_history[tool] ??= (_saved(tool, _decodeVisual),)).$1;
    }
    if (tool.isRunning) return _decode(tool.args);
    return (_history[tool] ??= (_saved(tool, _decode),)).$1;
  }

  /// A published revision is never dropped from its answer: what cannot be drawn keeps its saved summary.
  static GeneratedSurface? _saved(ToolExecutionState tool, GeneratedSurface? Function(Object?) decode) =>
      (decode(tool.args) ?? (tool.surfaceRevision == null ? null : _summary(tool.args)))?._published(tool);

  static GeneratedSurface? _summary(Map<String, dynamic> args) {
    if (args case {'schemaVersion': int _, 'title': String title, 'alternative': String alternative}) {
      final surfaceId = switch (args) {
        {'message': {'createSurface': {'surfaceId': String id}}} => id,
        {'visual': {'surfaceId': String id}} => id,
        _ => null,
      };
      final source = switch (args) {
        {'visual': {'source': String source}} when source.length <= maxVisualSourceBytes => source,
        _ => null,
      };
      return GeneratedSurface._(
        surfaceId,
        title,
        alternative,
        const {},
        deferred: args['deferred'] == true,
        unsupportedSource: source,
      );
    }
    return null;
  }

  static GeneratedSurface? _decodeVisual(Object? args) {
    final decoded = decodeSurfaceVisual(args);
    if (decoded == null) return null;
    final (:definition, :payload) = decoded;
    return GeneratedSurface._(
      definition.visual.surfaceId,
      definition.title,
      definition.alternative,
      const {},
      visual: payload,
    );
  }

  GeneratedSurface _published(ToolExecutionState tool) => GeneratedSurface._(
    surfaceId,
    title,
    alternative,
    components,
    // Calls saved before revisions were numbered are first revisions.
    revision: tool.surfaceRevision ?? 1,
    toolCallId: tool.toolCallId,
    visual: visual,
    deferred: deferred,
    unsupportedSource: unsupportedSource,
    definition: components.isEmpty && visual == null ? null : tool.args,
  );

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
    // A program is published only by ui_visualize, and its size is not the native bound.
    if (args case {'visual': _}) return null;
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
        if (node case SurfaceImage(:final png) when !_isSafePng(png)) {
          throw const FormatException('Invalid surface image');
        }
        _validateFormComponent(node, index);
        if (node is SurfaceTable && !_validTable(node)) {
          throw const FormatException('Invalid surface table');
        }
        if (!isValidSurfaceDiagram(node)) {
          throw const FormatException('Invalid surface diagram');
        }
        if (!isValidSurfaceReview(node)) {
          throw const FormatException('Invalid surface review');
        }
        if (!isValidSurfaceChart(node)) {
          throw const FormatException('Invalid surface chart');
        }
        final children = _children(node).toList();
        final available = [
          for (final child in children)
            if (visit(child, depth + 1)) child,
        ];
        if (available.length == children.length) {
          visible[id] = node;
        } else if (incomplete && available.isNotEmpty) {
          final kind = switch (node) {
            SurfaceColumn() => 'Column',
            SurfaceRow() => 'Row',
            SurfaceGrid() => 'Grid',
            _ => null,
          };
          if (kind != null) {
            visible[id] = SurfaceComponent.parse({'id': id, 'component': kind, 'children': available});
          }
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
    SurfaceColumn(:final children) || SurfaceRow(:final children) || SurfaceGrid(:final children) => children,
    SurfaceButtonGroup(:final children) => children,
    SurfaceDisclosure(:final child) || SurfaceCard(:final child) => [child],
    SurfaceTabs(:final tabs) => tabs.map((tab) => tab.child),
    SurfaceAccordion(:final items) => items.map((item) => item.child),
    SurfaceText() ||
    SurfaceButton() ||
    SurfaceTextField() ||
    SurfaceCheckbox() ||
    SurfaceSwitch() ||
    SurfaceSelect() ||
    SurfaceMultiSelect() ||
    SurfaceSlider() ||
    SurfaceDatePicker() ||
    SurfaceTimePicker() ||
    SurfaceMarkdown() ||
    SurfaceCodeBlock() ||
    SurfaceBadge() ||
    SurfaceIcon() ||
    SurfaceDivider() ||
    SurfaceImage() ||
    SurfaceTable() ||
    SurfaceStatistic() ||
    SurfaceProgress() ||
    SurfaceChart() ||
    SurfacePieChart() ||
    SurfaceScatterChart() ||
    SurfaceFileTree() ||
    SurfaceFlowchart() ||
    SurfaceTimeline() ||
    SurfaceMermaid() ||
    SurfaceFileReference() ||
    SurfaceDiff() ||
    SurfaceChecklist() => const [],
  };

  static void _validateFormComponent(SurfaceComponent node, Map<String, SurfaceComponent> index) {
    switch (node) {
      case SurfaceButtonGroup(:final children):
        if (children.any((child) => index.containsKey(child) && index[child] is! SurfaceButton)) {
          throw const FormatException('ButtonGroup children must be Buttons');
        }
      case SurfaceTextField(:final value, :final maxLength) when value.runes.length > maxLength:
        throw const FormatException('TextField exceeds maxLength');
      case SurfaceSelect(:final options, :final value):
        _validateOptions(options, [value]);
      case SurfaceMultiSelect(:final options, :final value) || SurfaceChecklist(:final options, :final value):
        _validateOptions(options, value);
      case SurfaceSlider(:final min, :final max, :final value) when min >= max || value < min || value > max:
        throw const FormatException('Invalid slider range');
      case SurfaceDatePicker(:final value):
        if (DateTime.parse('${value}T00:00:00Z').toIso8601String().substring(0, 10) != value) {
          throw const FormatException('Invalid calendar date');
        }
      default:
        break;
    }
  }

  static void _validateOptions(List<SurfaceOption> options, List<String> selected) {
    final values = options.map((option) => option.value).toSet();
    if (values.length != options.length ||
        selected.toSet().length != selected.length ||
        !selected.every(values.contains)) {
      throw const FormatException('Invalid selection options');
    }
  }

  static bool _validTable(SurfaceTable table) {
    if (table.columns.any((column) => column.total && column.kind != 'number')) return false;
    final ids = <String>{};
    for (final row in table.rows) {
      if (!ids.add(row.id) || row.cells.length > table.columns.length) return false;
      for (final (index, cell) in row.cells.indexed) {
        final valid = switch (table.columns[index].kind) {
          'text' => cell is String,
          'number' => cell is num,
          'boolean' => cell is bool,
          _ => false,
        };
        if (cell != null && !valid) return false;
      }
    }
    return true;
  }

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
  return '${raw.substring(0, lastComponentEnd)}]}}}';
}

bool _isSafePng(String png) {
  final bytes = base64Decode(png);
  if (base64Encode(bytes) != png || bytes.length < 45) return false;
  final data = ByteData.sublistView(bytes);
  String kindAt(int offset) => String.fromCharCodes(bytes, offset, offset + 4);
  if (data.getUint32(8) != 13 || kindAt(12) != 'IHDR') return false;
  final width = data.getUint32(16);
  final height = data.getUint32(20);
  if (width < 1 || height < 1 || width > 512 || height > 512) return false;

  // Match the worker's static PNG subset before handing bytes to the codec.
  const allowedMetadata = {'PLTE', 'tRNS', 'sRGB', 'gAMA', 'cHRM', 'pHYs', 'sBIT', 'bKGD'};
  var hasImageData = false;
  var offset = 33;
  while (offset + 12 <= bytes.length) {
    final length = data.getUint32(offset);
    final kind = kindAt(offset + 4);
    offset += 12 + length;
    if (offset > bytes.length) break;
    if (kind == 'IEND' && length == 0 && offset == bytes.length && hasImageData) return true;
    if (kind == 'IDAT') {
      hasImageData = true;
    } else if (!allowedMetadata.contains(kind)) {
      break;
    }
  }
  return false;
}
