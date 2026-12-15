import 'package:flutter/animation.dart';

/// Single source of truth for motion timings and curves.
///
/// `FrameTokens` (theme defaults) and `FrameMotion` (app widgets) both read
/// these constants, so the two cannot drift apart. Root DESIGN.md, section "Motion".
abstract final class FrameMotionTokens {
  /// Zero-duration change, for transitions that must not animate.
  static const Duration instant = Duration.zero;

  /// Hover, press and colour changes.
  static const Duration micro = Duration(milliseconds: 120);

  /// Expand/collapse, chips and small state changes.
  static const Duration small = Duration(milliseconds: 160);

  /// Panes, side panel and entrances.
  static const Duration panel = Duration(milliseconds: 240);

  /// Exit of small elements (menus, chips).
  static const Duration smallExit = Duration(milliseconds: 120);

  /// Exit of panes and side panels.
  static const Duration panelExit = Duration(milliseconds: 180);

  /// Dialog entrance.
  static const Duration dialog = Duration(milliseconds: 180);

  /// Dialog exit.
  static const Duration dialogExit = Duration(milliseconds: 120);

  /// Anchored action menus grow from their trigger on the standard enter curve, with no overshoot, then close more quickly.
  static const Duration anchoredMenu = Duration(milliseconds: 200);
  static const Duration anchoredMenuExit = Duration(milliseconds: 160);
  static const double anchoredMenuStartScale = 0.6;
  static const Curve anchoredMenuEnterCurve = enterCurve;
  static const Curve anchoredMenuFadeIn = Interval(0, 0.5, curve: Curves.easeOut);
  static const Curve anchoredMenuExitCurve = Curves.easeIn;

  /// First-run and onboarding transitions.
  static const Duration firstRun = Duration(milliseconds: 300);

  /// Delay between items in a staggered list entrance.
  static const Duration stagger = Duration(milliseconds: 100);

  /// Cross-fade used in place of movement under reduced motion (≤150ms).
  static const Duration crossFade = Duration(milliseconds: 120);

  /// Wait after the last keystroke before a field re-validates.
  static const Duration debounce = Duration(milliseconds: 300);

  /// Hover wait before a tooltip opens.
  static const Duration tooltipWait = Duration(milliseconds: 300);

  /// How long a message the pin rail jumped to stays highlighted.
  static const Duration jumpHighlight = Duration(milliseconds: 1600);

  /// Period of the pulse loops: the startup assemble overlay, the working dot
  /// on running session rows and the subagent orbit. All three stop under
  /// reduced motion.
  static const Duration pulseLoop = Duration(milliseconds: 1400);

  /// Sweep loop of the animated focus border: one lap per loop.
  static const Duration shimmerLoop = Duration(milliseconds: 3600);

  /// Reveal of the launch surface before it settles.
  static const Duration launchReveal = Duration(milliseconds: 620);

  /// Ease-out with a fast start: most UI changes.
  static const Cubic enterCurve = Cubic(0.23, 1, 0.32, 1);

  /// Ease-out with a soft landing: larger surfaces moving across the window.
  static const Cubic panelCurve = Cubic(0.32, 0.72, 0, 1);
}
