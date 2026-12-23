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
import 'package:pi_frame/data/surfaces/windows_visual_host.dart';
import 'package:pi_frame/data/surfaces/windows_visual_providers.dart';
import 'package:pi_frame/features/settings/sections/surfaces_section.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import 'support/fake_surface_client.dart';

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

  testWidgets('repair and custom scripts are shown as not available yet, and cannot be switched', (tester) async {
    await _pump(tester);
    final repair = _switch(tester, 'settings-surface-repair');
    expect(repair.value, isTrue);
    expect(repair.onChanged, isNull);
    final scripts = _switch(tester, 'settings-surface-scripts');
    expect(scripts.value, isFalse);
    expect(scripts.onChanged, isNull);
    expect(find.textContaining('Not available yet'), findsNWidgets(2));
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
    expect(find.textContaining('Non ancora disponibile'), findsNWidgets(2));
  });
}
