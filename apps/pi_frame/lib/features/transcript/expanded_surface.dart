import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/session/generated_surface.dart';

/// The surface the reader expanded. There is at most one, and it belongs to one session.
class ExpandedSurface {
  const ExpandedSurface({
    required this.sessionId,
    required this.opened,
    this.older,
    this.fullscreen = false,
    this.returnFocus,
  });

  final String sessionId;

  /// The revision it was opened from. The view shows the latest one the loaded chat holds.
  final GeneratedSurface opened;

  /// An earlier revision the reader chose to inspect; null follows the latest. It is this client's alone.
  final GeneratedSurface? older;

  /// Asked for on a wide window; a narrow one is fullscreen anyway.
  final bool fullscreen;

  /// Where keyboard focus was, to put it back on close.
  final FocusNode? returnFocus;

  ExpandedSurface copyWith({bool? fullscreen}) => ExpandedSurface(
    sessionId: sessionId,
    opened: opened,
    older: older,
    fullscreen: fullscreen ?? this.fullscreen,
    returnFocus: returnFocus,
  );

  /// The same view on another surface or revision.
  ExpandedSurface showing(GeneratedSurface surface, {GeneratedSurface? older}) => ExpandedSurface(
    sessionId: sessionId,
    opened: surface,
    older: older,
    fullscreen: fullscreen,
    returnFocus: returnFocus,
  );
}

final expandedSurfaceProvider = StateProvider<ExpandedSurface?>((ref) => null);

void openExpandedSurface(WidgetRef ref, String sessionId, GeneratedSurface surface) {
  ref.read(expandedSurfaceProvider.notifier).state = ExpandedSurface(
    sessionId: sessionId,
    opened: surface,
    returnFocus: FocusManager.instance.primaryFocus,
  );
}

/// Closes the expanded view. With [restoreFocus], keyboard focus returns to where it was.
void closeExpandedSurface(WidgetRef ref, {bool restoreFocus = true}) {
  final expanded = ref.read(expandedSurfaceProvider);
  if (expanded == null) return;
  ref.read(expandedSurfaceProvider.notifier).state = null;
  final focus = restoreFocus ? expanded.returnFocus : null;
  if (focus == null) return;
  // After the frame: what a fullscreen view covered is focusable again only then.
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (focus.context?.mounted == true && focus.canRequestFocus) focus.requestFocus();
  });
}

/// The answer the chat is asked to scroll to: the one whose call [toolCallId] published a revision.
typedef SurfaceAnswer = ({String sessionId, String toolCallId, String? entryId});

final surfaceAnswerProvider = StateProvider<SurfaceAnswer?>((ref) => null);
