import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'launch_timings_environment.dart';

/// The page's own clock starts at navigation, so there is nothing to start on the web.
void startLaunchClock() {}

/// The marks `pair_bootstrap.js` sets, by the names the timing report uses.
const _pageMarkNames = {'pageStart': 'pf:page-start', 'bootstrapDone': 'pf:bootstrap-done'};

LaunchTimingsEnvironment platformLaunchTimingsEnvironment() => LaunchTimingsEnvironment(
  now: () => web.window.performance.now(),
  pageMarks: () {
    final marks = <String, double>{};
    for (final MapEntry(key: name, value: markName) in _pageMarkNames.entries) {
      try {
        final entries = web.window.performance.getEntriesByName(markName, 'mark').toDart;
        if (entries.isNotEmpty) marks[name] = entries.first.startTime;
      } catch (_) {
        // A browser without the performance timeline simply reports no page marks.
      }
    }
    return marks;
  },
  displayMode: () {
    try {
      return web.window.matchMedia('(display-mode: standalone)').matches ? 'standalone' : 'browser';
    } catch (_) {
      return 'browser';
    }
  },
);
