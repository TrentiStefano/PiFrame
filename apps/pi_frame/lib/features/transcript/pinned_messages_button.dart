import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import '../../data/daemon/pin_rail_provider.dart';
import '../../data/language/language_settings.dart';
import '../../data/language/strings_transcript.dart';
import '../../domain/session/pin_rail.dart';
import '../../ui/frame_anchored_menu.dart';
import '../../ui/frame_icon_action.dart';
import 'pin_rail_overlay.dart';

/// The pin button of the single-pane layout (#250): below [kPinRailMinLayoutWidth] there is no pin rail, so the
/// chat pane header shows this button while the current branch has a pinned message. It opens an anchored menu of
/// the pinned messages in transcript order, each with its role, time and a one-line excerpt; choosing one jumps to
/// it through [onJump].
class PinnedMessagesButton extends ConsumerWidget {
  final String sessionId;
  final ValueChanged<String> onJump;

  const PinnedMessagesButton({super.key, required this.sessionId, required this.onJump});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (MediaQuery.sizeOf(context).width >= kPinRailMinLayoutWidth) return const SizedBox.shrink();
    final pinned = ref.watch(pinRailFamily(sessionId).select(_pinnedMarks));
    if (pinned.isEmpty) return const SizedBox.shrink();
    final strings = ref.watch(appStringsProvider);
    return Builder(
      builder: (context) => FrameIconAction(
        key: const ValueKey('pinned-messages-button'),
        icon: FrameIcons.pin,
        color: context.tokens.accent,
        tooltip: strings.pinnedMessagesButton(pinned.length),
        onPressed: () => unawaited(_open(context, strings, pinned)),
      ),
    );
  }

  /// The pinned marks of the rail, top to bottom.
  static List<PinRailMark> _pinnedMarks(PinRail rail) =>
      [...rail.marks.where((mark) => mark.pinned)]..sort((a, b) => a.position.compareTo(b.position));

  Future<void> _open(BuildContext context, AppStrings strings, List<PinRailMark> pinned) async {
    final entryId = await showFrameMenu<String>(
      context: context,
      name: strings.pinnedMessagesMenu,
      entries: [
        for (final mark in pinned)
          FrameMenuItem.custom(
            key: ValueKey('pinned-messages-item-${mark.entryId}'),
            value: mark.entryId,
            child: _PinnedMessageRow(mark: mark, strings: strings),
          ),
      ],
    );
    if (entryId != null) onJump(entryId);
  }
}

/// One pinned message in the menu: its role and time, then a one-line excerpt.
class _PinnedMessageRow extends StatelessWidget {
  final PinRailMark mark;
  final AppStrings strings;

  const _PinnedMessageRow({required this.mark, required this.strings});

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final text = FrameText.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Icon(FrameIcons.pin.fill, size: FrameSize.iconSm, color: tokens.accent),
            const SizedBox(width: FrameSpace.x1),
            // The role gives way first, so the time stays whole with wide fonts or large text.
            Expanded(
              child: Text(
                mark.role == 'assistant' ? strings.transcriptAssistant : strings.transcriptYou,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: text.label.copyWith(color: tokens.textSecondary, fontWeight: FontWeight.w600),
              ),
            ),
            const SizedBox(width: FrameSpace.x2),
            Text(pinMarkTime(context, mark.timestamp), style: text.caption.copyWith(color: tokens.textMuted)),
          ],
        ),
        const SizedBox(height: FrameSpace.x1),
        Text(
          mark.excerpt,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: text.body.copyWith(color: tokens.textPrimary),
        ),
      ],
    );
  }
}
