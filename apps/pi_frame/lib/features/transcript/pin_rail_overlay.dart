import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable, listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import '../../data/daemon/pin_rail_provider.dart';
import '../../data/daemon/remote_mode_provider.dart';
import '../../data/language/language_settings.dart';
import '../../data/language/strings_transcript.dart';
import '../../domain/session/pin_rail.dart';
import '../../domain/session/transcript_grouping.dart' show normalizeTimestampToMs;
import '../../ui/frame_anchored_menu.dart';
import '../../ui/frame_snack_bar.dart';
import '../../ui/row_context_menu.dart';
import 'history_track.dart';

/// The narrowest window with the pin rail: below it the single-pane layout lists pins from the header instead.
const double kPinRailMinLayoutWidth = 900;

/// Width of the rail at the right edge of the transcript: it lies over the scrollbar track and adds no width.
const double kPinRailWidth = 12;

/// Height of a tick's target, and the closest two ticks may sit before they merge into one.
const double kPinRailTickSpacing = 8;

/// Length and thickness of a drawn tick. A pinned tick is thicker, so it reads without its colour too.
const double _tickLength = 8;
const double _promptTickThickness = 2;
const double _pinnedTickThickness = 3;

/// Opacity of a prompt's faint tick.
const double _promptTickOpacity = 0.5;

/// Width of the hover card.
const double _cardWidth = 280;

/// The time of day of a pin mark's message, or an empty string when the daemon sent none.
String pinMarkTime(BuildContext context, int? timestamp) {
  if (timestamp == null || timestamp <= 0) return '';
  final time = DateTime.fromMillisecondsSinceEpoch(normalizeTimestampToMs(timestamp));
  return MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(time));
}

/// The pin rail (#249, GLOSSARY.md): a faint tick for each user prompt of the current branch and a bright one for
/// each pinned message, placed by the message's position in the branch. Hovering a tick shows its card; a click or
/// Enter jumps to its message through [onJump].
class PinRailOverlay extends ConsumerStatefulWidget {
  final String sessionId;
  final ValueChanged<String> onJump;

  const PinRailOverlay({super.key, required this.sessionId, required this.onJump});

  @override
  ConsumerState<PinRailOverlay> createState() => _PinRailOverlayState();
}

class _PinRailOverlayState extends ConsumerState<PinRailOverlay> {
  _PinRailTickButtonState? _active;

  void _enter(_PinRailTickButtonState tick) {
    if (_active == tick) return;
    _active?._dismiss();
    _active = tick;
  }

  @override
  Widget build(BuildContext context) {
    final rail = ref.watch(pinRailFamily(widget.sessionId));
    // A height change moves every tick but only merges or splits some.
    // Reuse the unchanged targets for this rail snapshot.
    var buttons = <String, LayoutId>{};
    LayoutId button(PinRailTick tick) {
      final id = tick.primary.entryId;
      final previous = buttons[id];
      if (previous != null && listEquals((previous.child as _PinRailTickButton).tick.marks, tick.marks)) {
        return previous;
      }
      return LayoutId(
        id: id,
        key: ValueKey('pin-rail-tick-$id'),
        child: _PinRailTickButton(sessionId: widget.sessionId, tick: tick, onJump: widget.onJump, rail: this),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final ticks = layoutPinRail(rail, trackHeight: constraints.maxHeight, minSpacing: kPinRailTickSpacing);
        buttons = {for (final tick in ticks) tick.primary.entryId: button(tick)};
        return SizedBox(
          width: kPinRailWidth * 2,
          height: constraints.maxHeight,
          // Tab walks the ticks top to bottom, then leaves the rail.
          child: FocusTraversalGroup(
            policy: WidgetOrderTraversalPolicy(),
            child: CustomMultiChildLayout(
              delegate: _TickLayout(ticks, HistoryTrack.rangeOf(context)),
              children: buttons.values.toList(),
            ),
          ),
        );
      },
    );
  }
}

/// Move the entire target so pointer and keyboard geometry follow its ink.
class _TickLayout extends MultiChildLayoutDelegate {
  _TickLayout(this.ticks, this.range) : super(relayout: range);
  final List<PinRailTick> ticks;
  final ValueListenable<ThumbRange> range;

  @override
  void performLayout(Size size) {
    final thumb = range.value;
    const half = kPinRailTickSpacing / 2;
    final constraints = BoxConstraints.tight(const Size(kPinRailWidth, kPinRailTickSpacing));
    for (final tick in ticks) {
      final id = tick.primary.entryId;
      layoutChild(id, constraints);
      final distance = (tick.offset - thumb.top - thumb.length / 2).abs() - thumb.length / 2 - half;
      final t = (1 - distance / 32).clamp(0.0, 1.0);
      final shift = thumb.length == 0 ? 0.0 : kPinRailWidth * t * t * (3 - 2 * t);
      positionChild(id, Offset(size.width - kPinRailWidth - shift, tick.offset - half));
    }
  }

  @override
  bool shouldRelayout(_TickLayout oldDelegate) => oldDelegate.ticks != ticks || oldDelegate.range != range;
}

class _PinRailTickButton extends ConsumerStatefulWidget {
  final String sessionId;
  final PinRailTick tick;
  final ValueChanged<String> onJump;

  final _PinRailOverlayState rail;

  const _PinRailTickButton({required this.rail, required this.sessionId, required this.tick, required this.onJump});

  @override
  ConsumerState<_PinRailTickButton> createState() => _PinRailTickButtonState();
}

class _PinRailTickButtonState extends ConsumerState<_PinRailTickButton> {
  final _card = OverlayPortalController();
  Timer? _hoverTimer;
  bool _overTick = false;
  bool _overCard = false;

  @override
  void dispose() {
    _hoverTimer?.cancel();
    if (widget.rail._active == this) widget.rail._active = null;
    super.dispose();
  }

  /// Opens the card after the tooltip wait while the pointer rests on the tick, and closes it once the pointer has
  /// left both the tick and the card for as long.
  void _hoverChanged() {
    _hoverTimer?.cancel();
    final over = _overTick || _overCard;
    if (over == _card.isShowing) return;
    _hoverTimer = Timer(FrameMotionTokens.tooltipWait, () {
      if (!mounted) return;
      if (_overTick || _overCard) {
        _card.show();
      } else {
        _card.hide();
      }
    });
  }

  void _dismiss() {
    _hoverTimer?.cancel();
    _overCard = false;
    _overTick = false;
    if (_card.isShowing) _card.hide();
  }

  void _jump(String entryId) {
    _dismiss();
    widget.onJump(entryId);
  }

  Future<void> _unpin(String entryId) async {
    final strings = ref.read(appStringsProvider);
    try {
      await ref.read(pinRailFamily(widget.sessionId).notifier).setPinned(entryId, pinned: false);
    } on PinRequiresControlMode {
      if (mounted) FrameSnackBar.show(context, message: strings.transcriptPinNeedsControl);
    } catch (error) {
      if (mounted) FrameSnackBar.show(context, message: strings.transcriptPinFailed(error), isError: true);
    }
  }

  /// The context-menu key, or a secondary click, on a pinned tick: Unpin for each pinned message it holds.
  Future<void> _openMenu(Rect anchor) async {
    final pinned = widget.tick.marks.where((mark) => mark.pinned).toList();
    if (pinned.isEmpty || !ref.read(remoteModeProvider).canControl) return;
    final strings = ref.read(appStringsProvider);
    final entryId = await showFrameMenu<String>(
      context: context,
      name: strings.transcriptUnpinMessage,
      anchor: anchor,
      entries: [
        for (final mark in pinned)
          FrameMenuItem(
            value: mark.entryId,
            icon: FrameIcons.pin.regular,
            label: pinned.length == 1 ? strings.transcriptUnpinMessage : '${strings.pinRailUnpin}: ${mark.excerpt}',
          ),
      ],
    );
    if (entryId != null) await _unpin(entryId);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final strings = ref.watch(appStringsProvider);
    final tick = widget.tick;
    final primary = tick.primary;
    final label = primary.pinned
        ? strings.pinRailPinnedLabel(primary.excerpt)
        : strings.pinRailPromptLabel(primary.excerpt);
    return Semantics(
      container: true,
      button: true,
      label: label,
      // Closed cards need no leader layer. Compute the anchor only for
      // the open portal, in the coordinate system of its overlay.
      child: OverlayPortal.overlayChildLayoutBuilder(
        controller: _card,
        overlayChildBuilder: (context, info) {
          final anchor = MatrixUtils.transformPoint(
            info.childPaintTransform,
            Alignment.centerLeft.alongSize(info.childSize),
          );
          return CustomSingleChildLayout(
            delegate: _CardLayout(anchor),
            child: MouseRegion(
              onEnter: (_) {
                _overCard = true;
                _hoverChanged();
              },
              onExit: (_) {
                _overCard = false;
                _hoverChanged();
              },
              child: _PinRailCard(
                marks: tick.marks,
                canUnpin: ref.watch(remoteModeProvider).canControl,
                onJump: _jump,
                onUnpin: (entryId) => unawaited(_unpin(entryId)),
              ),
            ),
          );
        },
        child: MouseRegion(
          onEnter: (_) {
            widget.rail._enter(this);
            _overTick = true;
            _hoverChanged();
          },
          onExit: (_) {
            _overTick = false;
            _hoverChanged();
          },
          child: Focus(
            canRequestFocus: false,
            skipTraversal: true,
            onKeyEvent: (node, event) {
              if (!isContextMenuKey(event) || !tick.pinned) return KeyEventResult.ignored;
              unawaited(_openMenu(rowAnchorRect(context)));
              return KeyEventResult.handled;
            },
            child: InkWell(
              onTap: () => _jump(primary.entryId),
              onSecondaryTapUp: (details) => unawaited(_openMenu(pointerAnchorRect(details.globalPosition))),
              borderRadius: BorderRadius.circular(tokens.radiusSm),
              focusColor: tokens.focusRing.withValues(alpha: _promptTickOpacity),
              hoverColor: tokens.textMuted.withValues(alpha: _promptTickOpacity / 2),
              child: ExcludeSemantics(
                child: Center(
                  child: Container(
                    width: _tickLength,
                    height: tick.pinned ? _pinnedTickThickness : _promptTickThickness,
                    decoration: BoxDecoration(
                      color: tick.pinned ? tokens.accent : tokens.textMuted.withValues(alpha: _promptTickOpacity),
                      borderRadius: BorderRadius.circular(tokens.radiusSm),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CardLayout extends SingleChildLayoutDelegate {
  const _CardLayout(this.anchor);
  final Offset anchor;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) => constraints.loosen();

  @override
  Offset getPositionForChild(Size size, Size childSize) => Offset(
    anchor.dx - FrameSpace.x2 - childSize.width,
    (anchor.dy - childSize.height / 2).clamp(0.0, size.height - childSize.height).toDouble(),
  );

  @override
  bool shouldRelayout(_CardLayout oldDelegate) => oldDelegate.anchor != anchor;
}

/// The card of a tick: each of its messages with its role, time and a one-line excerpt, Jump, and Unpin when it is
/// pinned.
class _PinRailCard extends ConsumerWidget {
  final List<PinRailMark> marks;
  final bool canUnpin;
  final ValueChanged<String> onJump;
  final ValueChanged<String> onUnpin;

  const _PinRailCard({required this.marks, required this.canUnpin, required this.onJump, required this.onUnpin});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = context.tokens;
    final text = FrameText.of(context);
    final strings = ref.watch(appStringsProvider);
    return Material(
      key: const ValueKey('pin-rail-card'),
      color: tokens.surfaceElevated,
      surfaceTintColor: FrameMenuTokens.surfaceTint,
      elevation: FrameMenuTokens.elevation,
      shadowColor: FrameMenuTokens.shadowColor,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(tokens.radiusMd),
        side: BorderSide(
          color: tokens.borderStrong.withValues(alpha: FrameMenuTokens.outlineOpacity),
          width: FrameMenuTokens.outlineWidth,
        ),
      ),
      child: SizedBox(
        width: _cardWidth,
        child: Padding(
          padding: const EdgeInsets.all(FrameSpace.x3),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (index, mark) in marks.indexed) ...[
                if (index > 0) const SizedBox(height: FrameSpace.x3),
                Row(
                  children: [
                    if (mark.pinned) ...[
                      Icon(FrameIcons.pin.fill, size: FrameSize.iconSm, color: tokens.accent),
                      const SizedBox(width: FrameSpace.x1),
                    ],
                    Text(
                      mark.role == 'assistant' ? strings.transcriptAssistant : strings.transcriptYou,
                      style: text.label.copyWith(color: tokens.textSecondary, fontWeight: FontWeight.w600),
                    ),
                    const Spacer(),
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
                const SizedBox(height: FrameSpace.x1),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    if (mark.pinned && canUnpin)
                      TextButton(onPressed: () => onUnpin(mark.entryId), child: Text(strings.pinRailUnpin)),
                    TextButton(onPressed: () => onJump(mark.entryId), child: Text(strings.pinRailJump)),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
