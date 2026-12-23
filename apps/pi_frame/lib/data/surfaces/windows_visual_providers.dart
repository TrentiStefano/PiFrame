import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../platform/runtime_mode.dart';
import 'native_surface_view.dart';
import 'windows_visual_host.dart';
import 'windows_visual_sandbox.dart';

/// The shipped helper, or null where there is none: off Windows, in tests and in a build without it.
final surfaceHostLauncherProvider = Provider<SurfaceHostLauncher?>((ref) {
  if (kIsWeb || isRunningUnderTests || !Platform.isWindows) return null;
  final app = File(Platform.resolvedExecutable).parent.path;
  final executable = '$app\\$surfaceHostFolder\\$surfaceHostExecutable';
  return File(executable).existsSync() ? surfaceHostLauncher(executable) : null;
});

/// The check of this device's helper. Reading it starts the check, which runs off the app's own work.
final windowsVisualHostProvider = StateNotifierProvider<WindowsVisualHost, VisualHostStatus>((ref) {
  final host = WindowsVisualHost(
    // Only read where a helper exists (see windowsVisualStatusProvider).
    launch: ref.watch(surfaceHostLauncherProvider)!,
    cache: usesHomeDirectoryStorage
        ? File('${Platform.environment['USERPROFILE'] ?? ''}\\.piframe\\visual_self_test.json')
        : null,
  );
  unawaited(Future<void>.microtask(host.check));
  return host;
});

/// What Settings shows about the check, or null where no helper exists.
final windowsVisualStatusProvider = Provider<VisualHostStatus?>(
  (ref) => ref.watch(surfaceHostLauncherProvider) == null ? null : ref.watch(windowsVisualHostProvider),
);

/// The Windows backend, only while the self-test stands passed.
final windowsVisualSandboxProvider = Provider<WindowsVisualSandbox?>((ref) {
  final status = ref.watch(windowsVisualStatusProvider);
  final launch = ref.watch(surfaceHostLauncherProvider);
  if (launch == null || status == null || status.state != VisualHostState.verified) return null;
  return WindowsVisualSandbox(
    launch: launch,
    runtime: status.runtime,
    parentPid: pid,
    view: (surface, label) => NativeSurfaceView(port: surface, label: label),
    onRuntimeChanged: () => ref.read(windowsVisualHostProvider.notifier).check(),
  );
});
