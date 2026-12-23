import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import '../../data/daemon/daemon_providers.dart';
import '../../data/language/language_settings.dart';
import '../../data/language/strings_surface_reference.dart';
import '../../domain/session/surface_edit.dart';
import '../../domain/session/surface_placement.dart';
import '../../domain/session/surface_reference.dart';
import '../../domain/session/surface_submission.dart';
import '../../ui/frame_focus.dart';
import 'expanded_surface.dart';

/// The view references a sent message carried: what each named, and the way back to its view.
class SentSurfaceReferences extends ConsumerStatefulWidget {
  const SentSurfaceReferences({super.key, required this.sessionId, required this.references});

  final String sessionId;
  final List<SentReference> references;

  @override
  ConsumerState<SentSurfaceReferences> createState() => _SentSurfaceReferencesState();
}

class _SentSurfaceReferencesState extends ConsumerState<SentSurfaceReferences> {
  final _open = <int>{};

  /// The call whose answer shows [reference]. A revision the reader saved belongs to no answer, so it is the newest
  /// published one of its view.
  String _answerOf(SentReference reference) {
    final surfaceId = reference.surfaceId;
    if (!isSavedSurfaceEdit(reference.toolCallId) || surfaceId == null) return reference.toolCallId;
    final published = ref.read(sessionStateFamily(widget.sessionId)).copyWith(surfaceEdits: const []);
    return latestPublishedSurface(published, surfaceId)?.toolCallId ?? reference.toolCallId;
  }

  @override
  Widget build(BuildContext context) {
    final strings = ref.watch(appStringsProvider);
    final tokens = context.tokens;
    final text = FrameText.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: FrameSpace.x1,
      children: [
        for (final (index, reference) in widget.references.indexed)
          DecoratedBox(
            decoration: BoxDecoration(
              color: tokens.surface,
              borderRadius: BorderRadius.circular(tokens.radiusSm),
              border: Border.all(color: tokens.border),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: FrameSpace.x2),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Semantics(
                    expanded: _open.contains(index),
                    child: FrameFocusRing(
                      child: Material(
                        type: MaterialType.transparency,
                        child: InkWell(
                          key: ValueKey('sent-reference-$index'),
                          borderRadius: BorderRadius.circular(tokens.radiusSm),
                          onTap: () => setState(() {
                            if (!_open.remove(index)) _open.add(index);
                          }),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: FrameSize.hitMin),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              spacing: FrameSpace.x1,
                              children: [
                                Icon(FrameIcons.addToChat.regular, size: FrameSize.iconSm, color: tokens.accent),
                                Flexible(
                                  child: Text(
                                    strings.surfaceReferenceChip(
                                      plainSurfaceText(reference.title),
                                      reference.revision,
                                      reference.selected,
                                    ),
                                    style: text.label.copyWith(color: tokens.textPrimary),
                                  ),
                                ),
                                Icon(
                                  (_open.contains(index) ? FrameIcons.chevronDown : FrameIcons.chevronRight).regular,
                                  size: FrameSize.iconSm,
                                  color: tokens.textSecondary,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (_open.contains(index)) ...[
                    Text(reference.lines.join('\n'), style: text.mono.copyWith(color: tokens.textSecondary)),
                    TextButton(
                      key: ValueKey('sent-reference-$index-go'),
                      onPressed: () => ref.read(surfaceAnswerProvider.notifier).state = (
                        sessionId: widget.sessionId,
                        toolCallId: _answerOf(reference),
                        entryId: null,
                      ),
                      child: Text(strings.surfaceReferenceGoTo),
                    ),
                  ],
                ],
              ),
            ),
          ),
      ],
    );
  }
}
