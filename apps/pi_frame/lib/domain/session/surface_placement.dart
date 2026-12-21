import 'attachment_model.dart';
import 'generated_surface.dart';
import 'session_state.dart';
import 'transcript_grouping.dart';

final _placement = RegExp(r'^ {0,3}\[\[surface:([a-zA-Z][a-zA-Z0-9_-]{0,63})\]\][ \t]*$');
final _unfinishedPlacement = RegExp(
  r'^ {0,3}(?:\[|\[\[|\[\[s|\[\[su|\[\[sur|\[\[surf|\[\[surfa|\[\[surfac|\[\[surface|\[\[surface:[a-zA-Z0-9_-]{0,64}\]?)$',
);
final _fence = RegExp(r'^ {0,3}(\x60{3,}|~{3,})(.*)$');

sealed class SurfaceAnswerPart {
  const SurfaceAnswerPart(this.id);

  /// For search and interaction identity, independent of the containing row.
  final String id;
}

final class SurfaceProse extends SurfaceAnswerPart {
  const SurfaceProse(super.id, this.text);

  final String text;
}

final class PlacedSurface extends SurfaceAnswerPart {
  const PlacedSurface(super.id, this.surface, {this.pending = false});

  final GeneratedSurface? surface;
  final bool pending;
}

class SurfacePlacement {
  const SurfacePlacement(this.answers, this.rows);

  final Map<String, List<SurfaceAnswerPart>> answers;
  final Map<String, String> rows;

  static String stepRow(StepsGroupBlock block) => switch (block.steps.firstOrNull) {
    ToolStep(toolName: 'ui_render') => block.groupId,
    final step => 'steps_${step?.id ?? block.groupId}',
  };
}

/// Surface calls and assistant prose share the order they have in the transcript. A call
/// is displayed in a single row even when both the committed and active versions exist.
SurfacePlacement placeSurfaceAnswers(List<TranscriptBlock> blocks, TranscriptLiveState live) {
  final answers = <String, List<SurfaceAnswerPart>>{};
  final rows = <String, String>{};
  final calls = <String, ToolExecutionState>{};
  var turn = 'turn_start';
  String? row;
  String? text;

  void remember(ToolExecutionState tool) {
    if (tool.toolName != 'ui_render' || tool.toolCallId.isEmpty) return;
    final previous = calls[tool.toolCallId];
    if (previous == null || identical(tool, previous)) {
      calls[tool.toolCallId] = tool;
      return;
    }
    final definition = tool.args.isEmpty ? previous : tool;
    calls[tool.toolCallId] = definition.copyWith(
      output: tool.output,
      isRunning: tool.isRunning,
      isError: tool.isError || previous.isError,
    );
  }

  void finish({required bool running}) {
    if (running) {
      for (final tool in live.activeToolCalls) {
        remember(tool);
      }
    }
    final pendingArgs = running ? live.pendingSurfaces : const <String, String>{};
    if (calls.isNotEmpty || pendingArgs.isNotEmpty) {
      final surfaces = <PlacedSurface>[];
      for (final tool in calls.values) {
        if (tool.isError || (tool.isRunning && !running)) continue;
        final pending = running && (tool.isRunning || tool.output.isEmpty);
        final surface = GeneratedSurface.fromTool(pending ? tool.copyWith(isRunning: true) : tool);
        if (surface != null || pending) {
          surfaces.add(PlacedSurface('surface:$turn:${tool.toolCallId}', surface, pending: pending));
        }
      }
      for (final MapEntry(key: id, value: raw) in pendingArgs.entries) {
        if (!calls.containsKey(id)) {
          surfaces.add(PlacedSurface('surface:$turn:$id', GeneratedSurface.preview(raw), pending: true));
        }
      }
      final target = running ? surfaceLiveRow : row;
      if (target != null && surfaces.isNotEmpty) {
        final source = running ? live.streamingText : text ?? '';
        final parts = buildSurfaceAnswer(target, source, surfaces, streaming: running);
        answers[target] = parts;
        for (final part in parts) {
          rows[part.id] = target;
        }
      }
    }
    calls.clear();
    row = null;
    text = null;
  }

  for (final block in blocks) {
    switch (block) {
      case EntryBlock(:final entry) when entry.role == 'user':
        finish(running: false);
        turn = (entry.metadata?['optimisticId'] as String?) ?? entry.id;
      case EntryBlock(:final entry) when entry.role == 'assistant':
        if (entry.text.trim().isNotEmpty || entry.toolCalls.isNotEmpty) {
          row = entry.id;
          text = entry.text;
        }
        entry.toolCalls.forEach(remember);
      case StepsGroupBlock(:final steps):
        for (final step in steps.whereType<ToolStep>()) {
          remember(step.tool);
          if (step.toolName == 'ui_render') {
            row = SurfacePlacement.stepRow(block);
            text = null;
          }
        }
      case FinalTextBlock(:final entry):
        row = entry.id;
        text = entry.text;

      case EntryBlock() || IntermediateTextBlock() || LiveTailBlock():
        break;
    }
  }
  finish(running: live.isRunning);
  return SurfacePlacement(answers, rows);
}

const surfaceLiveRow = 'livestream';

String withoutSurfacePlacements(String text, {bool streaming = false}) =>
    _sourceParts(text, streaming: streaming).whereType<SurfaceProse>().map((part) => part.text).join();

List<SurfaceAnswerPart> buildSurfaceAnswer(
  String id,
  String source,
  List<PlacedSurface> surfaces, {
  bool streaming = false,
}) {
  final byReference = <String, PlacedSurface>{};
  for (final surface in surfaces) {
    if (surface.surface?.surfaceId case final reference?) {
      byReference.putIfAbsent(reference, () => surface);
    }
  }

  final (cleanText, _) = parseAttachmentsFromText(source);
  final parts = <SurfaceAnswerPart>[];
  final placed = <String>{};
  final prose = StringBuffer();
  var proseIndex = 0;
  void addProse() {
    final text = prose.toString().trim();
    prose.clear();
    if (text.isEmpty) return;
    final partId = proseIndex == 0 ? id : '$id:surface-prose:$proseIndex';
    proseIndex++;
    parts.add(SurfaceProse(partId, text));
  }

  for (final part in _sourceParts(cleanText, streaming: streaming)) {
    if (part is SurfaceProse) {
      prose.write(part.text);
    } else if (byReference[part.id] case final surface? when placed.add(surface.id)) {
      addProse();
      parts.add(surface);
    }
  }
  addProse();
  parts.addAll(surfaces.where((surface) => !placed.contains(surface.id)));
  return parts;
}

/// Recognize standalone placement lines, leaving inline literals, lists and code fences intact.
Iterable<SurfaceAnswerPart> _sourceParts(String source, {bool streaming = false}) sync* {
  final text = source.replaceAll('\r\n', '\n');
  if (!text.contains('[')) {
    yield SurfaceProse('', text);
    return;
  }
  final lines = text.split('\n');
  final prose = StringBuffer();
  String? fence;
  for (var index = 0; index < lines.length; index++) {
    final line = lines[index];
    if (_fence.firstMatch(line) case final match?) {
      final marker = match[1]!;
      if (fence == null) {
        fence = marker;
      } else if (marker.startsWith(fence) && match[2]!.trim().isEmpty) {
        fence = null;
      }
    }
    final placement = fence == null ? _placement.firstMatch(line) : null;
    if (placement != null) {
      if (prose.isNotEmpty) {
        yield SurfaceProse('', prose.toString());
        prose.clear();
      }
      yield PlacedSurface(placement[1]!, null);
    } else if (fence != null || !streaming || index != lines.length - 1 || !_unfinishedPlacement.hasMatch(line)) {
      prose.write(line);
      if (index < lines.length - 1) prose.writeln();
    }
  }
  if (prose.isNotEmpty) yield SurfaceProse('', prose.toString());
}
