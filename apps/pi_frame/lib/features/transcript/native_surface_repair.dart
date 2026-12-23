import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import '../../data/daemon/daemon_providers.dart';
import '../../data/daemon/remote_mode_provider.dart';
import '../../data/language/language_settings.dart';
import '../../data/language/strings_transcript.dart';
import '../../domain/session/generated_surface.dart';
import '../../domain/session/surface_placement.dart';
import '../../domain/session/surface_submission.dart';
import 'native_surface_submit.dart';
import 'native_surface_view_state.dart';

/// The explicit retry of a visual whose program failed: a button that opens PiFrame's confirmation with the request.
/// It is not there where nothing may be sent, or once Pi published a newer revision. It starts nothing by itself.
class NativeSurfaceRepair extends ConsumerWidget {
  const NativeSurfaceRepair({
    super.key,
    required this.sessionId,
    required this.surface,
    required this.view,
    required this.fix,
    this.newest,
  });

  final String sessionId;
  final GeneratedSurface surface;
  final NativeSurfaceViewState view;
  final VisualFix fix;

  /// The newest revision, where the loaded chat may not hold it.
  final GeneratedSurface? newest;

  Future<void> _ask(BuildContext context, WidgetRef ref) async {
    if (view.submitting) return;
    view.submitting = true;
    try {
      await submitNativeSurface(
        context,
        ref,
        sessionId: sessionId,
        surface: surface,
        view: view,
        fix: fix,
        newest: newest,
      );
    } finally {
      view.submitting = false;
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final identity = surface.identity;
    final revision = surface.revision;
    if (identity == null || revision == null || surface.toolCallId == null) return const SizedBox.shrink();
    final (readOnly, latest, sent) = ref.watch(
      sessionStateFamily(sessionId).select(
        (state) => (
          state.readOnly,
          latestPublishedSurface(state, identity)?.revision,
          surfaceSubmissionCount(state, surfaceId: surface.surfaceId, toolCallId: surface.toolCallId),
        ),
      ),
    );
    final replaced = (latest ?? 0) > revision || (newest?.revision ?? 0) > revision;
    if (readOnly || replaced || !ref.watch(remoteModeProvider).canControl) return const SizedBox.shrink();
    final strings = ref.watch(appStringsProvider);
    return Padding(
      padding: const EdgeInsets.only(top: FrameSpace.x3),
      child: Column(
        spacing: FrameSpace.x1,
        children: [
          OutlinedButton(
            key: const ValueKey('surface-repair-ask'),
            onPressed: () => unawaited(_ask(context, ref)),
            child: Text(strings.surfaceRepairAsk),
          ),
          if (sent > 0)
            Text(
              strings.surfaceSubmitted(sent),
              style: FrameText.of(context).label.copyWith(color: context.tokens.textMuted),
            ),
        ],
      ),
    );
  }
}
