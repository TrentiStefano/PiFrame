import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/language/language_settings.dart';
import '../../data/language/strings_transcript.dart';
import '../../data/surfaces/surface_source_drafts.dart';
import '../../ui/frame_dialog.dart';

/// Asks before an edit of a surface is thrown away. False keeps it.
Future<bool> confirmDiscardSurfaceEdit(BuildContext context, WidgetRef ref, {String? message}) async {
  final strings = ref.read(appStringsProvider);
  final discard = await showFrameDialog<bool>(
    context: context,
    dialog: FrameDialog<bool>(
      title: strings.surfaceSourceDiscardTitle,
      body: Text(message ?? strings.surfaceSourceDiscardBody),
      actions: [
        FrameDialogAction(label: strings.surfaceSourceKeep, role: FrameDialogActionRole.cancel, value: false),
        FrameDialogAction(
          key: const ValueKey('surface-source-discard'),
          label: strings.surfaceSourceDiscard,
          role: FrameDialogActionRole.destructive,
          value: true,
        ),
      ],
    ),
  );
  return discard ?? false;
}

/// Before the window closes: edits of surfaces live only as long as the app does.
Future<bool> resolveDirtySurfaceEdits(BuildContext context, WidgetRef ref) async {
  final drafts = ref.read(surfaceSourceDraftsProvider);
  if (!drafts.anyDirty) return true;
  final strings = ref.read(appStringsProvider);
  if (!await confirmDiscardSurfaceEdit(context, ref, message: strings.surfaceSourceDiscardOnClose)) return false;
  drafts.discardAll();
  return true;
}
