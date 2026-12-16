import 'dart:ui' show PlatformDispatcher;

/// The number of the frame the engine drew last; frame timings carry the same number.
int _engineFrameNumber() => PlatformDispatcher.instance.frameData.frameNumber;

/// Where launch timings come from (#227): a clock, the marks the page set before Flutter started, and how the
/// app is displayed. The web build reads the browser's performance timeline; other platforms use a stopwatch.
class LaunchTimingsEnvironment {
  const LaunchTimingsEnvironment({
    required this.now,
    required this.pageMarks,
    required this.displayMode,
    this.frameNumber = _engineFrameNumber,
  });

  /// Milliseconds since the page's time origin on the web, or since the app started elsewhere.
  final double Function() now;

  /// The marks the page set before Flutter started, by their PCP names (`pageStart`, `bootstrapDone`).
  final Map<String, double> Function() pageMarks;

  /// `standalone` (the home-screen app), `browser` or `desktop`.
  final String Function() displayMode;

  /// The number of the frame the engine drew last, which matches `FrameTiming.frameNumber` (#228).
  final int Function() frameNumber;
}
