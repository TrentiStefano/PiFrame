import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart' show computeHitSlop, kPrimaryButton, kSecondaryMouseButton;
import 'package:flutter/services.dart';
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
import '../../ui/frame_icon_action.dart';
import '../../ui/frame_snack_bar.dart';
import '../../ui/motion.dart';
import '../../ui/row_context_menu.dart';

/// The narrowest window with the pin rail: below it the single-pane layout lists pins from the header instead.
const double kPinRailMinLayoutWidth = 900;

/// Width of the rail at the left edge of the transcript: it lies in the transcript's side padding and adds no width.
const double kPinRailWidth = FrameSpace.x6;

/// Distance between two ticks, and the height of each tick's target.
const double kPinRailTickSpacing = 8;

/// Space kept free above and below the column of ticks.
const double _railMargin = FrameSpace.x6;

/// The most of the rail's height the column may take: a long session merges ticks rather than drawing a ruler.
const double _columnShare = 0.5;

/// Distance of the ticks from the rail's left edge.
const double _tickInset = 6;

/// Tick lengths: at rest, while its message is on screen, and at the centre of the pointer's magnification.
const double _restLength = 8;
const double _visibleLength = 12;
const double _hoverLength = kPinRailWidth - _tickInset;

/// A pinned tick is thicker, so it reads without its colour too.
const double _promptThickness = 2;
const double _pinnedThickness = 3;

/// Opacity of a tick at rest and while its message is on screen.
const double _promptRestOpacity = 0.3;
const double _promptVisibleOpacity = 0.75;
const double _pinnedRestOpacity = 0.6;

/// Distance from the pointer over which neighbouring ticks grow.
const double _magnifyRadius = 40;

/// Width of the preview card, and its gap from the rail.
const double _cardWidth = 320;
const double _cardGap = FrameSpace.x1;

/// The most messages a merged tick's card lists.
const int _cardMarks = 4;

/// How long the preview stays after the pointer has left both the rail and the card.
const Duration _closeDelay = FrameMotionTokens.small;

/// The time of day of a pin mark's message, or an empty string when the daemon sent none.
String pinMarkTime(BuildContext context, int? timestamp) {
  if (timestamp == null || timestamp <= 0) return '';
  final time = DateTime.fromMillisecondsSinceEpoch(normalizeTimestampToMs(timestamp));
  return MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(time));
}

/// The pin rail (#249, GLOSSARY.md), the transcript's message navigator: a compact column of ticks at the left edge,
/// one for each user prompt of the current branch and each pinned message, in branch order. Ticks of the messages on
/// screen are brighter. The pointer magnifies the ticks near it; resting on one previews its message in a card that
/// can pin or unpin it. A click, or Enter on a focused tick, jumps to the message through [onJump].
///
/// The rail never moves with the scroll position: [visibleEntries] only repaints it.
class PinRailOverlay extends ConsumerStatefulWidget {
  final String sessionId;
  final ValueChanged<String> onJump;

  /// Entry ids of the messages laid out in the viewport.
  final ValueListenable<Set<String>> visibleEntries;

  const PinRailOverlay({super.key, required this.sessionId, required this.onJump, required this.visibleEntries});

  @override
  ConsumerState<PinRailOverlay> createState() => _PinRailOverlayState();
}

class _PinRailOverlayState extends ConsumerState<PinRailOverlay> with SingleTickerProviderStateMixin {
  late final AnimationController _magnify = AnimationController(vsync: this, duration: FrameMotion.small);
  final _pointer = ValueNotifier<double?>(null);
  final _focused = ValueNotifier<int?>(null);

  /// The first entry of the tick whose card is open.
  final _previewed = ValueNotifier<String?>(null);
  final _card = OverlayPortalController();
  Timer? _openTimer;
  Timer? _closeTimer;
  String? _pending;
  bool _overRail = false;
  bool _overCard = false;
  bool _reduced = false;

  PinRail? _laidRail;
  double? _laidHeight;
  List<PinRailTick> _ticks = const [];

  /// Distance of the column's track from the top of the rail.
  double _origin = 0;

  @override
  void dispose() {
    _openTimer?.cancel();
    _closeTimer?.cancel();
    _magnify.dispose();
    _pointer.dispose();
    _focused.dispose();
    _previewed.dispose();
    super.dispose();
  }

  /// The press the rail is following: a click on a tick acts on release, unless the pointer moved away first.
  ({int pointer, int buttons, Offset at})? _press;

  void _pressDown(PointerDownEvent event) =>
      _press = (pointer: event.pointer, buttons: event.buttons, at: event.localPosition);

  void _pressMove(PointerMoveEvent event) {
    final press = _press;
    if (press == null || event.pointer != press.pointer) return;
    final slop = computeHitSlop(event.kind, MediaQuery.maybeGestureSettingsOf(context));
    if ((event.localPosition - press.at).distance > slop) _press = null;
  }

  void _pressUp(PointerUpEvent event, double top) {
    final press = _press;
    _press = null;
    if (press == null || event.pointer != press.pointer) return;
    final ticks = _ticks;
    final index = _nearest(event.localPosition.dy + top);
    if (index < 0) return;
    if (press.buttons & kSecondaryMouseButton != 0) {
      unawaited(_openMenu(ticks[index], pointerAnchorRect(event.position)));
    } else if (press.buttons & kPrimaryButton != 0) {
      // A tap without a hover before it (touch) still moves an open preview to its tick.
      if (_card.isShowing) _previewed.value = ticks[index].marks.first.entryId;
      widget.onJump(ticks[index].primary.entryId);
    }
  }

  int _nearest(double y) {
    if (_ticks.isEmpty) return -1;
    final first = _origin + _ticks.first.offset;
    return ((y - first) / kPinRailTickSpacing).round().clamp(0, _ticks.length - 1);
  }

  void _setMagnified(bool on) {
    if (_reduced) {
      _magnify.value = on ? 1 : 0;
    } else if (on) {
      unawaited(_magnify.forward());
    } else {
      unawaited(_magnify.reverse());
    }
  }

  void _hover(double y) {
    final index = _nearest(y);
    if (index < 0) return;
    _pointer.value = y;
    _closeTimer?.cancel();
    if (!_overRail) {
      _overRail = true;
      _setMagnified(true);
    }
    final id = _ticks[index].marks.first.entryId;
    if (_card.isShowing) {
      _previewed.value = id;
      return;
    }
    _pending = id;
    _openTimer ??= Timer(FrameMotionTokens.tooltipWait, () {
      _openTimer = null;
      if (!mounted || !_overRail || _pending == null) return;
      _show(_pending!);
    });
  }

  void _show(String id) {
    _previewed.value = id;
    if (!_card.isShowing) _card.show();
  }

  void _leaveRail() {
    _overRail = false;
    _setMagnified(false);
    _openTimer?.cancel();
    _openTimer = null;
    _scheduleClose();
  }

  void _scheduleClose() {
    _closeTimer?.cancel();
    _closeTimer = Timer(_closeDelay, () {
      if (!mounted || _overRail || _overCard || _focused.value != null) return;
      _dismiss();
    });
  }

  void _dismiss() {
    _openTimer?.cancel();
    _openTimer = null;
    _closeTimer?.cancel();
    _overCard = false;
    _pending = null;
    _previewed.value = null;
    if (_card.isShowing) _card.hide();
  }

  Future<void> _setPinned(PinRailMark mark, bool pinned) async {
    final strings = ref.read(appStringsProvider);
    try {
      await ref.read(pinRailFamily(widget.sessionId).notifier).setPinned(mark.entryId, pinned: pinned);
    } on PinRequiresControlMode {
      if (mounted) FrameSnackBar.show(context, message: strings.transcriptPinNeedsControl);
    } catch (error) {
      if (mounted) FrameSnackBar.show(context, message: strings.transcriptPinFailed(error), isError: true);
    }
  }

  /// The context-menu key, or a secondary click, on a tick: Pin or Unpin for each message it holds.
  Future<void> _openMenu(PinRailTick tick, Rect anchor) async {
    if (!ref.read(remoteModeProvider).canControl) return;
    final strings = ref.read(appStringsProvider);
    final marks = tick.marks.take(_cardMarks).toList();
    final single = marks.length == 1;
    final entryId = await showFrameMenu<String>(
      context: context,
      name: strings.pinnedMessagesMenu,
      anchor: anchor,
      entries: [
        for (final mark in marks)
          FrameMenuItem(
            value: mark.entryId,
            icon: mark.pinned ? FrameIcons.pin.fill : FrameIcons.pin.regular,
            label: single
                ? (mark.pinned ? strings.transcriptUnpinMessage : strings.transcriptPinMessage)
                : '${mark.pinned ? strings.pinRailUnpin : strings.pinRailPin}: ${mark.excerpt}',
          ),
      ],
    );
    if (entryId == null) return;
    final mark = marks.firstWhere((mark) => mark.entryId == entryId);
    await _setPinned(mark, !mark.pinned);
  }

  void _focusChanged(int index, bool focused) {
    if (focused) {
      _focused.value = index;
      _show(_ticks[index].marks.first.entryId);
    } else if (_focused.value == index) {
      _focused.value = null;
      _scheduleClose();
    }
  }

  @override
  Widget build(BuildContext context) {
    _reduced = FrameMotion.reduced(context);
    final rail = ref.watch(pinRailFamily(widget.sessionId));
    final strings = ref.watch(appStringsProvider);
    final tokens = context.tokens;
    return LayoutBuilder(
      builder: (context, constraints) {
        final height = constraints.maxHeight;
        if (!identical(rail, _laidRail) || height != _laidHeight) {
          _laidRail = rail;
          _laidHeight = height;
          final track = math.max(0.0, math.min(height - 2 * _railMargin, height * _columnShare));
          _origin = (height - track) / 2;
          _ticks = layoutPinRail(rail, trackHeight: track, pitch: kPinRailTickSpacing);
        }
        final ticks = _ticks;
        if (ticks.isEmpty) return SizedBox(width: kPinRailWidth, height: height);
        final top = _origin + ticks.first.offset - kPinRailTickSpacing;
        final bottom = _origin + ticks.last.offset + kPinRailTickSpacing;
        return OverlayPortal.overlayChildLayoutBuilder(
          controller: _card,
          overlayChildBuilder: (context, info) => _buildCard(info),
          child: SizedBox(
            width: kPinRailWidth,
            height: height,
            child: Stack(
              children: [
                Positioned.fill(
                  child: RepaintBoundary(
                    child: CustomPaint(
                      painter: _RailPainter(
                        ticks: ticks,
                        origin: _origin,
                        pointer: _pointer,
                        magnify: _magnify,
                        focused: _focused,
                        previewed: _previewed,
                        visible: widget.visibleEntries,
                        reduced: _reduced,
                        prompt: tokens.textPrimary,
                        pinned: tokens.accent,
                        focusRing: tokens.focusRing,
                      ),
                    ),
                  ),
                ),
                // One target for the pointer over the whole column: the nearest tick takes the input, so the gaps
                // between ticks never drop the hover and magnified ticks never move their targets.
                Positioned(
                  top: top,
                  height: bottom - top,
                  left: 0,
                  right: 0,
                  child: MouseRegion(
                    cursor: SystemMouseCursors.click,
                    onEnter: (event) => _hover(event.localPosition.dy + top),
                    onHover: (event) => _hover(event.localPosition.dy + top),
                    onExit: (_) => _leaveRail(),
                    child: Listener(
                      behavior: HitTestBehavior.opaque,
                      onPointerDown: _pressDown,
                      onPointerMove: _pressMove,
                      onPointerCancel: (_) => _press = null,
                      onPointerUp: (event) => _pressUp(event, top),
                      // Tab walks the ticks top to bottom, then leaves the rail.
                      child: FocusTraversalGroup(
                        policy: WidgetOrderTraversalPolicy(),
                        child: Stack(
                          children: [
                            for (final (index, tick) in ticks.indexed)
                              Positioned(
                                key: ValueKey('pin-rail-tick-${tick.primary.entryId}'),
                                top: _origin + tick.offset - kPinRailTickSpacing / 2 - top,
                                left: 0,
                                width: kPinRailWidth,
                                height: kPinRailTickSpacing,
                                child: _TickTarget(
                                  label: tick.primary.pinned
                                      ? strings.pinRailPinnedLabel(tick.primary.excerpt)
                                      : strings.pinRailPromptLabel(tick.primary.excerpt),
                                  onActivate: () => widget.onJump(tick.primary.entryId),
                                  onMenu: (anchor) => unawaited(_openMenu(tick, anchor)),
                                  onFocusChange: (focused) => _focusChanged(index, focused),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  // The overlay may sit above the transcript's media query: use the rail's own motion setting.
  Duration get _fade => _reduced ? FrameMotion.crossFade : FrameMotion.micro;

  Widget _buildCard(OverlayChildLayoutInfo info) {
    final rail = MatrixUtils.transformRect(info.childPaintTransform, Offset.zero & info.childSize);
    return ValueListenableBuilder<String?>(
      valueListenable: _previewed,
      builder: (context, id, _) {
        final tick = id == null ? null : _ticks.where((tick) => tick.holds(id)).firstOrNull;
        if (tick == null) {
          // An unpinned answer leaves the rail with its card.
          if (id != null) WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _dismiss() : null);
          return const SizedBox.shrink();
        }
        final center = rail.top + _origin + tick.offset;
        return TweenAnimationBuilder<double>(
          tween: Tween(end: center),
          duration: _reduced ? FrameMotion.instant : FrameMotion.micro,
          curve: FrameMotion.enterCurve,
          builder: (context, center, child) => CustomSingleChildLayout(
            delegate: _CardLayout(left: rail.right + _cardGap, center: center, top: rail.top, bottom: rail.bottom),
            child: child,
          ),
          child: MouseRegion(
            onEnter: (_) {
              _overCard = true;
              _closeTimer?.cancel();
            },
            onExit: (_) {
              _overCard = false;
              _scheduleClose();
            },
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: 1),
              duration: _fade,
              builder: (context, opacity, child) => Opacity(opacity: opacity, child: child),
              child: AnimatedSwitcher(
                duration: _fade,
                layoutBuilder: (current, previous) =>
                    Stack(alignment: Alignment.centerLeft, children: [...previous, ?current]),
                child: _PinRailCard(
                  key: ValueKey(tick.marks.first.entryId),
                  marks: tick.marks,
                  onJump: widget.onJump,
                  onPin: (mark) => unawaited(_setPinned(mark, !mark.pinned)),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// A tick's place in focus and semantics order, and its fixed target. The rail paints the tick and handles the pointer.
class _TickTarget extends StatelessWidget {
  const _TickTarget({required this.label, required this.onActivate, required this.onMenu, required this.onFocusChange});

  final String label;
  final VoidCallback onActivate;
  final ValueChanged<Rect> onMenu;
  final ValueChanged<bool> onFocusChange;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    button: true,
    label: label,
    onTap: onActivate,
    child: Focus(
      onFocusChange: onFocusChange,
      onKeyEvent: (node, event) {
        if (isContextMenuKey(event)) {
          onMenu(rowAnchorRect(context));
          return KeyEventResult.handled;
        }
        if (event is! KeyDownEvent) return KeyEventResult.ignored;
        final key = event.logicalKey;
        if (key == LogicalKeyboardKey.enter ||
            key == LogicalKeyboardKey.numpadEnter ||
            key == LogicalKeyboardKey.space) {
          onActivate();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      // A target of its own in the pointer's path; the rail's pointer listener above it takes the input.
      child: const MetaData(behavior: HitTestBehavior.opaque, child: SizedBox.expand()),
    ),
  );
}

/// Paints every tick in one pass: the pointer's magnification, on-screen messages, pins and keyboard focus only
/// repaint this layer.
class _RailPainter extends CustomPainter {
  _RailPainter({
    required this.ticks,
    required this.origin,
    required this.pointer,
    required this.magnify,
    required this.focused,
    required this.previewed,
    required this.visible,
    required this.reduced,
    required this.prompt,
    required this.pinned,
    required this.focusRing,
  }) : super(repaint: Listenable.merge([pointer, magnify, focused, previewed, visible]));

  final List<PinRailTick> ticks;
  final double origin;
  final ValueListenable<double?> pointer;
  final Animation<double> magnify;
  final ValueListenable<int?> focused;
  final ValueListenable<String?> previewed;
  final ValueListenable<Set<String>> visible;
  final bool reduced;
  final Color prompt;
  final Color pinned;
  final Color focusRing;

  @override
  void paint(Canvas canvas, Size size) {
    final y = pointer.value;
    final strength = magnify.value;
    final shown = visible.value;
    final open = previewed.value;
    final nearest = y == null || ticks.isEmpty
        ? -1
        : ((y - origin - ticks.first.offset) / kPinRailTickSpacing).round().clamp(0, ticks.length - 1);
    final paint = Paint();
    for (final (index, tick) in ticks.indexed) {
      final center = origin + tick.offset;
      var weight = 0.0;
      if (y != null && strength > 0) {
        final distance = (center - y).abs();
        weight = reduced
            ? (index == nearest ? 1.0 : 0.0)
            : distance >= _magnifyRadius
            ? 0.0
            : 0.5 + 0.5 * math.cos(math.pi * distance / _magnifyRadius);
        weight *= strength;
      }
      if (open != null && tick.holds(open)) weight = math.max(weight, 1);
      final onScreen = shown.isNotEmpty && tick.marks.any((mark) => shown.contains(mark.entryId));
      final length = lerpDouble(onScreen ? _visibleLength : _restLength, _hoverLength, weight)!;
      final thickness = tick.pinned ? _pinnedThickness : _promptThickness;
      final rest = tick.pinned
          ? (onScreen ? 1.0 : _pinnedRestOpacity)
          : (onScreen ? _promptVisibleOpacity : _promptRestOpacity);
      paint.color = (tick.pinned ? pinned : prompt).withValues(alpha: lerpDouble(rest, 1, weight)!);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(_tickInset, center - thickness / 2, length, thickness),
          Radius.circular(thickness / 2),
        ),
        paint,
      );
      if (focused.value == index) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(_tickInset - 3, center - kPinRailTickSpacing / 2, _hoverLength + 3, kPinRailTickSpacing),
            const Radius.circular(3),
          ),
          Paint()
            ..color = focusRing
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_RailPainter oldDelegate) =>
      oldDelegate.ticks != ticks ||
      oldDelegate.origin != origin ||
      oldDelegate.reduced != reduced ||
      oldDelegate.prompt != prompt ||
      oldDelegate.pinned != pinned ||
      oldDelegate.focusRing != focusRing ||
      oldDelegate.visible != visible;
}

/// Places the card to the right of the rail, centred on its tick and kept between the rail's top and bottom.
class _CardLayout extends SingleChildLayoutDelegate {
  const _CardLayout({required this.left, required this.center, required this.top, required this.bottom});
  final double left;
  final double center;
  final double top;
  final double bottom;

  // Never taller than the chat pane: a long merged card scrolls instead (large text).
  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) => constraints.loosen().copyWith(
    maxHeight: math.max(0.0, math.min(constraints.maxHeight, bottom) - math.max(0.0, top)),
  );

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final low = math.max(0.0, top);
    final high = math.max(low, math.min(size.height, bottom) - childSize.height);
    return Offset(
      left.clamp(0.0, math.max(0.0, size.width - childSize.width)).toDouble(),
      (center - childSize.height / 2).clamp(low, high).toDouble(),
    );
  }

  @override
  bool shouldRelayout(_CardLayout oldDelegate) =>
      oldDelegate.left != left ||
      oldDelegate.center != center ||
      oldDelegate.top != top ||
      oldDelegate.bottom != bottom;
}

/// The preview of a tick: each of its messages with its role, time, a short excerpt and a pin button. A click on a
/// message jumps to it; the pin button pins or unpins it and leaves the card open.
class _PinRailCard extends ConsumerWidget {
  final List<PinRailMark> marks;
  final ValueChanged<String> onJump;
  final ValueChanged<PinRailMark> onPin;

  const _PinRailCard({super.key, required this.marks, required this.onJump, required this.onPin});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = context.tokens;
    final text = FrameText.of(context);
    final strings = ref.watch(appStringsProvider);
    final canPin = ref.watch(remoteModeProvider).canControl;
    final shown = marks.take(_cardMarks).toList();
    return Material(
      key: const ValueKey('pin-rail-card'),
      color: tokens.surfaceElevated,
      surfaceTintColor: FrameMenuTokens.surfaceTint,
      elevation: FrameMenuTokens.elevation,
      shadowColor: FrameMenuTokens.shadowColor,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(tokens.radiusMd),
        side: BorderSide(
          color: tokens.borderStrong.withValues(alpha: FrameMenuTokens.outlineOpacity),
          width: FrameMenuTokens.outlineWidth,
        ),
      ),
      child: SizedBox(
        width: _cardWidth,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(FrameSpace.x1),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final mark in shown)
                Semantics(
                  button: true,
                  child: InkWell(
                    key: ValueKey('pin-rail-card-${mark.entryId}'),
                    onTap: () => onJump(mark.entryId),
                    borderRadius: BorderRadius.circular(tokens.radiusSm),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(FrameSpace.x2, FrameSpace.x1, FrameSpace.x1, FrameSpace.x2),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  [
                                    mark.role == 'assistant' ? strings.transcriptAssistant : strings.transcriptYou,
                                    pinMarkTime(context, mark.timestamp),
                                  ].where((part) => part.isNotEmpty).join(' · '),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: text.caption.copyWith(color: tokens.textMuted),
                                ),
                              ),
                              if (canPin)
                                FrameIconAction(
                                  key: ValueKey('pin-rail-pin-${mark.entryId}'),
                                  icon: FrameIcons.pin,
                                  selected: mark.pinned,
                                  color: mark.pinned ? tokens.accent : null,
                                  tooltip: mark.pinned ? strings.transcriptUnpinMessage : strings.transcriptPinMessage,
                                  onPressed: () => onPin(mark),
                                )
                              else if (mark.pinned)
                                Padding(
                                  padding: const EdgeInsets.all(FrameSpace.x1),
                                  child: Icon(FrameIcons.pin.fill, size: FrameSize.iconSm, color: tokens.accent),
                                ),
                            ],
                          ),
                          Text(
                            mark.excerpt,
                            maxLines: shown.length == 1 ? 3 : 2,
                            overflow: TextOverflow.ellipsis,
                            style: text.body.copyWith(color: tokens.textPrimary, fontWeight: FontWeight.w500),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              if (marks.length > shown.length)
                Padding(
                  padding: const EdgeInsets.fromLTRB(FrameSpace.x2, 0, FrameSpace.x2, FrameSpace.x2),
                  child: Text(
                    strings.pinRailMore(marks.length - shown.length),
                    style: text.caption.copyWith(color: tokens.textMuted),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
