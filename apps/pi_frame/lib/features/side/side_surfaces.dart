/// The generated surfaces of a side conversation (PCP spec "Views in a side conversation"): native views only, drawn
/// under the side stream's own session ID, so nothing of them is shared with the main session even under the same
/// surface ID. They are read back from the live stream alone and go with the conversation.
library;

import 'package:material_ui/material_ui.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import '../../data/language/language_settings.dart';
import '../../domain/session/generated_surface.dart';
import '../../domain/session/session_state.dart';
import '../../domain/session/surface_placement.dart';
import '../transcript/chat_search_highlights.dart';
import '../transcript/native_surface.dart';

/// The view [tool] published or is still writing. A custom visual is never one: a side worker has no tool for it.
GeneratedSurface? sideSurfaceOf(ToolExecutionState tool) {
  final surface = GeneratedSurface.fromTool(tool);
  return surface == null || surface.visual != null ? null : surface;
}

/// The surfaces of a side conversation by the entry that shows them: the last answer of the turn that drew them.
Map<String, List<PlacedSurface>> placeSideSurfaces(List<SessionEntry> entries) {
  final placed = <String, List<PlacedSurface>>{};
  final latest = <String, String>{};
  var turn = <PlacedSurface>[];
  String? answer;
  var answered = false;

  void endTurn() {
    if (turn.isNotEmpty) placed[answer!] = turn;
    turn = [];
    answer = null;
    answered = false;
  }

  for (final entry in entries) {
    if (entry.role != 'assistant') {
      endTurn();
      continue;
    }
    for (final tool in entry.toolCalls) {
      if (sideSurfaceOf(tool) case final surface?) {
        final id = 'surface:${tool.toolCallId}';
        turn.add(PlacedSurface(id, surface));
        if (surface.surfaceId case final surfaceId?) latest[surfaceId] = id;
      }
    }
    // Text after the views is where they belong; until there is some, they follow the latest entry.
    if (entry.text.trim().isNotEmpty || !answered) answer = entry.id;
    answered = answered || entry.text.trim().isNotEmpty;
  }
  endTurn();

  return {
    for (final MapEntry(:key, :value) in placed.entries)
      key: [
        for (final part in value)
          latest[part.surface!.surfaceId] == part.id || part.surface!.surfaceId == null
              ? part
              : PlacedSurface(part.id, part.surface, superseded: true),
      ],
  };
}

/// One side view. A conversation that is over keeps only a line saying that its view went with it.
class SideSurface extends StatelessWidget {
  const SideSurface({
    super.key,
    required this.part,
    required this.parentSessionId,
    required this.streamId,
    required this.strings,
  });

  final PlacedSurface part;
  final String parentSessionId;

  /// Null once the conversation is over.
  final String? streamId;
  final AppStrings strings;

  @override
  Widget build(BuildContext context) {
    final surface = part.surface!;
    final stream = streamId;
    if (stream == null) {
      return Padding(
        padding: const EdgeInsets.only(bottom: FrameSpace.x3),
        child: Text(
          strings.sideViewGone(surface.title),
          style: FrameText.of(context).label.copyWith(color: context.tokens.textMuted),
        ),
      );
    }
    return NativeSurface(
      key: ValueKey('$stream:${part.id}'),
      surface: surface,
      superseded: part.superseded,
      scope: ChatSearchScope(sessionId: stream, entryId: part.id),
      workspaceSessionId: parentSessionId,
    );
  }
}
