import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import '../../../data/daemon/pcp_client.dart';
import '../../../data/daemon/remote_mode_provider.dart';
import '../../../data/language/language_settings.dart';
import '../../../data/language/strings_settings.dart';
import '../../../data/surfaces/surface_device_settings.dart';
import '../../../data/surfaces/surface_preferences.dart';
import '../../../data/surfaces/visual_sandbox_registry.dart';
import '../../../data/surfaces/windows_visual_host.dart';
import '../../../data/surfaces/windows_visual_providers.dart';
import '../../../ui/frame_section.dart';
import '../../../ui/frame_snack_bar.dart';
import 'settings_common.dart';

/// Generated visuals: what every client shares (the mode, repair) and how this device shows them.
class SurfacesSection extends ConsumerWidget {
  const SurfacesSection({super.key, required this.strings});

  final AppStrings strings;

  Future<void> _set(BuildContext context, WidgetRef ref, {SurfaceGenerationMode? mode, bool? repair}) async {
    try {
      await ref.read(surfacePreferencesProvider.notifier).set(generation: mode, automaticRepair: repair);
    } catch (error) {
      if (context.mounted) {
        FrameSnackBar.show(context, message: strings.surfaceSettingSaveFailed(error), isError: true);
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = context.tokens;
    final text = FrameText.of(context);
    final shared = ref.watch(surfacePreferencesProvider);
    final device = ref.watch(surfaceDeviceSettingsProvider);
    // A paired device in view mode reads the shared preferences but cannot change them.
    final canChange = ref.watch(remoteModeProvider) != RemoteAccessMode.view;
    final registry = ref.watch(visualSandboxRegistryProvider);
    final verified = registry.backends.containsKey(registry.platform);
    // Watching the check runs it, which a device with scripts off does not need.
    final check = device.scriptExecution ? ref.watch(windowsVisualStatusProvider) : null;
    final titleStyle = text.body.copyWith(color: tokens.textPrimary);
    final subtitleStyle = text.caption.copyWith(color: tokens.textMuted);

    return ListView(
      padding: const EdgeInsets.all(FrameSpace.x6),
      children: [
        FrameSection(
          title: strings.surfaceSharedTitle,
          description: strings.surfaceSharedDescription,
          child: Material(
            type: MaterialType.transparency,
            child: Column(
              children: [
                RadioGroup<SurfaceGenerationMode>(
                  groupValue: shared.generation,
                  onChanged: (mode) {
                    if (mode != null && canChange) unawaited(_set(context, ref, mode: mode));
                  },
                  child: Column(
                    children: [
                      for (final mode in SurfaceGenerationMode.values)
                        RadioListTile<SurfaceGenerationMode>(
                          value: mode,
                          enabled: canChange,
                          activeColor: tokens.accent,
                          contentPadding: EdgeInsets.zero,
                          title: Text(strings.surfaceModeTitle(mode), style: titleStyle),
                          subtitle: Text(strings.surfaceModeDescription(mode), style: subtitleStyle),
                        ),
                    ],
                  ),
                ),
                Divider(color: tokens.border, height: 1),
                SwitchListTile(
                  key: const ValueKey('settings-surface-repair'),
                  contentPadding: EdgeInsets.zero,
                  activeThumbColor: tokens.accent,
                  title: Text(strings.surfaceRepairTitle, style: titleStyle),
                  subtitle: Text(strings.surfaceRepairDescription, style: subtitleStyle),
                  value: shared.automaticRepair,
                  onChanged: canChange ? (value) => unawaited(_set(context, ref, repair: value)) : null,
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: FrameSpace.x8),
        FrameSection(
          title: strings.surfaceDeviceTitle,
          description: strings.surfaceDeviceDescription,
          child: Material(
            type: MaterialType.transparency,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(strings.surfaceHeightTitle, style: titleStyle),
                const SizedBox(height: FrameSpace.x2),
                SegmentedButton<SurfaceInlineHeight>(
                  segments: [
                    for (final height in SurfaceInlineHeight.values)
                      ButtonSegment(value: height, label: Text(strings.surfaceHeightLabel(height))),
                  ],
                  selected: {device.inlineHeight},
                  showSelectedIcon: false,
                  onSelectionChanged: (selection) =>
                      ref.read(surfaceDeviceSettingsProvider.notifier).setInlineHeight(selection.single),
                ),
                const SizedBox(height: FrameSpace.x3),
                SwitchListTile(
                  key: const ValueKey('settings-surface-scripts'),
                  contentPadding: EdgeInsets.zero,
                  activeThumbColor: tokens.accent,
                  title: Text(strings.surfaceScriptsTitle, style: titleStyle),
                  subtitle: Text(
                    [
                      if (device.scriptExecution && !verified)
                        strings.surfaceScriptsUnchecked
                      else ...[
                        strings.surfaceScriptsDescription,
                        if (registry.inBrowser) strings.surfaceScriptsNoMemoryLimit,
                      ],
                    ].join(' '),
                    style: subtitleStyle,
                  ),
                  value: device.scriptExecution && verified,
                  // No backend is registered while scripts are off, so switching them on is always possible.
                  onChanged: verified || !device.scriptExecution
                      ? ref.read(surfaceDeviceSettingsProvider.notifier).setScriptExecution
                      : null,
                ),
                if (check != null)
                  buildSettingsInfoRow(tokens, strings.surfaceCheckTitle, switch (check.state) {
                    VisualHostState.checking => strings.surfaceCheckRunning,
                    VisualHostState.verified => strings.surfaceCheckPassed(check.runtime),
                    VisualHostState.failed => strings.surfaceCheckFailed(check.reason),
                  }),
                buildSettingsInfoRow(
                  tokens,
                  strings.surfaceRendererLimitTitle,
                  strings.surfaceRendererLimit(device.maxActiveRenderers),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
