// Settings, Generated visuals: the shared mode is changed through the daemon; what does not work yet is shown as
// unavailable, never as a working switch (#336).
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame/data/daemon/daemon_providers.dart';
import 'package:pi_frame/data/daemon/pcp_client.dart';
import 'package:pi_frame/data/daemon/remote_mode_provider.dart';
import 'package:pi_frame/data/language/language_settings.dart';
import 'package:pi_frame/data/surfaces/surface_device_settings.dart';
import 'package:pi_frame/data/surfaces/surface_preferences.dart';
import 'package:pi_frame/data/surfaces/visual_sandbox_registry.dart';
import 'package:pi_frame/data/surfaces/windows_visual_host.dart';
import 'package:pi_frame/data/surfaces/windows_visual_providers.dart';
import 'package:pi_frame/features/settings/sections/surfaces_section.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import 'support/fake_surface_client.dart';
import 'support/fake_visual_sandbox.dart';

class _ViewOnly extends RemoteModeNotifier {
  _ViewOnly() : super(null) {
    state = RemoteAccessMode.view;
  }
}

Future<FakeSurfaceClient> _pump(
  WidgetTester tester, {
  bool viewOnly = false,
  bool italian = false,
  VisualHostStatus? check,
  VisualPlatform? verifiedOn,
}) async {
  tester.view.physicalSize = const Size(900, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final client = FakeSurfaceClient();
  String? stored;
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        daemonEndpointProvider.overrideWith((ref) async => null),
        surfacePreferencesProvider.overrideWith((ref) => loadedSurfacePreferences(client)),
        surfaceDeviceSettingsProvider.overrideWith(
          (ref) => SurfaceDeviceSettingsNotifier(webStorage: (read: () => stored, write: (value) => stored = value)),
        ),
        if (viewOnly) remoteModeProvider.overrideWith((ref) => _ViewOnly()),
        if (check != null) windowsVisualStatusProvider.overrideWithValue(check),
        if (verifiedOn != null) ...[
          visualPlatformProvider.overrideWithValue(verifiedOn),
          // As the product does: nothing is registered while scripts are off.
          verifiedVisualBackendsProvider.overrideWith(
            (ref) => ref.watch(visualExecutionAllowedProvider) ? {verifiedOn: FakeVisualSandbox()} : const {},
          ),
        ],
      ],
      child: MaterialApp(
        theme: ThemeData.dark().copyWith(extensions: const [FrameTokens.dark]),
        home: Scaffold(body: SurfacesSection(strings: AppStrings(italian ? AppLanguage.it : AppLanguage.en))),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return client;
}

SwitchListTile _switch(WidgetTester tester, String key) => tester.widget(find.byKey(ValueKey(key)));

void main() {
  testWidgets('choosing a mode changes it for every client', (tester) async {
    final client = await _pump(tester);
    await tester.tap(find.text('On request'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Off'));
    await tester.pumpAndSettle();
    expect(client.changes, [
      {'generation': 'onRequest'},
      {'generation': 'off'},
    ]);
  });

  testWidgets('automatic repair is on, and switching it changes it for every client', (tester) async {
    final client = await _pump(tester);
    expect(_switch(tester, 'settings-surface-repair').value, isTrue);
    expect(find.textContaining('at most twice'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('settings-surface-repair')));
    await tester.pumpAndSettle();
    expect(client.changes, [
      {'automaticRepair': false},
    ]);
    expect(_switch(tester, 'settings-surface-repair').value, isFalse);
  });

  testWidgets('a view-only device cannot switch automatic repair, and it reads in Italian', (tester) async {
    await _pump(tester, viewOnly: true, italian: true);
    expect(_switch(tester, 'settings-surface-repair').onChanged, isNull);
    expect(find.textContaining('al massimo due volte'), findsOneWidget);
  });

  testWidgets('without a verified backend, custom scripts cannot be switched', (tester) async {
    await _pump(tester);
    final scripts = _switch(tester, 'settings-surface-scripts');
    expect(scripts.value, isFalse);
    expect(scripts.onChanged, isNull);
    expect(find.textContaining('isolation is not verified'), findsOneWidget);
  });

  testWidgets('custom scripts are on where verified, and can be switched off and on again', (tester) async {
    await _pump(tester, verifiedOn: VisualPlatform.windows);
    for (final value in [true, false, true]) {
      expect(_switch(tester, 'settings-surface-scripts').value, value);
      expect(find.textContaining('isolation is not verified'), findsNothing);
      expect(find.textContaining('does not limit the memory'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('settings-surface-scripts')));
      await tester.pumpAndSettle();
    }
  });

  testWidgets('in a browser the switch says that memory is not limited', (tester) async {
    await _pump(tester, verifiedOn: VisualPlatform.web);
    expect(find.textContaining('does not limit the memory'), findsOneWidget);
  });

  testWidgets('the isolation check of this device is shown, with why it failed', (tester) async {
    await _pump(tester);
    expect(find.text('Isolation check'), findsNothing);
    // A new scope, with its own overrides.
    await tester.pumpWidget(const SizedBox());
    await _pump(
      tester,
      check: const VisualHostStatus(VisualHostState.failed, reason: 'the document stun probe got through'),
    );
    expect(find.text('Isolation check'), findsOneWidget);
    expect(find.text('Failed: the document stun probe got through'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await _pump(tester, check: const VisualHostStatus(VisualHostState.verified, runtime: '159.0'));
    expect(find.text('Passed with WebView2 Runtime 159.0'), findsOneWidget);
  });

  testWidgets('a view-only device cannot change the shared mode', (tester) async {
    final client = await _pump(tester, viewOnly: true);
    await tester.tap(find.text('Off'));
    await tester.pumpAndSettle();
    expect(client.changes, isEmpty);
  });

  testWidgets('the section reads in Italian', (tester) async {
    await _pump(tester, italian: true);
    expect(find.text('Su richiesta'), findsOneWidget);
    expect(find.textContaining('al massimo due volte'), findsOneWidget);
    expect(find.textContaining('non è verificato su questo dispositivo'), findsOneWidget);
  });
}
