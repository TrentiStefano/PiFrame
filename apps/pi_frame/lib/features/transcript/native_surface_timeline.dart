import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame_protocol/pi_frame_protocol.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import '../../data/language/language_settings.dart';
import '../../data/language/strings_transcript.dart';
import '../../domain/session/surface_diagram.dart';

/// Ordered entries down a line, in the order Pi listed them. A status is said in words and by icon, never by colour
/// alone.
class NativeSurfaceTimeline extends ConsumerWidget {
  const NativeSurfaceTimeline({super.key, required this.timeline});

  final SurfaceTimeline timeline;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = ref.watch(appStringsProvider);
    final tokens = context.tokens;
    final text = FrameText.of(context);
    Widget words(String value, TextStyle style) => Text(
      value,
      textDirection: isRightToLeft(value) ? TextDirection.rtl : TextDirection.ltr,
      textAlign: TextAlign.start,
      style: style,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: FrameSpace.x2,
      children: [
        Text(timeline.label, style: text.label.copyWith(color: tokens.textPrimary)),
        Text(timeline.summary, style: text.body.copyWith(color: tokens.textSecondary)),
        for (final entry in timeline.entries)
          MergeSemantics(
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: BorderDirectional(
                  start: BorderSide(color: tokens.border, width: FrameSpace.x1 / 2),
                ),
              ),
              child: Padding(
                padding: const EdgeInsetsDirectional.only(start: FrameSpace.x3),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    words(entry.time, text.caption.copyWith(color: tokens.textMuted)),
                    words(entry.title, text.bodyLarge.copyWith(color: tokens.textPrimary)),
                    if (entry.detail.isNotEmpty) words(entry.detail, text.body.copyWith(color: tokens.textSecondary)),
                    if (entry.status != 'none') _status(context, entry.status, strings),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _status(BuildContext context, String status, AppStrings strings) {
    final tokens = context.tokens;
    final (icon, color) = switch (status) {
      'done' => (FrameIcons.check, tokens.success),
      'current' => (FrameIcons.info, tokens.info),
      'upcoming' => (FrameIcons.history, tokens.textSecondary),
      _ => (FrameIcons.warning, tokens.warning),
    };
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: FrameSpace.x1,
      children: [
        Icon(icon.regular, size: FrameSize.iconSm, color: color),
        Text(strings.surfaceTimelineStatus(status), style: FrameText.of(context).label.copyWith(color: color)),
      ],
    );
  }
}
