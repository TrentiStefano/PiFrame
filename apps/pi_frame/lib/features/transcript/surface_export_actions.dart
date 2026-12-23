import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame_protocol/pi_frame_protocol.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import '../../data/language/language_settings.dart';
import '../../data/language/strings_transcript.dart';
import '../../data/platform/export_clipboard.dart';
import '../../data/platform/file_save_service.dart';
import '../../domain/session/generated_surface.dart';
import '../../domain/session/surface_chart.dart';
import '../../domain/session/surface_diagram.dart';
import '../../domain/session/surface_export.dart';
import '../../domain/session/surface_flow_layout.dart';
import '../../domain/session/surface_mermaid.dart';
import '../../ui/frame_dialog.dart';
import '../../ui/frame_focus.dart';
import '../../ui/frame_snack_bar.dart';
import 'native_surface_deferred.dart';
import 'native_surface_diagram.dart';
import 'native_surface_table.dart';
import 'native_surface_view_state.dart';
import 'surface_actions.dart';
import 'surface_export_drawing.dart';
import 'surface_visual_picture.dart';

/// A part of a surface that can be copied or saved in one form: a chart, table or diagram, or the whole surface.
class _Part<T> {
  const _Part(this.name, this.make, {this.state});

  final String name;

  /// Which of its values the reader gets, in words, where that needs saying.
  final String? state;

  /// Makes what is copied or saved, when it is asked for.
  final T Function(SurfaceDrawingStyle style) make;
}

typedef _Picture = Future<Uint8List> Function();

/// What a surface offers, per form. An empty list leaves the entry out.
class _Exports {
  final images = <_Part<_Picture>>[];
  final drawings = <_Part<String>>[];
  final tables = <_Part<List<List<Object?>>>>[];
}

const _png = 'image/png';
const _svg = 'image/svg+xml';
const _csv = 'text/csv';
const _json = 'application/json';

/// The copy and export entries of a surface's menu.
List<SurfaceAction> surfaceExportActions(WidgetRef ref, SurfaceActionTarget target) {
  var surface = target.surface;
  final revision = surface.deferred && surface.toolCallId != null && surface.revision != null
      ? (sessionId: target.sessionId, toolCallId: surface.toolCallId!, revision: surface.revision!)
      : null;
  if (revision != null) {
    final loaded = ref.watch(deferredSurfaceProvider(revision)).valueOrNull;
    if (loaded != null && !loaded.deferred) surface = loaded;
  }
  final strings = ref.watch(appStringsProvider);
  final clipboard = ref.watch(exportClipboardProvider);

  if (surface.deferred) {
    // Only its source is known to apply before it is here.
    if (revision == null) return const [];
    Future<GeneratedSurface?> load(ScaffoldMessengerState? messenger, ProviderContainer container) async {
      _tell(messenger, strings.surfaceExportLoading);
      final provider = deferredSurfaceProvider(revision);
      if (container.read(provider).hasValue && container.read(provider).value == null) container.invalidate(provider);
      final held = container.listen(provider, (_, _) {});
      try {
        final loaded = await container.read(provider.future);
        return loaded == null || loaded.deferred ? null : loaded;
      } finally {
        held.close();
      }
    }

    SurfaceAction deferred(String id, String label, FrameIcon icon, {required bool copy}) => SurfaceAction(
      id: id,
      label: label,
      icon: icon,
      run: (context, ref) async {
        final messenger = ScaffoldMessenger.maybeOf(context);
        final service = copy ? null : ref.read(fileSaveServiceProvider);
        final loaded = await load(messenger, ProviderScope.containerOf(context, listen: false));
        final definition = loaded?.definition;
        if (definition == null) {
          final reason = strings.surfaceExportNotLoaded;
          return _tell(
            messenger,
            copy
                ? strings.surfaceExportCopyFailed(reason)
                : strings.surfaceExportSaveFailed(exportFileName(surface.title, 'json'), reason),
            isError: true,
          );
        }
        if (service == null) return _copyText(messenger, clipboard, strings, _sourceOf(loaded!)!);
        await _save(messenger, service, strings, exportFileName(surface.title, 'json'), 'json', _json, () async {
          return utf8.encode(definitionJson(definition));
        });
      },
    );

    return [
      deferred('copy-source', strings.surfaceCopySource, FrameIcons.copy, copy: true),
      deferred(
        'save-json',
        '${strings.surfaceSaveAs('JSON')} (${strings.surfaceExportDefinition})',
        FrameIcons.save,
        copy: false,
      ),
    ];
  }

  final exports = _exportsOf(surface, target.view, strings);
  final source = _sourceOf(surface);
  final definition = surface.definition;

  /// One entry for [parts]: it acts at once on the only one, and asks which of several.
  SurfaceAction? entry<T>(
    String id,
    String label,
    FrameIcon icon,
    List<_Part<T>> parts,
    Future<void> Function(BuildContext context, WidgetRef ref, _Part<T> part, SurfaceDrawingStyle style) run,
  ) {
    if (parts.isEmpty) return null;
    final state = parts.length == 1 ? parts.single.state : null;
    return SurfaceAction(
      id: id,
      label: parts.length > 1 ? '$label…' : (state == null ? label : '$label ($state)'),
      icon: icon,
      run: (context, ref) async {
        final style = SurfaceDrawingStyle.of(context, strings);
        final part = parts.length == 1 ? parts.single : await _choose(context, label, parts);
        if (part == null || !context.mounted) return;
        await run(context, ref, part, style);
      },
    );
  }

  Future<void> saveFile(
    BuildContext context,
    WidgetRef ref,
    String? part,
    String extension,
    String mimeType,
    Future<Uint8List> Function() make,
  ) => _save(
    ScaffoldMessenger.maybeOf(context),
    ref.read(fileSaveServiceProvider),
    strings,
    exportFileName(surface.title, extension, part: part),
    extension,
    mimeType,
    make,
  );

  // A file of one part of several is named for it.
  String? named(int parts, String name) => parts > 1 ? name : null;

  return [
    if (clipboard.copiesImages)
      entry('copy-image', strings.surfaceCopyImage, FrameIcons.copy, exports.images, (context, ref, part, style) async {
        final messenger = ScaffoldMessenger.maybeOf(context);
        try {
          await clipboard.copyImage(part.make(style)());
          _tell(messenger, strings.surfaceExportImageCopied);
        } catch (error) {
          _tell(messenger, strings.surfaceExportCopyFailed('$error'), isError: true);
        }
      }),
    if (source != null)
      SurfaceAction(
        id: 'copy-source',
        label: strings.surfaceCopySource,
        icon: FrameIcons.copy,
        run: (context, ref) => _copyText(ScaffoldMessenger.maybeOf(context), clipboard, strings, source),
      ),
    entry(
      'save-png',
      strings.surfaceSaveAs('PNG'),
      FrameIcons.download,
      exports.images,
      (context, ref, part, style) =>
          saveFile(context, ref, named(exports.images.length, part.name), 'png', _png, part.make(style)),
    ),
    entry(
      'save-svg',
      strings.surfaceSaveAs('SVG'),
      FrameIcons.download,
      exports.drawings,
      (context, ref, part, style) => saveFile(
        context,
        ref,
        named(exports.drawings.length, part.name),
        'svg',
        _svg,
        () async => utf8.encode(part.make(style)),
      ),
    ),
    entry(
      'save-csv',
      strings.surfaceSaveAs('CSV'),
      FrameIcons.save,
      exports.tables,
      (context, ref, part, style) => saveFile(
        context,
        ref,
        named(exports.tables.length, part.name),
        'csv',
        _csv,
        () async => csvBytes(part.make(style)),
      ),
    ),
    if (definition != null)
      SurfaceAction(
        id: 'save-json',
        label: '${strings.surfaceSaveAs('JSON')} (${strings.surfaceExportDefinition})',
        icon: FrameIcons.save,
        run: (context, ref) =>
            saveFile(context, ref, null, 'json', _json, () async => utf8.encode(definitionJson(definition))),
      ),
  ].nonNulls.toList();
}

/// A visual's program; for everything else the definition as saved.
String? _sourceOf(GeneratedSurface surface) =>
    surface.visual?.source ??
    surface.unsupportedSource ??
    (surface.definition == null ? null : definitionJson(surface.definition!));

_Exports _exportsOf(GeneratedSurface surface, NativeSurfaceViewState view, AppStrings strings) {
  final exports = _Exports();
  if (surface.visual != null) {
    final take = view.component('_picture', VisualPictureState.new).takers.lastOrNull;
    if (take != null) {
      exports.images.add(
        _Part(
          strings.surfaceExportVisual,
          (_) => () async {
            final picture = await take();
            if (picture == null) throw _Failure(strings.surfaceExportNoPicture);
            return picture;
          },
        ),
      );
    }
    return exports;
  }

  var tables = 0;
  for (final component in surface.components.values) {
    final id = component.id;
    switch (component) {
      case SurfaceChart(:final label) || SurfacePieChart(:final label) || SurfaceScatterChart(:final label):
        final state = view.component(id, ChartViewState.new);
        final (hidden, selection) = ({...state.hidden}, state.selection);
        if (!hasChartMarks(component, hidden)) break;
        SurfaceDrawing draw(SurfaceDrawingStyle style) =>
            chartDrawing(component, style, hidden: hidden, selection: selection);
        exports.images.add(
          _Part(
            label,
            (style) =>
                () => renderPng(draw(style)),
          ),
        );
        exports.drawings.add(_Part(label, (style) => renderSvg(draw(style))));
        final narrowed = [
          if (selection != null) strings.surfaceExportSelectedValues,
          if (hidden.isNotEmpty) strings.surfaceExportShownSeries,
        ];
        exports.tables.add(
          _Part(
            label,
            state: narrowed.isEmpty ? strings.surfaceExportAllValues : narrowed.join(', '),
            (_) => chartCsvRows(component, hidden: hidden, selection: selection),
          ),
        );
      case SurfaceTable(:final columns):
        final state = view.component(id, SurfaceTableViewState.new);
        final (query, column, ascending) = (state.query, state.sortColumn, state.ascending);
        final selected = {...state.selected};
        final name = strings.surfaceExportTable(++tables, columns.map((column) => column.label).join(', '));
        TableSelection narrowed(String Function(Object?) format, {Set<String> only = const {}}) => tableSelection(
          component,
          query: query,
          sortColumn: column,
          ascending: ascending,
          selectedIds: only,
          format: format,
        );
        // The filter reads values as the table writes them, which the words of a drawing say.
        String Function(Object?) written(SurfaceDrawingStyle style) =>
            (value) => formatSurfaceCell(value, style.strings, style.localizations);
        final rows = narrowed((value) => '${value ?? ''}', only: selected);
        final words = [
          if (rows.selected > 0) strings.surfaceExportSelectedRows(rows.selected),
          if (rows.filtered) strings.surfaceExportFiltered,
          if (rows.sorted) strings.surfaceExportSorted,
        ];
        exports.images.add(
          _Part(
            name,
            (style) =>
                () => renderPng(tableDrawing(component, narrowed(written(style)).rows, style, selected: selected)),
          ),
        );
        exports.tables.add(
          _Part(
            name,
            state: words.isEmpty ? strings.surfaceExportAllRows : words.join(', '),
            (style) => tableCsvRows(component, narrowed(written(style), only: selected).rows),
          ),
        );
      case SurfaceFlowchart(:final label) || SurfaceMermaid(:final label):
        final graph = switch (component) {
          SurfaceFlowchart() => FlowGraph.fromComponent(component),
          SurfaceMermaid(:final source) => switch (parseMermaid(source)) {
            MermaidGraph(:final graph) => graph,
            _ => null,
          },
          _ => null,
        };
        // A diagram too tangled to lay out is shown as text, so there is no picture of it.
        if (graph == null || !_drawable(graph)) break;
        final selected = view.component(id, SurfaceDiagramState.new).selected;
        SurfaceDrawing draw(SurfaceDrawingStyle style) =>
            diagramDrawing(graph, style, label: label, selected: selected)!;
        exports.images.add(
          _Part(
            label,
            (style) =>
                () => renderPng(draw(style)),
          ),
        );
        exports.drawings.add(_Part(label, (style) => renderSvg(draw(style))));
      default:
        break;
    }
  }
  return exports;
}

/// Whether the layout takes the diagram, which does not depend on how large its nodes are.
bool _drawable(FlowGraph graph) =>
    layoutFlow(graph, {for (final node in graph.nodes) node.id: const Point(1, 1)}) != null;

/// Which of several parts is meant, or null when the reader closed the list.
Future<_Part<T>?> _choose<T>(BuildContext context, String title, List<_Part<T>> parts) => showFrameDialogBuilder(
  context: context,
  builder: (context) => FrameDialog<_Part<T>>(
    title: title,
    body: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (index, part) in parts.indexed)
          FrameFocusRing(
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                key: ValueKey('surface-export-part-$index'),
                borderRadius: BorderRadius.circular(context.tokens.radiusSm),
                onTap: () => Navigator.of(context).pop(part),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: FrameSize.rowForm),
                  child: Padding(
                    padding: const EdgeInsets.all(FrameSpace.x2),
                    child: Text(
                      part.state == null ? part.name : '${part.name} (${part.state})',
                      style: FrameText.of(context).body.copyWith(color: context.tokens.textPrimary),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
  ),
);

/// A failure PiFrame words itself.
class _Failure implements Exception {
  const _Failure(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Feedback that outlives the card the menu was opened on.
void _tell(ScaffoldMessengerState? messenger, String message, {bool isError = false, SnackBarAction? action}) {
  if (messenger == null || !messenger.mounted) return;
  FrameSnackBar.show(messenger.context, messenger: messenger, message: message, isError: isError, action: action);
}

Future<void> _copyText(
  ScaffoldMessengerState? messenger,
  ExportClipboard clipboard,
  AppStrings strings,
  String text,
) async {
  try {
    await clipboard.copyText(text);
    _tell(messenger, strings.surfaceExportSourceCopied);
  } catch (error) {
    _tell(messenger, strings.surfaceExportCopyFailed('$error'), isError: true);
  }
}

/// Makes a file and hands it over. A cancel says nothing and a failure says why.
Future<void> _save(
  ScaffoldMessengerState? messenger,
  FileSaveService service,
  AppStrings strings,
  String name,
  String extension,
  String mimeType,
  Future<Uint8List> Function() make,
) async {
  try {
    final bytes = await make();
    Future<FileSaveResult> hand() =>
        service.save(fileName: name, extension: extension, mimeType: mimeType, bytes: bytes);
    Future<void> report(FileSaveResult result) async {
      switch (result) {
        case FileSaveResult.saved:
          _tell(messenger, strings.surfaceExportSaved(name));
        case FileSaveResult.cancelled:
          break;
        case FileSaveResult.needsGesture:
          _tell(
            messenger,
            strings.surfaceExportReady(name),
            action: SnackBarAction(
              label: strings.surfaceExportSaveFile,
              onPressed: () => unawaited(
                hand().then(report).catchError((Object error) {
                  _tell(messenger, strings.surfaceExportSaveFailed(name, '$error'), isError: true);
                }),
              ),
            ),
          );
      }
    }

    await report(await hand());
  } catch (error) {
    _tell(messenger, strings.surfaceExportSaveFailed(name, '$error'), isError: true);
  }
}
