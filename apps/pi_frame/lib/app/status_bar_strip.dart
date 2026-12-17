import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Paints the strip under the home-screen app's translucent status bar in [color], and lays [child] out below
/// it, [inset] high, so the app sits where it sat under an opaque bar. iOS shows the strip through the bar, so a
/// theme change recolours the bar at once. With no inset (a browser tab, the desktop) it adds nothing.
class StatusBarStrip extends StatelessWidget {
  const StatusBarStrip({super.key, required this.inset, required this.color, required this.child});

  static const stripKey = Key('status-bar-strip');

  final double inset;
  final Color color;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (inset <= 0) return child;
    final media = MediaQuery.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ColoredBox(
          key: stripKey,
          color: color,
          child: SizedBox(height: inset),
        ),
        Expanded(
          child: MediaQuery(
            data: media.copyWith(size: Size(media.size.width, math.max(0, media.size.height - inset))),
            child: child,
          ),
        ),
      ],
    );
  }
}
