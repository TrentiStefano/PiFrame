// In the home-screen app the status bar strip sat outside the harness MediaQuery, which was built from the
// outer screen data, so the 47 px top and 34 px bottom safe area came back: the app gained a gap above and
// below (seen on an iPhone 12). The app root must hand the app no safe area under the strip.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame/app/status_bar_strip.dart';
import 'package:pi_frame/data/daemon/daemon_providers.dart';
import 'package:pi_frame/data/platform/home_screen_app.dart';
import 'package:pi_frame/data/platform/theme_chrome.dart';
import 'package:pi_frame/main.dart';

void main() {
  testWidgets('the home-screen app root paints the strip and gives the app no safe area', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    tester.view.padding = const FakeViewPadding(top: 47, bottom: 34);
    tester.view.viewPadding = const FakeViewPadding(top: 47, bottom: 34);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          daemonEndpointProvider.overrideWith((ref) async => null),
          homeScreenAppProvider.overrideWithValue(true),
          statusBarInsetReaderProvider.overrideWithValue(() => 47),
          themeChromeWriterProvider.overrideWithValue((_, {required dark}) {}),
        ],
        child: const PiFrameApp(),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));

    expect(tester.getSize(find.byKey(StatusBarStrip.stripKey)).height, 47);
    // The launch reveal's own box: the reveal animates what it paints, not where it is laid out.
    final app = find.byWidgetPredicate((widget) => widget.runtimeType.toString() == 'LaunchReveal');
    expect(tester.getTopLeft(app).dy, 47);
    expect(tester.getBottomLeft(app).dy, 844, reason: 'the app reaches the bottom edge');
    final media = MediaQuery.of(tester.element(app));
    expect(media.padding.top, 0);
    expect(media.padding.bottom, 0);
  });
}
