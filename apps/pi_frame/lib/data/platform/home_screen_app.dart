import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../metrics/launch_timings.dart';

/// True when PiFrame runs as the home-screen app (the web app in display mode
/// `standalone`), where it draws its own edge swipes (#236, ADR 0030). False in a
/// browser tab, where the browser owns the screen edges, and on the desktop.
final homeScreenAppProvider = Provider<bool>(
  (ref) => ref.watch(launchTimingsEnvironmentProvider).displayMode() == 'standalone',
);
