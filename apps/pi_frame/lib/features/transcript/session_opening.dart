import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import '../../data/daemon/daemon_providers.dart';
import '../../data/language/language_settings.dart';
import '../../data/language/strings_transcript.dart';
import '../../ui/motion.dart';

/// The chat while a session's first snapshot is on its way (#233): the session title and a few placeholder message
/// rows, so opening a session never shows the empty-chat view. The rows pulse slowly in their own repaint boundary
/// and hold still under reduced motion.
class SessionOpening extends ConsumerStatefulWidget {
  const SessionOpening({super.key, required this.sessionId});

  final String sessionId;

  /// Placeholder messages, top to bottom: whether the row is the user's (right-aligned) and its bar widths as
  /// fractions of the column.
  /// The width of the transcript column, so the rows sit where the messages will.
  static const columnWidth = 820.0;

  static const rows = [
    (user: true, lines: [0.45]),
    (user: false, lines: [0.9, 0.8, 0.55]),
    (user: true, lines: [0.35]),
    (user: false, lines: [0.85, 0.6]),
  ];

  @override
  ConsumerState<SessionOpening> createState() => _SessionOpeningState();
}

class _SessionOpeningState extends ConsumerState<SessionOpening> with SingleTickerProviderStateMixin {
  // One fade out and back in takes the pulse-loop token, like the other loops.
  late final AnimationController _pulse = AnimationController(vsync: this, duration: FrameMotion.pulseLoop ~/ 2);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (FrameMotion.reduced(context)) {
      _pulse
        ..stop()
        ..value = 0;
    } else if (!_pulse.isAnimating) {
      _pulse.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final text = FrameText.of(context);
    final title = ref.watch(sessionDisplayNameProvider(widget.sessionId));
    final bar = BoxDecoration(color: tokens.surfaceElevated, borderRadius: BorderRadius.circular(tokens.radiusSm));
    return Semantics(
      label: ref.watch(appStringsProvider).loadingConversation,
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: SessionOpening.columnWidth),
          child: Padding(
            padding: const EdgeInsets.all(FrameSpace.x4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ExcludeSemantics(
                  child: Text(
                    title,
                    key: const ValueKey('session-opening-title'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: text.title.copyWith(color: tokens.textMuted),
                  ),
                ),
                const SizedBox(height: FrameSpace.x6),
                RepaintBoundary(
                  child: FadeTransition(
                    key: const ValueKey('session-opening-pulse'),
                    opacity: Tween<double>(begin: 1, end: 0.45).animate(_pulse),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final row in SessionOpening.rows)
                          Padding(
                            padding: const EdgeInsets.only(bottom: FrameSpace.x6),
                            child: Column(
                              crossAxisAlignment: row.user ? CrossAxisAlignment.end : CrossAxisAlignment.start,
                              children: [
                                for (final line in row.lines)
                                  FractionallySizedBox(
                                    widthFactor: line,
                                    child: Padding(
                                      padding: const EdgeInsets.only(bottom: FrameSpace.x2),
                                      child: DecoratedBox(
                                        decoration: bar,
                                        child: const SizedBox(height: FrameSpace.x3),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
