import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame/data/language/language_settings.dart';
import 'package:pi_frame/data/platform/host_environment_service.dart';
import 'package:pi_frame/data/platform/link_service.dart';
import 'package:pi_frame/data/platform/process_service.dart';
import 'package:pi_frame/data/update/pi_release_notes_service.dart';
import 'package:pi_frame/data/update/startup_updates_provider.dart';
import 'package:pi_frame/features/settings/pi_cli_section.dart';
import 'package:pi_frame/features/settings/settings_view.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import 'support/fake_platform_services.dart';

class _FakeStartupUpdateChecker implements StartupUpdateChecker {
  String? currentPi;
  String? latestPi;

  _FakeStartupUpdateChecker({this.currentPi = '1.3.0', this.latestPi = '1.5.0'});

  @override
  Future<String?> checkCurrentPiVersion() async => currentPi;

  @override
  Future<String?> checkLatestPiVersion() async => latestPi;

  @override
  Future<List<PackageUpdateInfo>> checkOutdatedPackages() async => const [];
}

class _FakeReleaseNotesFetcher implements PiReleaseNotesFetcher {
  final List<String> requestedVersions = [];
  String notes = '### Added\n- Streaming tool output\n- Faster `pi update`';
  Object? error;

  @override
  Future<String> fetchReleaseNotes(String version) async {
    requestedVersions.add(version);
    if (error != null) throw error!;
    return notes;
  }
}

void main() {
  Future<({FakeLinkService links, _FakeReleaseNotesFetcher fetcher, ProviderContainer container})> pumpPiCli(
    WidgetTester tester, {
    Size size = const Size(1200, 1600),
    String? currentPi = '1.3.0',
    String? latestPi = '1.5.0',
    bool dismissBanner = false,
    bool isWeb = false,
    _FakeReleaseNotesFetcher? fetcher,
    AppLanguage language = AppLanguage.en,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    final checker = _FakeStartupUpdateChecker(currentPi: currentPi, latestPi: latestPi);
    final notesFetcher = fetcher ?? _FakeReleaseNotesFetcher();
    final links = FakeLinkService();
    final processes = FakeProcessService();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          startupUpdateCheckerProvider.overrideWithValue(checker),
          piReleaseNotesFetcherProvider.overrideWithValue(notesFetcher),
          linkServiceProvider.overrideWithValue(links),
          processServiceProvider.overrideWithValue(processes),
          hostEnvironmentServiceProvider.overrideWithValue(FakeHostEnvironmentService(isWeb: isWeb, isWindows: false)),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: PiCliSection(tokens: FrameTokens.dark, strings: AppStrings(language)),
          ),
        ),
      ),
    );

    final container = ProviderScope.containerOf(tester.element(find.byType(PiCliSection)));
    await container.read(startupUpdatesProvider.notifier).checkUpdates();
    if (dismissBanner) {
      container.read(startupUpdatesProvider.notifier).dismiss();
    }
    await tester.pumpAndSettle();

    return (links: links, fetcher: notesFetcher, container: container);
  }

  testWidgets('hides release notes card and does not fetch when piHasUpdate is false', (tester) async {
    final res = await pumpPiCli(tester, currentPi: '1.5.0', latestPi: '1.5.0');

    expect(find.byKey(const ValueKey('pi-cli-release-notes-card')), findsNothing);
    expect(res.fetcher.requestedVersions, isEmpty);
  });

  testWidgets('hides release notes card on web even when update state has newer version', (tester) async {
    final res = await pumpPiCli(tester, currentPi: '1.3.0', latestPi: '1.5.0', isWeb: true);

    expect(find.byKey(const ValueKey('pi-cli-release-notes-card')), findsNothing);
    expect(res.fetcher.requestedVersions, isEmpty);
  });

  testWidgets(
    'shows release notes card with version transition, Markdown, and external link when piHasUpdate is true',
    (tester) async {
      final res = await pumpPiCli(tester, currentPi: '1.3.0', latestPi: '1.5.0', dismissBanner: true);

      expect(find.byKey(const ValueKey('pi-cli-release-notes-card')), findsOneWidget);
      expect(find.textContaining('Pi 1.3.0 → 1.5.0'), findsOneWidget);
      expect(res.fetcher.requestedVersions, ['1.5.0']);
      expect(find.textContaining('Streaming tool output'), findsOneWidget);

      // Scrollable body is bounded to at most 260 px height.
      final scrollBox = tester.getSize(find.byKey(const ValueKey('pi-cli-release-notes-scroll')));
      expect(scrollBox.height, lessThanOrEqualTo(260));

      // External link opens GitHub releases page.
      await tester.tap(find.byKey(const ValueKey('pi-cli-release-notes-external-link')));
      await tester.pump();
      expect(res.links.opened, [Uri.parse('https://github.com/earendil-works/pi/releases')]);
    },
  );

  testWidgets('places release notes card below console in wide layout', (tester) async {
    await pumpPiCli(tester, size: const Size(1200, 1600));

    final consoleRect = tester.getRect(find.byKey(const ValueKey('pi-cli-console')));
    final notesRect = tester.getRect(find.byKey(const ValueKey('pi-cli-release-notes-card')));

    expect(notesRect.top, greaterThanOrEqualTo(consoleRect.bottom));
    expect(notesRect.left, greaterThanOrEqualTo(consoleRect.left - 32));
  });

  testWidgets('places release notes card below console in narrow layout', (tester) async {
    await pumpPiCli(tester, size: const Size(700, 1600));

    final consoleRect = tester.getRect(find.byKey(const ValueKey('pi-cli-console')));
    final notesRect = tester.getRect(find.byKey(const ValueKey('pi-cli-release-notes-card')));

    expect(notesRect.top, greaterThanOrEqualTo(consoleRect.bottom));
  });

  testWidgets('shows quiet unavailable message with Retry when fetch fails', (tester) async {
    final fetcher = _FakeReleaseNotesFetcher()..error = StateError('network down');
    await pumpPiCli(tester, fetcher: fetcher);

    expect(find.byKey(const ValueKey('pi-cli-release-notes-card')), findsOneWidget);
    expect(find.text('Release notes unavailable'), findsOneWidget);
    expect(find.byKey(const ValueKey('pi-cli-release-notes-retry')), findsOneWidget);

    fetcher.error = null;
    await tester.tap(find.byKey(const ValueKey('pi-cli-release-notes-retry')));
    await tester.pumpAndSettle();

    expect(find.textContaining('Streaming tool output'), findsOneWidget);
  });

  testWidgets('localizes release notes card in Italian', (tester) async {
    final fetcher = _FakeReleaseNotesFetcher()..error = StateError('network down');
    await pumpPiCli(tester, fetcher: fetcher, language: AppLanguage.it);

    expect(find.text('Note di rilascio non disponibili'), findsOneWidget);
    expect(find.text('Riprova'), findsOneWidget);
  });

  testWidgets('running pi update in SettingsView re-checks Pi version and hides card once current', (tester) async {
    tester.view.physicalSize = const Size(1440, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    final checker = _FakeStartupUpdateChecker(currentPi: '1.3.0', latestPi: '1.5.0');
    final fetcher = _FakeReleaseNotesFetcher();
    final processes = FakeProcessService();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          startupUpdateCheckerProvider.overrideWithValue(checker),
          piReleaseNotesFetcherProvider.overrideWithValue(fetcher),
          linkServiceProvider.overrideWithValue(FakeLinkService()),
          processServiceProvider.overrideWithValue(processes),
          hostEnvironmentServiceProvider.overrideWithValue(FakeHostEnvironmentService(isWindows: false)),
        ],
        child: MaterialApp(
          home: Scaffold(body: SettingsView(onClose: () {})),
        ),
      ),
    );

    final container = ProviderScope.containerOf(tester.element(find.byType(SettingsView)));
    await container.read(startupUpdatesProvider.notifier).checkUpdates();
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('pi-cli-release-notes-card')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('pi-cli-run-pi-update')));
    await tester.pump();
    expect(processes.started, hasLength(1));

    checker.currentPi = '1.5.0';
    await processes.started.single.exit(0);
    await tester.pumpAndSettle();

    expect(container.read(startupUpdatesProvider).piHasUpdate, isFalse);
    expect(find.byKey(const ValueKey('pi-cli-release-notes-card')), findsNothing);
  });
}
