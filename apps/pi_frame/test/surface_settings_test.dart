// The generation mode and repair preference are shared through the daemon; how this device shows surfaces stays on
// it, and local safety policy wins (#336).
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame/data/motion/reduced_motion_settings.dart';
import 'package:pi_frame/data/surfaces/surface_device_settings.dart';
import 'package:pi_frame/data/surfaces/surface_preferences.dart';
import 'package:pi_frame/domain/session/session_state.dart';
import 'package:pi_frame/features/transcript/native_surface.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import 'support/fake_surface_client.dart';

/// A surface much taller than the Short inline height.
ToolExecutionState _tall() => ToolExecutionState(
  toolCallId: 'tall',
  toolName: 'ui_render',
  output: 'Forty steps.',
  args: {
    'schemaVersion': 1,
    'title': 'Steps',
    'alternative': 'Forty steps.',
    'message': {
      'version': '1.0',
      'createSurface': {
        'surfaceId': 'steps',
        'catalogId': 'piframe:1',
        'components': [
          {
            'id': 'root',
            'component': 'Column',
            'children': [for (var i = 0; i < 40; i++) 's$i'],
          },
          for (var i = 0; i < 40; i++) {'id': 's$i', 'component': 'Text', 'text': 'Step $i'},
        ],
      },
    },
  },
);

void main() {
  testWidgets('the preferred inline height bounds a surface, which then scrolls inside its card', (tester) async {
    String? stored;
    final device = SurfaceDeviceSettingsNotifier(webStorage: (read: () => stored, write: (value) => stored = value));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [surfaceDeviceSettingsProvider.overrideWith((ref) => device)],
        child: MaterialApp(
          theme: ThemeData(extensions: const [FrameTokens.dark]),
          home: Scaffold(body: SingleChildScrollView(child: NativeSurface.fromTool(_tall(), 's'))),
        ),
      ),
    );
    final surface = find.byType(NativeSurface);
    final full = tester.getSize(surface).height;
    expect(full, greaterThan(640));

    device.setInlineHeight(SurfaceInlineHeight.compact);
    await tester.pumpAndSettle();
    expect(tester.getSize(surface).height, lessThan(480));
    expect(find.text('Step 39').hitTestable(), findsNothing);
    await tester.ensureVisible(find.text('Step 39'));
    await tester.pumpAndSettle();
    expect(find.text('Step 39').hitTestable(), findsOneWidget);
  });

  test('shared preferences are read from the daemon and follow another client\'s change', () async {
    final client = FakeSurfaceClient({'generation': 'onRequest', 'automaticRepair': false});
    final notifier = SurfacePreferencesNotifier(client);
    addTearDown(notifier.dispose);
    expect(notifier.state, const SurfacePreferences());

    await notifier.reload();
    expect(
      notifier.state,
      const SurfacePreferences(generation: SurfaceGenerationMode.onRequest, automaticRepair: false),
    );

    client.changedByAnotherClient({'generation': 'off', 'automaticRepair': true});
    await pumpEventQueue();
    expect(notifier.state.generation, SurfaceGenerationMode.off);

    await notifier.set(generation: SurfaceGenerationMode.automatic);
    expect(client.changes, [
      {'generation': 'automatic'},
    ]);
    expect(notifier.state, const SurfacePreferences());
  });

  test('custom scripts default to on, stay off when switched off, also when that cannot be read', () {
    final directory = Directory.systemTemp.createTempSync('piframe-surface-device');
    addTearDown(() => directory.deleteSync(recursive: true));
    final file = File('${directory.path}/surface_device_settings.json');

    final first = SurfaceDeviceSettingsNotifier(storageFile: file);
    expect(first.state.scriptExecution, isTrue);
    expect(first.state.inlineHeight, SurfaceInlineHeight.full);
    expect(first.state.maxActiveRenderers, 3);
    first
      ..setInlineHeight(SurfaceInlineHeight.compact)
      ..setScriptExecution(false);

    final second = SurfaceDeviceSettingsNotifier(storageFile: file).state;
    expect(second.inlineHeight, SurfaceInlineHeight.compact);
    expect(second.scriptExecution, isFalse);
    // What an earlier version saved, without anyone choosing it, does not switch them off.
    file.writeAsStringSync('{"scriptExecution":false}');
    expect(SurfaceDeviceSettingsNotifier(storageFile: file).state.scriptExecution, isTrue);
    for (final damaged in ['', '{"customScripts":fal', '[]']) {
      file.writeAsStringSync(damaged);
      expect(SurfaceDeviceSettingsNotifier(storageFile: file).state.scriptExecution, isFalse, reason: damaged);
    }
  });

  test('the web client keeps device settings and Reduce motion in browser storage', () {
    String? stored;
    final surface = (read: () => stored, write: (String value) => stored = value);
    SurfaceDeviceSettingsNotifier(webStorage: surface).setInlineHeight(SurfaceInlineHeight.tall);
    expect(SurfaceDeviceSettingsNotifier(webStorage: surface).state.inlineHeight, SurfaceInlineHeight.tall);

    String? motion;
    final web = (read: () => motion, write: (String value) => motion = value);
    ReducedMotionSettingsNotifier(webStorage: web).setEnabled(true);
    expect(ReducedMotionSettingsNotifier(webStorage: web).state.enabled, isTrue);
  });
}
