import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import '../../data/daemon/daemon_providers.dart';
import '../../data/language/language_settings.dart';
import '../../data/language/strings_transcript.dart';
import '../../data/surfaces/surface_source_drafts.dart';
import '../../domain/session/generated_surface.dart';
import '../../domain/session/side_session.dart';
import '../../ui/frame_snack_bar.dart';
import 'expanded_surface.dart';
import 'surface_actions.dart';
import 'surface_discard_dialog.dart';
import 'surface_revisions.dart';

/// The menu entry that opens a published revision's Preview and Source.
List<SurfaceAction> surfaceSourceActions(WidgetRef ref, SurfaceActionTarget target) {
  final surface = target.surface;
  // A side conversation's view has no expanded view to show its source in; the source can still be copied.
  if (isSideSession(target.sessionId)) return const [];
  if (surface.revision == null || surface.surfaceId == null || surface.toolCallId == null) return const [];
  if (!surface.deferred && surface.definition == null) return const [];
  return [
    SurfaceAction(
      id: 'source',
      label: ref.watch(appStringsProvider).surfaceSourceOpen,
      icon: FrameIcons.fileCode,
      run: (context, ref) => openSurfaceSource(context, ref, target.sessionId, surface),
    ),
  ];
}

/// Expands [surface] on its source. An edit already made of it is kept; one of another revision is only replaced
/// when the reader says so.
Future<void> openSurfaceSource(BuildContext context, WidgetRef ref, String sessionId, GeneratedSurface surface) async {
  // The inline row may scroll away while a dialog or a fetch is under way.
  final rootContext = Navigator.of(context, rootNavigator: true).context;
  final container = ProviderScope.containerOf(rootContext, listen: false);
  final drafts = container.read(surfaceSourceDraftsProvider);
  final strings = container.read(appStringsProvider);
  final client = container.read(pcpClientProvider);

  void show() {
    final expanded = container.read(expandedSurfaceProvider);
    if (expanded?.sessionId != sessionId || expanded?.opened.identity != surface.identity) {
      openExpandedSurface(ref, sessionId, surface);
    }
  }

  final current = drafts.of(sessionId, surface.identity!);
  if (current != null && (current.base.toolCallId == surface.toolCallId || current.dirty)) {
    if (current.base.toolCallId != surface.toolCallId) {
      final message = strings.surfaceSourceDiscardOther(current.base.revision!, surface.revision!);
      final expanded = container.read(expandedSurfaceProvider);
      if (!await confirmDiscardSurfaceEdit(rootContext, ref, message: message)) {
        drafts.change(() => current.open = true);
        if (expanded == null) openExpandedSurface(ref, sessionId, current.base);
        return;
      }
    } else {
      show();
      return drafts.change(() => current.open = true);
    }
  }
  var definition = surface.definition;
  if (definition == null) {
    final loaded = await loadSurfaceRevision(
      client,
      sessionId,
      toolCallId: surface.toolCallId!,
      revision: surface.revision!,
    );
    definition = loaded?.definition;
  }
  if (definition == null) {
    if (rootContext.mounted) FrameSnackBar.show(rootContext, message: strings.surfaceOpenFailed, isError: true);
    return;
  }
  show();
  drafts.put(sessionId, SurfaceSourceDraft(surface, definition));
}
