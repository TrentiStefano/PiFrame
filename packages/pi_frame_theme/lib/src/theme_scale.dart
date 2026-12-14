import 'package:material_ui/material_ui.dart' show Color, Colors;

/// Spacing scale in logical pixels (root DESIGN.md, section "Layout").
///
/// These values do not vary by theme, so they are plain constants.
abstract final class FrameSpace {
  static const double x1 = 4;
  static const double x2 = 8;
  static const double x3 = 12;
  static const double x4 = 16;
  static const double x6 = 24;
  static const double x8 = 32;

  /// Page gutter on wide layouts such as the welcome view.
  static const double x12 = 48;
}

/// Control and icon sizes in logical pixels.
abstract final class FrameSize {
  /// Height of a compact list row.
  static const double rowList = 28;

  /// Height of a form row.
  static const double rowForm = 40;

  /// Smallest allowed hit target edge.
  static const double hitMin = 28;

  /// Small icon size for dense chips and toolbars.
  static const double iconSm = 14;

  /// Default icon size.
  static const double icon = 16;

  /// Large icon size.
  static const double iconLg = 20;

  /// Height of a pane header.
  static const double paneHeader = 40;
}

/// Styling scoped to the anchored action card (DESIGN.md, Components).
abstract final class FrameMenuTokens {
  static const double width = 248;
  static const double horizontalMargin = FrameSpace.x2;
  static const double anchorGap = 20;
  static const double radius = FrameSpace.x6;
  static const double elevation = 12;
  static const double outlineWidth = 1;
  static const double outlineOpacity = 0.4;
  static const double dividerThickness = 1;
  static const Color surfaceTint = Colors.transparent;
  static final Color shadowColor = Colors.black.withValues(alpha: 0.3);
  static final Color scrimColor = Colors.black.withValues(alpha: 0.12);
  static const double cardPadding = FrameSpace.x2;
  static const double rowHorizontalPadding = FrameSpace.x3;
  static const double rowVerticalPadding = FrameSpace.x2;
  static const double iconSize = FrameSize.icon;
  static const double iconGap = FrameSpace.x2;
}
