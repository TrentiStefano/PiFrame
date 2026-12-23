// Which browsers may run a custom visual at all (#324), and when the web backend is registered. An engine nobody
// tested shows the fallback; the run-time check of a tested one is in tools/generated-surface-web/product-check.mjs.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame/data/platform/home_screen_app.dart';
import 'package:pi_frame/data/surfaces/visual_browser.dart';
import 'package:pi_frame/data/surfaces/visual_sandbox_registry.dart';

import 'support/fake_visual_sandbox.dart';

const _windows = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64)';

void main() {
  test('only the engines that were tested may run a visual', () {
    for (final (userAgent, tested) in [
      ('$_windows AppleWebKit/537.36 (KHTML, like Gecko) Chrome/159.0.0.0 Safari/537.36', true),
      ('$_windows AppleWebKit/537.36 (KHTML, like Gecko) HeadlessChrome/159.0.0.0 Safari/537.36', true),
      ('$_windows Gecko/20100101 Firefox/162.0', true),
      // The home-screen app of an iPhone, checked on a device (#307). Safari on a Mac and an iPad were not tried.
      (
        'Mozilla/5.0 (iPhone; CPU iPhone OS 18_7 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148',
        true,
      ),
      ('Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 Version/27.0 Safari/605.1.15', false),
      ('Mozilla/5.0 (iPad; CPU OS 26_0 like Mac OS X) AppleWebKit/605.1.15 FxiOS/162 Mobile/15E148', false),
      ('Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 Chrome/159.0.0.0 Mobile Safari/537.36', false),
      ('Mozilla/5.0 (Android 15; Mobile; rv:162.0) Gecko/162.0 Firefox/162.0', false),
      ('Mozilla/5.0 (Linux; Android 10; like iPhone) AppleWebKit/537.36 Chrome/159.0.0.0 Mobile Safari/537.36', false),
      ('SomethingElse/1.0', false),
      ('', false),
    ]) {
      expect(isTestedVisualBrowser(userAgent), tested, reason: userAgent);
    }
  });

  group('the web backend', () {
    Future<Map<VisualPlatform, Object>> registered({
      VisualPlatform platform = VisualPlatform.web,
      bool allowed = true,
      bool verified = true,
      bool homeScreen = false,
    }) async {
      var checks = 0;
      final container = ProviderContainer(
        overrides: [
          visualPlatformProvider.overrideWithValue(platform),
          visualExecutionAllowedProvider.overrideWithValue(allowed),
          homeScreenAppProvider.overrideWithValue(homeScreen),
          webVisualBackendProvider.overrideWith((ref) async {
            checks++;
            return verified ? FakeVisualSandbox() : null;
          }),
        ],
      );
      addTearDown(container.dispose);
      container.listen(verifiedVisualBackendsProvider, (_, _) {});
      await Future<void>.delayed(Duration.zero);
      final backends = container.read(verifiedVisualBackendsProvider);
      // A client that may not run a visual does not even mount the frame of the check.
      final mayCheck = platform == VisualPlatform.web || (platform == VisualPlatform.iphone && homeScreen);
      expect(checks, mayCheck && allowed ? 1 : 0);
      return backends;
    }

    test('is registered on the web once this browser passed its check', () async {
      expect((await registered()).keys, [VisualPlatform.web]);
    });

    test('is not registered when the check fails', () async {
      expect(await registered(verified: false), isEmpty);
    });

    test('is not registered while the device does not allow custom scripts', () async {
      expect(await registered(allowed: false), isEmpty);
    });

    test('is registered in the iPhone home-screen app once it passed the same check', () async {
      const iphone = VisualPlatform.iphone;
      expect((await registered(platform: iphone, homeScreen: true)).keys, [iphone]);
      expect(await registered(platform: iphone, homeScreen: true, verified: false), isEmpty);
      expect(await registered(platform: iphone, homeScreen: true, allowed: false), isEmpty);
    });

    test('is not registered in a browser tab of an iPhone, which nobody tested', () async {
      expect(await registered(platform: VisualPlatform.iphone), isEmpty);
    });

    test('is not there outside a browser', () async {
      final container = ProviderContainer(overrides: [visualExecutionAllowedProvider.overrideWithValue(true)]);
      addTearDown(container.dispose);

      expect(await container.read(webVisualBackendProvider.future), isNull);
    });
  });

  test('custom scripts are on by default', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    expect(container.read(visualExecutionAllowedProvider), isTrue);
  });
}
