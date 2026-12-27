import 'dart:convert';

import 'package:pi_frame_protocol/pi_frame_protocol.dart';

import 'generated_surface.dart';
import 'surface_review.dart';
import 'surface_submission.dart';

/// The most references one message carries, and the most bytes of one selection. The daemon holds the same bounds.
const maxSurfaceReferences = 4;
const maxReferenceSelectionBytes = 8 * 1024;

const _marker = 'PiFrame references: ';

/// What a reader selected, by component ID: a row ID for a table, a `(series, at, n)` record for a chart, a node ID
/// for a flowchart, a path for a file tree and a hunk header for a diff. Empty for the whole surface.
typedef SurfacePicks = Map<String, Set<Object>>;

/// The words PiFrame puts around a reference, in the app's language.
typedef ReferenceWording = ({
  String heading,
  String Function(String title, String? surfaceId, int revision, {required bool visual, required bool whole}) view,
  String Function(String table, String row, String cells) row,
  String Function(String chart, String series, String at, String value) point,
  String Function(String chart, String at, String value) slice,
  String Function(String diagram, String node) node,
  String Function(String path, String status) file,
  String Function(String path, String header) hunk,
});

/// One component's share of a selection, as the message carries it.
typedef ReferencePart = ({SurfaceComponent component, String kind, List<Map<String, Object?>> items});

/// A published revision, or what is selected in it, as staged in a composer.
final class SurfaceReference {
  const SurfaceReference._({
    required this.surfaceId,
    required this.identity,
    required this.revision,
    required this.toolCallId,
    required this.title,
    required this.visual,
    required this.picks,
    required this.parts,
    this.keptAt = 0,
  });

  /// Null for a view from before surface IDs.
  final String? surfaceId;
  final String identity;
  final int revision;
  final String toolCallId;
  final String title;
  final bool visual;
  final SurfacePicks picks;
  final List<ReferencePart> parts;

  /// The newest revision the reader saw when they chose to stay on [revision].
  final int keptAt;

  int get selectedCount => parts.fold(0, (count, part) => count + part.items.length);

  Map<String, Object?> get data => {
    'surfaceId': ?surfaceId,
    'revision': revision,
    'toolCallId': toolCallId,
    'title': title,
    'type': visual ? 'visual' : 'native',
    if (parts.isNotEmpty)
      'selection': [
        for (final part in parts) {'component': part.component.id, part.kind: part.items},
      ],
  };

  bool get tooLarge =>
      parts.isNotEmpty && utf8.encode(jsonEncode(data['selection'])).length > maxReferenceSelectionBytes;

  bool sameAs(SurfaceReference other) => jsonEncode(data) == jsonEncode(other.data);

  SurfaceReference keeping(int newest) => SurfaceReference._(
    surfaceId: surfaceId,
    identity: identity,
    revision: revision,
    toolCallId: toolCallId,
    title: title,
    visual: visual,
    picks: picks,
    parts: parts,
    keptAt: newest,
  );

  /// The same selection in [newer], with that revision's values. Null when it no longer holds all of it.
  SurfaceReference? movedTo(GeneratedSurface newer) => referenceSurface(newer, picks);

  /// The lines that describe this reference. Every word of the view in them is quoted.
  List<String> lines(ReferenceWording wording) {
    String quoted(Object? value) => quoteSurfaceText(value);
    return [
      wording.view(quoted(title), surfaceId, revision, visual: visual, whole: parts.isEmpty),
      for (final (:component, kind: _, :items) in parts)
        for (final item in items)
          ...switch (component) {
            SurfaceTable(:final columns) => [
              wording.row(
                quoted(component.id),
                quoted(item['id']),
                [
                  for (final (index, cell) in (item['cells']! as List).indexed)
                    '${quoted(columns[index].label)} = ${quoted(cell)}',
                ].join(', '),
              ),
            ],
            SurfaceChart(:final label) || SurfaceScatterChart(:final label) => [
              wording.point(quoted(label), quoted(item['series']), quoted(item['at']), quoted(item['value'])),
            ],
            SurfacePieChart(:final label) => [wording.slice(quoted(label), quoted(item['at']), quoted(item['value']))],
            SurfaceFlowchart(:final label) => [wording.node(quoted(label), quoted(item['label']))],
            SurfaceFileTree() => [wording.file(quoted(item['path']), quoted(item['status']))],
            SurfaceDiff(:final path) => [
              wording.hunk(quoted(path), quoted(item['header'])),
              for (final line in item['lines']! as List) '    ${quoted(line)}',
            ],
            _ => const <String>[],
          },
    ];
  }
}

/// The reference to [surface] with [picks], or null when this revision cannot be named or does not hold them all.
SurfaceReference? referenceSurface(GeneratedSurface surface, SurfacePicks picks) {
  final GeneratedSurface(:identity, :revision, :toolCallId) = surface;
  if (identity == null || revision == null || toolCallId == null) return null;
  final parts = <ReferencePart>[];
  for (final MapEntry(key: id, value: wanted) in picks.entries) {
    if (wanted.isEmpty) continue;
    final component = surface.components[id];
    if (component == null) return null;
    final found = _items(component, wanted);
    if (found == null || found.items.length != wanted.length) return null;
    parts.add((component: component, kind: found.kind, items: found.items));
  }
  return SurfaceReference._(
    surfaceId: surface.surfaceId,
    identity: identity,
    revision: revision,
    toolCallId: toolCallId,
    title: surface.title,
    visual: surface.visual != null || surface.deferred || surface.unsupportedSource != null,
    picks: {
      for (final MapEntry(:key, :value) in picks.entries)
        if (value.isNotEmpty) key: {...value},
    },
    parts: parts,
  );
}

/// What [component] holds of [wanted], in its own order. Null for a component nothing can be selected in.
({String kind, List<Map<String, Object?>> items})? _items(SurfaceComponent component, Set<Object> wanted) {
  switch (component) {
    case SurfaceTable(:final rows):
      return (
        kind: 'rows',
        items: [
          for (final row in rows)
            if (wanted.contains(row.id)) {'id': row.id, 'cells': row.cells},
        ],
      );
    case SurfaceChart(:final categories, :final series):
      // Categories may repeat, so a point is also told by which of its name it is.
      final nth = [
        for (final (index, category) in categories.indexed)
          categories.take(index).where((earlier) => earlier == category).length,
      ];
      return (
        kind: 'points',
        items: [
          for (final (index, category) in categories.indexed)
            for (final item in series)
              if (wanted.contains((item.label, category, nth[index])))
                {'series': item.label, 'at': category, 'value': item.values[index]},
        ],
      );
    case SurfacePieChart(:final slices):
      return (
        kind: 'points',
        items: [
          for (final slice in slices)
            if (wanted.contains((null, slice.label, 0))) {'series': null, 'at': slice.label, 'value': slice.value},
        ],
      );
    case SurfaceScatterChart(:final series):
      final seen = <Object>{};
      return (
        kind: 'points',
        items: [
          for (final item in series)
            for (final point in item.points)
              if (wanted.contains((item.label, point.x, point.y)) && seen.add((item.label, point.x, point.y)))
                {'series': item.label, 'at': point.x, 'value': point.y},
        ],
      );
    case SurfaceFlowchart(:final nodes):
      return (
        kind: 'nodes',
        items: [
          for (final node in nodes)
            if (wanted.contains(node.id)) {'id': node.id, 'label': node.label},
        ],
      );
    case SurfaceFileTree(:final files):
      return (
        kind: 'files',
        items: [
          for (final file in files)
            if (wanted.contains(file.path)) {'path': file.path, 'status': file.status},
        ],
      );
    case SurfaceDiff(:final diff):
      return (
        kind: 'hunks',
        items: [
          for (final hunk in splitDiffHunks(diff) ?? const <List<String>>[])
            if (wanted.contains(hunk.first)) {'header': hunk.first, 'lines': hunk.sublist(1)},
        ],
      );
    default:
      return null;
  }
}

/// [text] followed by the references, as it is shown before sending and as it is sent. The last line holds what
/// the daemon checks and what a client reads back.
String composeReferencedMessage(String text, List<SurfaceReference> references, ReferenceWording wording) {
  if (references.isEmpty) return text;
  final section = [wording.heading, for (final reference in references) ...reference.lines(wording)];
  final data = {
    'lines': section.length,
    'references': [for (final reference in references) reference.data],
  };
  return [
    if (text.isNotEmpty) ...[text, ''],
    ...section,
    '$_marker${guardSurfaceJson(jsonEncode(data))}',
  ].join('\n');
}

/// A reference as a sent message holds it.
typedef SentReference = ({
  String? surfaceId,
  int revision,
  String toolCallId,
  String title,
  int selected,
  List<String> lines,
});

/// A message without its reference section, and the references it carried. Other text is returned as it is.
({String text, List<SentReference> references}) readReferencedMessage(String message) {
  final none = (text: message, references: const <SentReference>[]);
  final end = message.lastIndexOf('\n');
  // Most messages carry none: do not decode them.
  if (end < 0 || !message.startsWith(_marker, end + 1)) return none;
  final Object? data;
  try {
    data = jsonDecode(message.substring(end + 1 + _marker.length));
  } on FormatException {
    return none;
  }
  if (data case {'lines': final int count, 'references': final List<dynamic> references}) {
    final lines = message.substring(0, end).split('\n');
    if (count < 1 || count > lines.length) return none;
    final section = lines.sublist(lines.length - count);
    // Each reference starts where a line is not indented under another's.
    final starts = [
      for (final (index, line) in section.indexed)
        if (line.startsWith('- ')) index,
    ];
    if (starts.length != references.length) return none;
    final sent = <SentReference>[];
    for (final (index, reference) in references.indexed) {
      if (reference case {
        'revision': final int revision,
        'toolCallId': final String call,
        'title': final String title,
      }) {
        sent.add((
          surfaceId: reference['surfaceId'] as String?,
          revision: revision,
          toolCallId: call,
          title: title,
          selected: switch (reference['selection']) {
            final List<dynamic> parts => parts.fold(
              0,
              (total, part) =>
                  total +
                  (part is Map ? part.values.whereType<List<dynamic>>().fold(0, (n, items) => n + items.length) : 0),
            ),
            _ => 0,
          },
          lines: section.sublist(starts[index], index + 1 < starts.length ? starts[index + 1] : section.length),
        ));
      } else {
        return none;
      }
    }
    return (text: lines.sublist(0, lines.length - count).join('\n').trimRight(), references: sent);
  }
  return none;
}
