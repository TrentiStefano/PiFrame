import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import '../../data/language/language_settings.dart';
import '../../data/language/strings_transcript.dart';
import '../../data/platform/file_save_service.dart';
import '../../data/surfaces/visual_export_assets.dart';
import '../../domain/session/generated_surface.dart';
import '../../domain/session/surface_export.dart';
import '../../domain/session/surface_html_export.dart';
import '../../ui/frame_dialog.dart';
import '../../ui/motion.dart';
import 'native_surface_deferred.dart';
import 'surface_actions.dart';
import 'surface_export_feedback.dart';
import 'visual_theme.dart';

/// The executable export of a custom visual (#334), in a group of its own so that it is not taken for a picture or
/// data. Writing the file runs nothing, so it is offered with custom scripts off and in a read-only session.
List<SurfaceAction> surfaceHtmlActions(WidgetRef ref, SurfaceActionTarget target) {
  final surface = target.surface;
  final revision = surface.deferred && surface.toolCallId != null && surface.revision != null
      ? (sessionId: target.sessionId, toolCallId: surface.toolCallId!, revision: surface.revision!)
      : null;
  // Only custom visuals are large enough to be named alone. A definition this version cannot run has no program.
  if (surface.visual == null && revision == null) return const [];
  return [
    SurfaceAction(
      id: 'save-html',
      label: ref.watch(appStringsProvider).surfaceSaveHtml,
      icon: FrameIcons.code,
      run: (context, ref) => _export(context, ref, surface, revision),
    ),
  ];
}

Future<void> _export(BuildContext context, WidgetRef ref, GeneratedSurface named, SurfaceRevisionKey? revision) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  // Read before the first await: the menu's widgets can be gone afterwards.
  final strings = ref.read(appStringsProvider);
  final service = ref.read(fileSaveServiceProvider);
  final assets = ref.read(visualExportAssetsProvider);
  final theme = visualThemeOf(context.tokens, reducedMotion: FrameMotion.reduced(context));
  final navigator = Navigator.of(context, rootNavigator: true);
  var surface = named;
  if (revision != null) {
    tellExport(messenger, strings.surfaceExportLoading);
    final loaded = await readDeferredSurface(ProviderScope.containerOf(context, listen: false), revision);
    if (loaded == null) {
      return tellExport(
        messenger,
        strings.surfaceExportSaveFailed(exportFileName(surface.title, 'html'), strings.surfaceExportNotLoaded),
        isError: true,
      );
    }
    surface = loaded;
  }
  final visual = surface.visual;
  if (!navigator.mounted) return;
  if (visual == null) return tellExport(messenger, strings.surfaceHtmlNoProgram, isError: true);

  final blockers = standaloneBlockers(visual);
  final confirmed = await showFrameDialog<bool>(
    context: navigator.context,
    dialog: FrameDialog(
      title: blockers.isEmpty ? strings.surfaceHtmlTitle : strings.surfaceHtmlBlockedTitle,
      body: Builder(
        builder: (context) => Text(
          blockers.isEmpty
              ? strings.surfaceHtmlWarning(visual.kind, [for (final library in visual.libraries) library.label])
              : strings.surfaceHtmlBlocked([for (final library in blockers) library.label]),
          style: FrameText.of(context).body.copyWith(color: context.tokens.textPrimary),
        ),
      ),
      actions: [
        FrameDialogAction(label: strings.surfaceHtmlCancel, role: FrameDialogActionRole.cancel, value: false),
        if (blockers.isEmpty)
          FrameDialogAction(label: strings.surfaceHtmlSave, role: FrameDialogActionRole.primary, value: true),
      ],
    ),
  );
  if (confirmed != true) return;

  await saveExport(messenger, service, strings, exportFileName(surface.title, 'html'), 'html', 'text/html', () async {
    final read = await assets(visual.libraries);
    return utf8.encode(
      standaloneVisualHtml(
        title: surface.title,
        alternative: surface.alternative,
        visual: visual,
        theme: theme,
        host: read.host,
        notices: (unsupported: strings.surfaceHtmlUnsupportedBrowser, failed: strings.surfaceHtmlFailed),
        libraries: read.libraries,
      ),
    );
  });
}
