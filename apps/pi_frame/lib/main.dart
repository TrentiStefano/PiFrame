import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:window_manager/window_manager.dart';

import 'app/desktop_chrome.dart';
import 'app/status_bar_strip.dart';
import 'data/platform/home_screen_app.dart';
import 'data/platform/theme_chrome.dart';
import 'data/runtime/harness_mode.dart';
import 'ui/precision.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import 'app/router.dart';
import 'app/startup_intro.dart';
import 'data/language/language_settings.dart';
import 'data/metrics/launch_timings.dart';
import 'data/theme/deferred_fonts.dart';
import 'data/surfaces/surface_scene.dart';
import 'data/surfaces/visual_sandbox_registry.dart';
import 'data/surfaces/windows_visual_providers.dart';
import 'data/theme/theme_providers.dart';
import 'data/notifications/desktop_notification_service.dart';
import 'data/platform/host_environment_service.dart';
import 'data/platform/native_audio_service.dart';
import 'data/window/window_state_service.dart';
import 'data/motion/reduced_motion_settings.dart';
import 'data/motion/startup_animation_settings.dart';
import 'ui/motion.dart';
import 'ui/startup_audio.dart';

Future<void> main() => runPiFrame();

Future<void> runPiFrame({Future<void> Function()? configureWindow, Widget Function(Widget child)? rootWrapper}) async {
  startLaunchClock();
  WidgetsFlutterBinding.ensureInitialized();
  // Decide (and save) the language before anything else writes a settings
  // file, so a new install is not mistaken for an existing user.
  LanguageSettingsStore.standard().load();
  final isWindows = !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;
  final isMacOS = !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS;
  final customDesktopChrome = isWindows || isMacOS;
  final desktopWindowLifecycle =
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.macOS ||
          defaultTargetPlatform == TargetPlatform.linux);
  if (desktopWindowLifecycle) {
    await windowManager.ensureInitialized();
    await windowManager.setTitle('PiFrame');
    await windowManager.setMinimumSize(const Size(680, 560));
    if (isWindows) {
      await windowManager.setTitleBarStyle(TitleBarStyle.hidden, windowButtonVisibility: false);
    } else if (isMacOS) {
      await windowManager.setTitleBarStyle(TitleBarStyle.hidden, windowButtonVisibility: true);
    }
    await DesktopNotificationService.instance.initialize();
    if (configureWindow != null) {
      await configureWindow();
    } else {
      await WindowStateService.instance.restoreWindow();
    }
  }
  final app = rootWrapper?.call(const PiFrameApp()) ?? const PiFrameApp();
  runApp(
    ProviderScope(
      overrides: [
        desktopChromeProvider.overrideWithValue(customDesktopChrome),
        desktopWindowLifecycleProvider.overrideWithValue(desktopWindowLifecycle),
      ],
      child: app,
    ),
  );
  // The italic face is not needed for the first screen; loading it later keeps it off the web launch path.
  WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(loadDeferredFonts()));
}

class PiFrameApp extends ConsumerWidget {
  const PiFrameApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themeData = ref.watch(currentThemeDataProvider);
    // The page chrome (the iPhone status bar) follows the theme.
    ref.watch(themeChromeProvider);
    // The home-screen app's status bar is translucent: the app paints the strip under it (StatusBarStrip).
    final homeScreenApp = ref.watch(homeScreenAppProvider);
    final readStatusBarInset = ref.watch(statusBarInsetReaderProvider);
    final reduceMotion = ref.watch(reducedMotionSettingsProvider).enabled;
    final playStartupIntro = ref.watch(startupIntroPlaysProvider);
    // The self-test of custom visuals starts with the app and never holds it up.
    if (ref.watch(visualExecutionAllowedProvider)) ref.listen(windowsVisualStatusProvider, (_, _) {});

    return MaterialApp.router(
      title: 'PiFrame',
      debugShowCheckedModeBanner: false,
      routerConfig: appRouter,
      theme: themeData,
      themeAnimationDuration: FrameMotion.panel,
      builder: (context, child) {
        Widget buildWithOverrides(HarnessMediaOverrides overrides) {
          final media = MediaQuery.of(context);
          return MediaQuery(
            data: applyHarnessMediaOverrides(
              media,
              harnessEnabled: isHarnessMode,
              reduceMotionPreference: reduceMotion,
              overrides: overrides,
            ),
            // Inside the harness MediaQuery, so the safe area it removes stays removed (read again on every
            // rebuild of the builder, which follows the window size).
            child: StatusBarStrip(
              // The page's measure, or the top safe area Flutter reports (the same bar), whichever is known.
              inset: homeScreenApp ? math.max(readStatusBarInset(), MediaQuery.viewPaddingOf(context).top) : 0,
              color: themeData.extension<FrameTokens>()!.background,
              child: LaunchReveal(
                // The 1.4 s assemble intro only on the first run or when the
                // "Animazione di avvio" setting is on; other launches get the
                // 620 ms reveal alone. Never in the single-pane layout.
                child: StartupIntro(
                  plays: playStartupIntro,
                  // The intro is skipped under the test runner only; the web build plays it.
                  skipIntro: ref.read(hostEnvironmentServiceProvider).variable('FLUTTER_TEST') != null,
                  onSound: (sound) => ref.read(nativeAudioServiceProvider).playWav(StartupAudio.wavFor(sound)),
                  child: WindowButtonsSafeArea(child: child ?? const SizedBox.shrink()),
                ),
              ),
            ),
          );
        }

        // The whole scene, which a view under a native window reads back.
        return SurfaceScene(
          key: surfaceSceneKey,
          child: !isHarnessMode
              ? buildWithOverrides(const HarnessMediaOverrides())
              : ValueListenableBuilder<HarnessMediaOverrides>(
                  valueListenable: harnessMediaOverrides,
                  builder: (context, overrides, _) => buildWithOverrides(overrides),
                ),
        );
      },
    );
  }
}
