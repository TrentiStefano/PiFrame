import 'dart:convert';

import 'generated_surface.dart';
import 'surface_visual.dart';

/// A revision a reader saved from an edited definition (PCP spec "Saving an edited surface"). The daemon keeps it
/// and names it without its definition; it belongs to no message of the transcript.
final class SurfaceEditRef {
  const SurfaceEditRef({
    required this.surfaceId,
    required this.revision,
    required this.toolCallId,
    required this.title,
    required this.alternative,
  });

  final String surfaceId;
  final int revision;

  /// Stands where a tool call id names a published revision.
  final String toolCallId;
  final String title;
  final String alternative;

  static SurfaceEditRef? fromJson(Object? json) => switch (json) {
    {
      'surfaceId': final String surfaceId,
      'revision': final num revision,
      'toolCallId': final String toolCallId,
      'title': final String title,
      'alternative': final String alternative,
    } =>
      SurfaceEditRef(
        surfaceId: surfaceId,
        revision: revision.toInt(),
        toolCallId: toolCallId,
        title: title,
        alternative: alternative,
      ),
    _ => null,
  };

  static List<SurfaceEditRef> listFromJson(Object? json) => [
    if (json is List<dynamic>)
      for (final item in json) ?fromJson(item),
  ];

  /// The revision as something to show: its definition is fetched when it is.
  GeneratedSurface get surface => GeneratedSurface.saved(
    surfaceId: surfaceId,
    title: title,
    alternative: alternative,
    revision: revision,
    toolCallId: toolCallId,
  );
}

/// Whether the revision a call id names is one a reader saved.
bool isSavedSurfaceEdit(String? toolCallId) => toolCallId?.startsWith('edit_') ?? false;

/// The most of an edited source that one message to Pi carries, in UTF-8 bytes.
const maxSurfaceEditMessageBytes = 32 * 1024;

/// The largest definition a client can send the daemon: a command stays within one PCP frame.
const maxSurfaceEditCommandBytes = 3900 * 1024;

const _maxNativeBytes = 2 * 1024 * 1024;
const _encoder = JsonEncoder.withIndent('  ');

/// The two texts an edit holds. A native definition is one, [source]; a custom visual is its program and its data.
typedef SurfaceSourceTexts = ({String source, String? data});

SurfaceSourceTexts surfaceSourceTexts(Map<String, dynamic> definition) => switch (definition['visual']) {
  final Map<dynamic, dynamic> visual => (source: '${visual['source']}', data: _encoder.convert(visual['data'])),
  _ => (source: _encoder.convert(definition), data: null),
};

/// Which text a problem is in.
enum SurfaceSourceField { definition, program, data }

sealed class SurfaceSourceProblem {
  const SurfaceSourceProblem();
}

/// JSON that does not parse, with the place.
final class SurfaceSyntaxProblem extends SurfaceSourceProblem {
  const SurfaceSyntaxProblem(this.field, this.line, this.column, this.reason);

  final SurfaceSourceField field;
  final int line;
  final int column;
  final String reason;
}

final class SurfaceNotAnObject extends SurfaceSourceProblem {
  const SurfaceNotAnObject(this.field);

  final SurfaceSourceField field;
}

/// Over a byte limit of the schema, or of what a command can carry.
final class SurfaceTooLarge extends SurfaceSourceProblem {
  const SurfaceTooLarge(this.field, this.limitBytes);

  final SurfaceSourceField field;
  final int limitBytes;
}

/// What the daemon's rules found, in its words: they name the component and the property.
final class SurfaceRuleProblem extends SurfaceSourceProblem {
  const SurfaceRuleProblem(this.message);

  final String message;
}

/// The rules pass but this version of PiFrame cannot draw it.
final class SurfaceUndrawable extends SurfaceSourceProblem {
  const SurfaceUndrawable();
}

/// The definition the texts stand for, based on [base], or what is wrong with them before any rule is asked.
({Map<String, dynamic>? definition, SurfaceSourceProblem? problem}) composeSurfaceDefinition(
  Map<String, dynamic> base,
  SurfaceSourceTexts texts,
) {
  ({Map<String, dynamic>? definition, SurfaceSourceProblem? problem}) fail(SurfaceSourceProblem problem) =>
      (definition: null, problem: problem);
  final custom = base['visual'] is Map;
  final field = custom ? SurfaceSourceField.data : SurfaceSourceField.definition;
  final json = custom ? texts.data! : texts.source;
  if (custom && utf8.encode(texts.source).length > maxVisualSourceBytes) {
    return fail(const SurfaceTooLarge(SurfaceSourceField.program, maxVisualSourceBytes));
  }
  final Object? decoded;
  try {
    decoded = jsonDecode(json);
  } on FormatException catch (error) {
    final before = json.substring(0, (error.offset ?? json.length).clamp(0, json.length));
    final line = '\n'.allMatches(before).length + 1;
    return fail(SurfaceSyntaxProblem(field, line, before.length - before.lastIndexOf('\n'), error.message));
  }
  if (decoded is! Map<String, dynamic>) return fail(SurfaceNotAnObject(field));
  final limit = custom ? maxVisualDataBytes : _maxNativeBytes;
  if (utf8.encode(jsonEncode(decoded)).length > limit) return fail(SurfaceTooLarge(field, limit));
  final definition = custom
      ? {
          ...base,
          'visual': {...base['visual'] as Map<String, dynamic>, 'source': texts.source, 'data': decoded},
        }
      : decoded;
  if (utf8.encode(jsonEncode(definition)).length > maxSurfaceEditCommandBytes) {
    return fail(SurfaceTooLarge(field, maxSurfaceEditCommandBytes));
  }
  return (definition: definition, problem: null);
}

/// The surface a definition that is not published draws, under an identity of its own.
GeneratedSurface? draftSurface(Map<String, dynamic> definition, {required int revision, required String key}) {
  final surface = GeneratedSurface.ofDefinition(definition, revision: revision, toolCallId: key);
  return surface == null || (surface.components.isEmpty && surface.visual == null) ? null : surface;
}

/// The message that asks Pi to take up an edit. Control and direction-changing characters are escaped, so that the
/// confirmation shows what is sent.
String composeSurfaceEditMessage({
  required String heading,
  required String programLabel,
  required String dataLabel,
  required SurfaceSourceTexts texts,
}) {
  String shown(String value) => value.replaceAllMapped(
    RegExp('[\u0000-\u0008\u000B-\u001F\u007F-\u009F\u200B-\u200F\u2028-\u202E\u2060-\u2069\uFEFF]'),
    (match) => '\\u${match[0]!.codeUnitAt(0).toRadixString(16).padLeft(4, '0')}',
  );
  String block(String value, String language) {
    var fence = '```';
    while (value.contains(fence)) {
      fence += '`';
    }
    return '$fence$language\n${shown(value)}\n$fence';
  }

  return [
    // It names the view by the title the model gave it.
    shown(heading),
    if (texts.data case final data?) ...[
      programLabel,
      block(texts.source, 'javascript'),
      dataLabel,
      block(data, 'json'),
    ] else
      block(texts.source, 'json'),
  ].join('\n');
}
