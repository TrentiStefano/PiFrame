import 'launch_timings_environment.dart';

final Stopwatch _sinceStart = Stopwatch();

/// Starts the launch clock; called first thing in `main` so desktop marks count from the app's start.
void startLaunchClock() {
  if (!_sinceStart.isRunning) _sinceStart.start();
}

LaunchTimingsEnvironment platformLaunchTimingsEnvironment() => LaunchTimingsEnvironment(
  now: () {
    startLaunchClock();
    return _sinceStart.elapsedMicroseconds / Duration.microsecondsPerMillisecond;
  },
  pageMarks: () => const {},
  displayMode: () => 'desktop',
);
