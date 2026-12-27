import 'package:material_ui/material_ui.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import '../../data/language/language_settings.dart';
import '../../data/language/strings_transcript.dart';
import '../../ui/frame_icon_action.dart';

/// Which revision the expanded view shows, with steps to the others. An older one is named as such and offers the
/// way back to the latest.
class SurfaceRevisionBar extends StatelessWidget {
  const SurfaceRevisionBar({
    super.key,
    required this.strings,
    required this.revision,
    required this.latest,
    required this.onPrevious,
    required this.onNext,
    required this.onLatest,
    this.edited = false,
  });

  /// The shown revision was saved from a reader's edit.
  final bool edited;

  final AppStrings strings;
  final int revision;
  final int latest;

  /// Null where there is no revision to step to.
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;
  final VoidCallback onLatest;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final text = FrameText.of(context);
    final older = revision < latest;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: FrameSpace.x2, vertical: FrameSpace.x1),
      child: Row(
        children: [
          FrameIconAction(
            key: const ValueKey('surface-revision-previous'),
            icon: FrameIcons.chevronLeft,
            tooltip: strings.surfaceRevisionPrevious,
            onPressed: onPrevious,
          ),
          FrameIconAction(
            key: const ValueKey('surface-revision-next'),
            icon: FrameIcons.chevronRight,
            tooltip: strings.surfaceRevisionNext,
            onPressed: onNext,
          ),
          const SizedBox(width: FrameSpace.x2),
          Expanded(
            child: Semantics(
              container: true,
              liveRegion: true,
              child: Text(
                [
                  older ? strings.surfaceRevisionOlder(revision, latest) : strings.surfaceRevisionOf(revision, latest),
                  if (edited) strings.surfaceRevisionEdited,
                ].join(' '),
                style: text.label.copyWith(color: older ? tokens.warning : tokens.textMuted),
              ),
            ),
          ),
          if (older)
            TextButton(
              key: const ValueKey('surface-revision-latest'),
              onPressed: onLatest,
              child: Text(strings.surfaceRevisionLatest),
            ),
        ],
      ),
    );
  }
}
