import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import '../theme/theme_providers.dart';
import 'theme_chrome_stub.dart' if (dart.library.html) 'theme_chrome_html.dart';

/// The function web/index.html defines to recolour the page chrome (theme-color, page background).
const kThemeChromeSetter = 'pfSetThemeChrome';

/// Writes the page chrome colour, a CSS hex such as `#161c27`, and whether the theme is dark.
typedef ThemeChromeWriter = void Function(String color, {required bool dark});

/// On the web the page; elsewhere nothing, since a desktop window draws its own title bar.
final themeChromeWriterProvider = Provider<ThemeChromeWriter>((ref) => platformThemeChromeWriter);

/// Keeps the page chrome in the active theme's background. On an iPhone the status bar takes the page's
/// theme-color and background, so it matches the theme instead of the default dark one; the bar stays opaque
/// (web/index.html), so nothing on the page moves. Watched by the app root.
final themeChromeProvider = Provider<void>((ref) {
  final theme = ref.watch(currentThemeDataProvider);
  final background = theme.extension<FrameTokens>()!.background;
  ref.watch(themeChromeWriterProvider)(cssHex(background), dark: theme.brightness == Brightness.dark);
});

/// `#rrggbb` of [color], without its alpha.
String cssHex(Color color) => '#${(color.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

/// The function web/index.html defines to measure the status bar's height (env(safe-area-inset-top)).
const kStatusBarInsetReader = 'pfStatusBarInset';

/// Reads the height of the status bar the page is laid out under, in logical pixels: on the home-screen app the
/// bar is translucent, so the app paints the strip under it (app/status_bar_strip.dart). 0 elsewhere.
final statusBarInsetReaderProvider = Provider<double Function()>((ref) => platformStatusBarInset);
