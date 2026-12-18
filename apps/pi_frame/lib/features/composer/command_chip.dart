import 'package:material_ui/material_ui.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import '../../ui/frame_activity_indicator.dart';
import '../../ui/frame_icon_action.dart';
import '../../ui/motion.dart';
import '../../ui/text_highlights.dart';

/// A Pi slash command staged in the composer. It is a separate token, never text: what is left in
/// the text field is only the command's arguments. Without [onRemove] it is the read-only chip a sent
/// message shows for the command it ran: no remove control and no entrance animation.
class ComposerCommandChip extends StatefulWidget {
  const ComposerCommandChip({
    super.key,
    required this.name,
    required this.sourceLabel,
    this.removeTooltip,
    this.running = false,
    this.onRemove,
    this.highlights = TextHighlights.none,
  });

  final String name;
  final String sourceLabel;
  final String? removeTooltip;
  final bool running;
  final VoidCallback? onRemove;

  /// The ranges of [name] that chat search highlights; the slash before it is never highlighted.
  final TextHighlights highlights;

  @override
  State<ComposerCommandChip> createState() => _ComposerCommandChipState();
}

class _ComposerCommandChipState extends State<ComposerCommandChip> with SingleTickerProviderStateMixin {
  // One pass: pop in (first 40%), then the accent glow fades out.
  late final AnimationController _intro = AnimationController(vsync: this, duration: FrameMotion.panel)
    ..value = widget.onRemove == null ? 1 : 0
    ..forward();
  late final Animation<double> _scale = CurvedAnimation(
    parent: _intro,
    curve: const Interval(0, 0.4, curve: FrameMotion.enterCurve),
  );
  late final Animation<double> _glow = CurvedAnimation(
    parent: _intro,
    curve: const Interval(0.15, 1, curve: FrameMotion.enterCurve),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) _intro.value = 1;
  }

  @override
  void dispose() {
    _intro.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Semantics(
      label: '/${widget.name}',
      button: false,
      child: AnimatedBuilder(
        animation: _intro,
        builder: (context, child) => Transform.scale(
          scale: 0.7 + 0.3 * _scale.value,
          alignment: Alignment.centerLeft,
          child: Opacity(
            opacity: _scale.value.clamp(0.0, 1.0),
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(tokens.radiusSm + 2),
                boxShadow: [
                  BoxShadow(
                    color: tokens.accent.withValues(alpha: 0.45 * (1 - _glow.value)),
                    blurRadius: 14 * (1 - _glow.value),
                    spreadRadius: 1.5 * (1 - _glow.value),
                  ),
                ],
              ),
              child: child,
            ),
          ),
        ),
        child: AnimatedContainer(
          duration: FrameMotion.small,
          curve: FrameMotion.enterCurve,
          // No vertical padding: the 28 px remove control sets the chip height.
          padding: widget.onRemove == null
              ? const EdgeInsets.fromLTRB(6, 4, 6, 4)
              : const EdgeInsets.fromLTRB(6, 0, 2, 0),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [
                tokens.accent.withValues(alpha: widget.running ? 0.32 : 0.22),
                tokens.accent.withValues(alpha: 0.08),
              ],
            ),
            borderRadius: BorderRadius.circular(tokens.radiusSm + 2),
            border: Border.all(color: tokens.accent.withValues(alpha: 0.55)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedSwitcher(
                duration: FrameMotion.small,
                transitionBuilder: (child, animation) => ScaleTransition(
                  scale: animation,
                  child: FadeTransition(opacity: animation, child: child),
                ),
                child: widget.running
                    ? SizedBox(
                        key: const ValueKey('running'),
                        width: 13,
                        height: 13,
                        child: FrameActivityIndicator(size: 13, strokeWidth: 1.8, color: tokens.accent),
                      )
                    : Icon(
                        FrameIcons.terminalWindow.regular,
                        key: const ValueKey('idle'),
                        size: FrameSize.iconSm,
                        color: tokens.accent,
                      ),
              ),
              const SizedBox(width: 5),
              Text.rich(
                TextSpan(
                  children: [
                    const TextSpan(text: '/'),
                    markTextSpan(TextSpan(text: widget.name), widget.highlights, tokens),
                  ],
                ),
                style: FrameText.of(context).label.copyWith(
                  color: tokens.textPrimary,
                  fontFamily: tokens.monoFontFamily,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                decoration: BoxDecoration(
                  color: tokens.accent.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(tokens.radiusSm),
                ),
                child: Text(
                  widget.sourceLabel,
                  style: FrameText.of(context).caption
                      .copyWith(color: tokens.accent, fontWeight: FontWeight.w600, letterSpacing: 0.3),
                ),
              ),
              if (widget.onRemove case final onRemove?) ...[
                const SizedBox(width: 2),
                // A focusable 28 px control (plan 6.1, 2.6): reachable by Tab and Enter.
                FrameIconAction(
                  key: const ValueKey('composer-command-chip-remove'),
                  icon: FrameIcons.close,
                  tooltip: widget.removeTooltip ?? '',
                  onPressed: widget.running ? null : onRemove,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
