import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import '../../data/daemon/daemon_providers.dart';
import '../../data/language/language_settings.dart';
import '../../data/language/strings_surface_reference.dart';
import '../../domain/session/generated_surface.dart';
import '../../domain/session/surface_edit.dart';
import '../../domain/session/surface_placement.dart';
import '../../domain/session/surface_reference.dart';
import '../../domain/session/surface_submission.dart';
import '../../ui/frame_dialog.dart';
import '../../ui/frame_icon_action.dart';
import '../transcript/native_surface_deferred.dart';
import 'composer_references.dart';

const _previewWidth = 640.0;

/// The staged view references: each opens what it sends, can be removed, and says when its view has a newer revision.
class ComposerReferenceChips extends ConsumerWidget {
  const ComposerReferenceChips({super.key, required this.sessionId});

  final String sessionId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final references = ref.watch(composerReferencesProvider(sessionId));
    if (references.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: FrameSpace.x2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: FrameSpace.x1,
        children: [
          for (final (index, reference) in references.indexed)
            _Chip(sessionId: sessionId, index: index, reference: reference),
        ],
      ),
    );
  }
}

class _Chip extends ConsumerWidget {
  const _Chip({required this.sessionId, required this.index, required this.reference});

  final String sessionId;
  final int index;
  final SurfaceReference reference;

  Future<void> _preview(BuildContext context, WidgetRef ref) {
    final strings = ref.read(appStringsProvider);
    final tokens = context.tokens;
    final text = FrameText.of(context);
    return showFrameDialogBuilder<void>(
      context: context,
      builder: (_) => FrameDialog<void>(
        title: strings.surfaceReferencePreviewTitle,
        maxWidth: _previewWidth,
        body: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: FrameSpace.x3,
          children: [
            Text(strings.surfaceReferencePreviewNote, style: text.label.copyWith(color: tokens.textSecondary)),
            Flexible(
              child: SingleChildScrollView(
                child: SelectableText(
                  composeReferencedMessage('', [reference], strings.surfaceReferenceWording),
                  key: const ValueKey('composer-reference-preview'),
                  style: text.mono.copyWith(color: tokens.textPrimary),
                ),
              ),
            ),
          ],
        ),
        actions: [FrameDialogAction<void>(label: strings.close, role: FrameDialogActionRole.cancel)],
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = ref.watch(appStringsProvider);
    final tokens = context.tokens;
    final text = FrameText.of(context);
    // Only what can publish a revision: finding the newest one reads the whole chat, which a streamed reply must not repeat.
    final provider = sessionStateFamily(sessionId);
    ref.watch(
      provider.select((state) => (state.entries, state.activeToolCalls, state.surfaceEdits, state.isStreaming)),
    );
    final newer = newerRevision(ref.read(provider), reference);
    var latest = newer == null
        ? null
        : latestPublishedSurface(ref.read(sessionStateFamily(sessionId)), reference.identity);
    // A revision the reader saved, or a large one, is only named until it is fetched.
    var unread = false;
    if (latest case GeneratedSurface(deferred: true, :final toolCallId?, :final revision?)) {
      final key = (sessionId: sessionId, toolCallId: toolCallId, revision: revision);
      final loaded = ref.watch(deferredSurfaceProvider(key)).valueOrNull;
      if (loaded != null && !loaded.deferred) {
        latest = loaded;
      } else if (isSavedSurfaceEdit(toolCallId)) {
        unread = true;
      }
    }
    final moved = latest == null || unread ? null : reference.movedTo(latest);
    final notifier = ref.read(composerReferencesProvider(sessionId).notifier);
    final title = plainSurfaceText(reference.title);
    final label = strings.surfaceReferenceChip(title, reference.revision, reference.selectedCount);
    return DecoratedBox(
      key: ValueKey('composer-reference-$index'),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(tokens.radiusSm),
        border: Border.all(color: newer == null ? tokens.border : tokens.warning),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Padding(
          padding: const EdgeInsetsDirectional.only(start: FrameSpace.x2),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                spacing: FrameSpace.x1,
                children: [
                  Icon(FrameIcons.addToChat.regular, size: FrameSize.iconSm, color: tokens.accent),
                  Flexible(
                    child: Tooltip(
                      message: strings.surfaceReferenceShow(title),
                      child: InkWell(
                        key: ValueKey('composer-reference-$index-show'),
                        borderRadius: BorderRadius.circular(tokens.radiusSm),
                        onTap: () => _preview(context, ref),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: FrameSize.hitMin),
                          child: Align(
                            widthFactor: 1,
                            alignment: AlignmentDirectional.centerStart,
                            child: Text(
                              label,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: text.label.copyWith(color: tokens.textPrimary),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  FrameIconAction(
                    key: ValueKey('composer-reference-$index-remove'),
                    icon: FrameIcons.close,
                    tooltip: strings.surfaceReferenceRemove,
                    onPressed: () => notifier.remove(reference),
                  ),
                ],
              ),
              if (newer != null)
                Padding(
                  padding: const EdgeInsets.only(right: FrameSpace.x2),
                  child: Wrap(
                    spacing: FrameSpace.x2,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Semantics(
                        liveRegion: true,
                        child: Text(
                          moved != null || unread
                              ? strings.surfaceReferenceNewer(newer)
                              : strings.surfaceReferenceGone(newer),
                          style: text.label.copyWith(color: tokens.warning),
                        ),
                      ),
                      TextButton(
                        key: ValueKey('composer-reference-$index-keep'),
                        onPressed: () => notifier.replace(reference, reference.keeping(newer)),
                        child: Text(strings.surfaceReferenceKeep(reference.revision)),
                      ),
                      if (moved != null)
                        TextButton(
                          key: ValueKey('composer-reference-$index-move'),
                          onPressed: () => notifier.replace(reference, moved),
                          child: Text(strings.surfaceReferenceMove(newer)),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
