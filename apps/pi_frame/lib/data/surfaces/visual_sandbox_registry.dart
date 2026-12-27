import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/session/surface_visual.dart';
import '../platform/home_screen_app.dart';
import 'surface_device_settings.dart';
import 'visual_sandbox.dart';
import 'web_visual_sandbox_stub.dart' if (dart.library.js_interop) 'web_visual_sandbox_html.dart';
import 'windows_visual_providers.dart';

/// Where a client runs. `iphone` is the web app on an iPhone, which has its own evidence.
enum VisualPlatform { windows, macos, linux, web, iphone, other }

/// Why no renderer runs a visual here.
enum VisualUnavailable {
  /// Web and iPhone run canvas visuals only: a script with a document can reach the network there (ADR 0032).
  canvasOnly,

  /// No backend has verified isolation on this platform.
  notVerified,

  /// This device does not allow custom scripts.
  executionOff,
}

/// Which backend is verified on this platform, and why not.
class VisualSandboxRegistry {
  const VisualSandboxRegistry({required this.platform, required this.backends, required this.executionAllowed});

  final VisualPlatform platform;
  final Map<VisualPlatform, VisualSandboxBackend> backends;
  final bool executionAllowed;

  /// Where a browser runs the client: canvas only, and no memory limit (ADR 0032).
  bool get inBrowser => platform == VisualPlatform.web || platform == VisualPlatform.iphone;

  ({VisualSandboxBackend? backend, VisualUnavailable? unavailable}) resolve(VisualKind kind) {
    if (inBrowser && kind == VisualKind.document) return (backend: null, unavailable: VisualUnavailable.canvasOnly);
    // First, because no backend is registered while scripts are off.
    if (!executionAllowed) return (backend: null, unavailable: VisualUnavailable.executionOff);
    final backend = backends[platform];
    if (backend == null) return (backend: null, unavailable: VisualUnavailable.notVerified);
    return (backend: backend, unavailable: null);
  }
}

/// How long a paused renderer off screen is kept for a reader who scrolls back.
const visualIdleTimeout = Duration(seconds: 30);

/// The renderers of this client. A visual off screen may keep its place idle until another one needs it.
class VisualRendererPool extends ChangeNotifier {
  /// Each with how to end it, while it is idle.
  final _holders = <Object, VoidCallback?>{};
  var _disposed = false;

  bool acquire(Object holder, int limit) {
    if (!_holders.containsKey(holder) && _holders.length >= limit) {
      // The one idle for the longest: the map keeps the order in which holders became idle.
      final idle = _holders.entries.where((entry) => entry.value != null).firstOrNull;
      if (idle == null) return false;
      _holders.remove(idle.key);
      idle.value!();
    }
    _holders[holder] = null;
    return true;
  }

  /// [holder] left the screen: [end] is called when another one needs its place.
  void idle(Object holder, VoidCallback end) {
    if (!_holders.containsKey(holder)) return;
    _holders.remove(holder);
    _holders[holder] = end;
    // One that waits for a place can have this one's.
    _announce();
  }

  void release(Object holder) {
    // Releasing happens while widgets are being removed, so the waiting ones are told afterwards.
    if (!_holders.containsKey(holder)) return;
    _holders.remove(holder);
    _announce();
  }

  void _announce() => scheduleMicrotask(() {
    if (!_disposed) notifyListeners();
  });

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

final visualPlatformProvider = Provider<VisualPlatform>((ref) {
  if (kIsWeb) return defaultTargetPlatform == TargetPlatform.iOS ? VisualPlatform.iphone : VisualPlatform.web;
  return switch (defaultTargetPlatform) {
    TargetPlatform.windows => VisualPlatform.windows,
    TargetPlatform.macOS => VisualPlatform.macos,
    TargetPlatform.linux => VisualPlatform.linux,
    _ => VisualPlatform.other,
  };
});

/// The web backend, once this browser passed its check; null where it did not.
final webVisualBackendProvider = FutureProvider<VisualSandboxBackend?>((ref) => verifiedWebVisualSandbox());

/// The verified backends, registered only where custom scripts are allowed: web once the browser passed its check, and
/// Windows once its self-test passed on this device (ADR 0032). On an iPhone only the home-screen app was tested, so a
/// browser tab has none.
final verifiedVisualBackendsProvider = Provider<Map<VisualPlatform, VisualSandboxBackend>>((ref) {
  if (!ref.watch(visualExecutionAllowedProvider)) return const {};
  final platform = ref.watch(visualPlatformProvider);
  final backend = switch (platform) {
    VisualPlatform.windows => ref.watch(windowsVisualSandboxProvider),
    VisualPlatform.web => ref.watch(webVisualBackendProvider).value,
    VisualPlatform.iphone when ref.watch(homeScreenAppProvider) => ref.watch(webVisualBackendProvider).value,
    _ => null,
  };
  return backend == null ? const {} : {platform: backend};
});

/// The local policy, which no shared preference can override.
final visualExecutionAllowedProvider = Provider<bool>(
  (ref) => ref.watch(surfaceDeviceSettingsProvider.select((settings) => settings.scriptExecution)),
);

final visualSandboxRegistryProvider = Provider<VisualSandboxRegistry>(
  (ref) => VisualSandboxRegistry(
    platform: ref.watch(visualPlatformProvider),
    backends: ref.watch(verifiedVisualBackendsProvider),
    executionAllowed: ref.watch(visualExecutionAllowedProvider),
  ),
);

final visualRendererPoolProvider = ChangeNotifierProvider((ref) => VisualRendererPool());
