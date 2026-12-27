import 'package:material_ui/material_ui.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

/// The theme colors a visual is given, as CSS colors, and whether the reader wants less motion. Its own data colors
/// stay its own.
Map<String, Object> visualThemeOf(FrameTokens tokens, {required bool reducedMotion}) {
  String css(Color color) => '#${(color.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';
  return {
    'dark': tokens.background.computeLuminance() < 0.5,
    'background': css(tokens.surface),
    'text': css(tokens.textPrimary),
    'muted': css(tokens.textMuted),
    'accent': css(tokens.accent),
    'border': css(tokens.border),
    'reducedMotion': reducedMotion,
  };
}
