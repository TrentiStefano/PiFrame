import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/surfaces/surface_device_settings.dart';

/// Holds a surface's content to this device's preferred inline height; taller content scrolls inside the card.
class SurfaceHeightLimit extends ConsumerWidget {
  const SurfaceHeightLimit({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final limit = ref.watch(surfaceDeviceSettingsProvider.select((settings) => settings.inlineHeight)).pixels;
    // The same widgets with and without a limit, so changing it keeps what the reader opened and typed.
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: limit ?? double.infinity),
      child: SingleChildScrollView(primary: false, child: child),
    );
  }
}
