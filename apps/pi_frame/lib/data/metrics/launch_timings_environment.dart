/// Where launch timings come from (#227): a clock, the marks the page set before Flutter started, and how the
/// app is displayed. The web build reads the browser's performance timeline; other platforms use a stopwatch.
class LaunchTimingsEnvironment {
  const LaunchTimingsEnvironment({required this.now, required this.pageMarks, required this.displayMode});

  /// Milliseconds since the page's time origin on the web, or since the app started elsewhere.
  final double Function() now;

  /// The marks the page set before Flutter started, by their PCP names (`pageStart`, `bootstrapDone`).
  final Map<String, double> Function() pageMarks;

  /// `standalone` (the home-screen app), `browser` or `desktop`.
  final String Function() displayMode;
}
