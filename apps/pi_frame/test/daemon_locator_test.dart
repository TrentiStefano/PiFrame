import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame/data/daemon/daemon_locator.dart';

// A test that left the daemon provider alone started a real daemon in the developer's own `~/.piframe`, which outlived
// the run, or replaced the one that was running there.
void main() {
  test('a test run never reaches, starts or restarts a real daemon', () async {
    expect(await DaemonLocator.locateOrProbe(), isNull);
    expect(await DaemonLocator.restartDaemon(), isNull);
  });
}
