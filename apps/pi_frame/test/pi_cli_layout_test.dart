import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';
import 'package:pi_frame/data/platform/host_environment_service.dart';
import 'package:pi_frame/data/platform/process_service.dart';
import 'package:pi_frame/features/settings/pi_cli_section.dart';

import 'support/fake_platform_services.dart';

void main() {
  Future<FakeProcessService> pumpSection(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    final processes = FakeProcessService();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          processServiceProvider.overrideWithValue(processes),
          hostEnvironmentServiceProvider.overrideWithValue(FakeHostEnvironmentService(isWindows: false)),
        ],
        child: const MaterialApp(
          home: Scaffold(body: PiCliSection(tokens: FrameTokens.dark)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return processes;
  }

  testWidgets('Update All is the first fast command', (tester) async {
    await pumpSection(tester);

    final updateAll = tester.getTopLeft(find.text('Update All')).dy;
    final updateCli = tester.getTopLeft(find.text('Update Pi CLI')).dy;
    expect(updateAll, lessThan(updateCli));
  });

  testWidgets('the output console fills the right column even while the output is short', (tester) async {
    final processes = await pumpSection(tester);

    await tester.tap(find.byKey(const ValueKey('pi-cli-run-pi---version')));
    await tester.pump();
    processes.started.single.writeStdout('0.9.1\n');
    await tester.pump();

    // The two-column layout gives the console about half of the 1104 px content width.
    expect(tester.getSize(find.byKey(const ValueKey('pi-cli-console'))).width, greaterThan(480));

    await processes.started.single.exit(0);
    await tester.pumpAndSettle();
  });
}
