import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';
import 'package:window_manager/window_manager.dart';

import '../data/language/language_settings.dart';
import '../data/language/strings_shell.dart';
import '../data/window/window_state_service.dart';

// Set only after successful native initialization. Web and widget tests do not
// call platform channels or pretend to own an operating-system window.
final desktopChromeProvider = Provider<bool>((ref) => false);
final desktopWindowLifecycleProvider = Provider<bool>((ref) => false);

/// Whether macOS draws its window buttons (traffic lights) over the app's top left corner.
final macWindowButtonsProvider = Provider<bool>(
  (ref) => !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS && ref.watch(desktopChromeProvider),
);

/// The width the title bar leaves free for the macOS window buttons.
const double kMacWindowButtonsWidth = 76;

/// The title bar's height and the space around it, on a window wider than a phone.
const double kTitleBarHeight = 42;
const double kTitleBarMargin = 4;

/// Declares the title bar's strip as unsafe area while macOS draws the window buttons there: they stay above
/// everything Flutter paints, and Flutter does not report them. Menus, dialogs and covering views then avoid
/// them like a phone's status bar. The shell, which makes room for the buttons itself, uses
/// [WindowButtonsSafeArea.remove].
class WindowButtonsSafeArea extends ConsumerWidget {
  const WindowButtonsSafeArea({super.key, required this.child}) : _add = true;

  /// Takes the strip out of the safe area again.
  const WindowButtonsSafeArea.remove({super.key, required this.child}) : _add = false;

  final bool _add;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(macWindowButtonsProvider)) return child;
    final media = MediaQuery.of(context);
    final top = _add ? kTitleBarHeight + 2 * kTitleBarMargin : 0.0;
    return MediaQuery(
      data: media.copyWith(
        padding: media.padding.copyWith(top: top),
        viewPadding: media.viewPadding.copyWith(top: top),
      ),
      child: child,
    );
  }
}

class DesktopDragRegion extends ConsumerWidget {
  final Widget child;
  const DesktopDragRegion({super.key, required this.child});
  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      ref.watch(desktopChromeProvider) ? DragToMoveArea(child: child) : child;
}

class DesktopCaptionButtons extends StatefulWidget {
  final Future<bool> Function()? onCloseRequested;
  const DesktopCaptionButtons({super.key, this.onCloseRequested});
  @override
  State<DesktopCaptionButtons> createState() => _DesktopCaptionButtonsState();
}

class _DesktopCaptionButtonsState extends State<DesktopCaptionButtons> with WindowListener {
  bool _maximized = false;
  bool _closing = false;
  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    unawaited(windowManager.setPreventClose(widget.onCloseRequested != null));
    unawaited(_refresh());
  }

  @override
  void onWindowClose() async {
    if (_closing || widget.onCloseRequested == null) return;
    _closing = true;
    final allow = await widget.onCloseRequested!.call();
    if (allow) {
      // Persist the final geometry (including maximized/fullscreen) before the process exits.
      await WindowStateService.instance.recordCurrentWindowState();
      await windowManager.setPreventClose(false);
      await windowManager.close();
    }
    _closing = false;
  }

  Future<void> _refresh() async {
    final maximized = await windowManager.isMaximized();
    if (mounted) setState(() => _maximized = maximized);
  }

  @override
  void onWindowMaximize() {
    if (mounted) setState(() => _maximized = true);
  }

  @override
  void onWindowUnmaximize() {
    if (mounted) setState(() => _maximized = false);
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final hasScope =
        context.findAncestorWidgetOfExactType<UncontrolledProviderScope>() != null ||
        context.findAncestorWidgetOfExactType<ProviderScope>() != null;
    if (hasScope) {
      return Consumer(
        builder: (context, ref, _) {
          final strings = ref.watch(appStringsProvider);
          return _buildButtons(context, tokens, strings);
        },
      );
    }
    return _buildButtons(context, tokens, const AppStrings(AppLanguage.defaultLanguage));
  }

  Widget _buildButtons(BuildContext context, FrameTokens tokens, AppStrings strings) {
    Widget button(String label, IconData icon, VoidCallback action, {bool close = false}) => Tooltip(
      message: label,
      child: SizedBox(
        width: 40,
        height: 38,
        child: TextButton(
          style: TextButton.styleFrom(
            padding: EdgeInsets.zero,
            foregroundColor: tokens.textPrimary,
            shape: const RoundedRectangleBorder(),
            overlayColor: close ? tokens.signalDanger : tokens.textPrimary,
          ),
          onPressed: action,
          child: Icon(icon, size: FrameSize.icon),
        ),
      ),
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        button(strings.captionMinimize, FrameIcons.minimize.regular, () => windowManager.minimize()),
        button(
          _maximized ? strings.captionRestore : strings.captionMaximize,
          _maximized ? FrameIcons.restore.regular : FrameIcons.maximize.regular,
          () => _maximized ? windowManager.unmaximize() : windowManager.maximize(),
        ),
        button(strings.captionClose, FrameIcons.close.regular, () => windowManager.close(), close: true),
      ],
    );
  }
}
