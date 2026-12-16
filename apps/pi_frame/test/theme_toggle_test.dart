import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame/app/app_shell.dart';
import 'package:pi_frame/app/desktop_chrome.dart';
import 'package:pi_frame/data/daemon/daemon_providers.dart';
import 'package:pi_frame/data/daemon/pcp_client.dart';
import 'package:pi_frame/data/layout/layout_store.dart';
import 'package:pi_frame/data/theme/theme_providers.dart';
import 'package:pi_frame/domain/session/session_state.dart';
import 'package:pi_frame/features/workspace/repository_workspace.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

/// #283: the moon/sun toggle switches to the dark or light theme chosen in
/// Settings, not to the built-in PiFrame themes.
void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('pi_frame_theme_toggle_test_');
    LayoutStore.instance.setStorageFileForTesting(File('${tempDir.path}/layout.json'));
  });

  tearDown(() {
    LayoutStore.instance.setStorageFileForTesting(null);
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  ThemeSpec variantOf(String id, String name, String variant) => ThemeSpec.fromJson({
    ...ThemeRepository().availableThemes.firstWhere((t) => t.id == 'piframe-$variant').toJson(),
    'id': id,
    'name': name,
  });

  testWidgets('the title-bar toggle switches between the dark and light themes chosen in Settings', (tester) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final storage = MemoryThemeStorage(
      const ThemeSettings(activeThemeId: 'midnight', defaultDarkThemeId: 'midnight', defaultLightThemeId: 'paper'),
    );
    final container = ProviderContainer(
      overrides: [
        themeStorageProvider.overrideWithValue(storage),
        desktopWindowLifecycleProvider.overrideWithValue(false),
        desktopChromeProvider.overrideWithValue(false),
        activeSessionIdProvider.overrideWith((ref) => 'session_1'),
        connectionStateProvider.overrideWith((ref) => Stream.value(DaemonConnectionState.connected)),
        sessionListProvider.overrideWith((ref) async => const []),
        sessionStateFamily('session_1').overrideWith(
          (ref) =>
              SessionStateNotifier('session_1', null)..state = SessionState(sessionId: 'session_1', cwd: 'C:/repo'),
        ),
        repositoryStateProvider('session_1').overrideWith((ref) => RepositoryController('session_1', () => null)),
      ],
    );
    addTearDown(container.dispose);
    final repo = container.read(themeRepositoryProvider)
      ..registerTheme(variantOf('midnight', 'Midnight', 'dark'))
      ..registerTheme(variantOf('paper', 'Paper', 'light'));
    container.read(activeThemeSpecProvider.notifier).setTheme('midnight');
    expect(repo.activeThemeId, 'midnight');

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: Consumer(
          builder: (context, ref, _) => MaterialApp(theme: ref.watch(currentThemeDataProvider), home: const AppShell()),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));

    final toggle = find.byKey(const ValueKey('shell-theme-toggle'));
    await tester.tap(toggle);
    // One frame applies the theme, the next ends MaterialApp's theme transition.
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    expect(container.read(activeThemeSpecProvider).id, 'paper');

    await tester.tap(toggle);
    // One frame applies the theme, the next ends MaterialApp's theme transition.
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    expect(container.read(activeThemeSpecProvider).id, 'midnight');
  });
}
