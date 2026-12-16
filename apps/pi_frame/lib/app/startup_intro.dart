import 'package:material_ui/material_ui.dart';

import '../ui/startup_assemble_animation.dart';
import '../ui/startup_audio.dart';
import 'layout_breakpoints.dart';

/// Wraps the app in the startup assemble intro when this launch plays it ([plays]: the first run, or the
/// "Animazione di avvio" setting) and the window opened in the multi-pane layout. The single-pane layout, the
/// home-screen app on a phone, never plays it: it would hold the first usable screen back on the device where
/// launch time matters most.
///
/// The layout is read once, at launch, so resizing a desktop window never removes or replays the intro.
class StartupIntro extends StatefulWidget {
  const StartupIntro({super.key, required this.plays, required this.child, this.skipIntro = false, this.onSound});

  final bool plays;
  final Widget child;
  final bool skipIntro;
  final ValueChanged<StartupSound>? onSound;

  @override
  State<StartupIntro> createState() => _StartupIntroState();
}

class _StartupIntroState extends State<StartupIntro> {
  bool? _singlePaneAtLaunch;

  @override
  Widget build(BuildContext context) {
    final singlePane = _singlePaneAtLaunch ??= isSinglePaneLayout(MediaQuery.sizeOf(context).width);
    if (!widget.plays || singlePane) return widget.child;
    return StartupAssembleOverlay(skipIntro: widget.skipIntro, onSound: widget.onSound, child: widget.child);
  }
}
