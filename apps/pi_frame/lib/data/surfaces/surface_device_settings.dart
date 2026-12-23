import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../platform/runtime_mode.dart';
import 'web_surface_device_store_stub.dart' if (dart.library.html) 'web_surface_device_store_html.dart';

export 'web_surface_device_store_stub.dart' show SurfaceDeviceWebStorage;

/// The tallest a surface gets in the answer before it scrolls inside its card; [full] never scrolls.
enum SurfaceInlineHeight {
  full(null),
  compact(320),
  medium(480),
  tall(640);

  const SurfaceInlineHeight(this.pixels);

  final double? pixels;
}

/// How many custom renderers one client keeps active by default (ADR 0032).
const defaultMaxActiveRenderers = 3;

/// Whether this version runs custom scripts where a backend is verified. Off until the Windows evidence is reviewed.
const visualExecutionReleased = false;

/// How this device shows generated surfaces. It never leaves the device. Reduced motion is its own device setting
/// (`reducedMotionSettingsProvider`).
@immutable
class SurfaceDeviceSettings {
  /// What the user chose for custom scripts; [scriptExecutionAllowed] decides what happens.
  final bool scriptExecution;
  final SurfaceInlineHeight inlineHeight;
  final int maxActiveRenderers;

  const SurfaceDeviceSettings({
    this.scriptExecution = true,
    this.inlineHeight = SurfaceInlineHeight.full,
    this.maxActiveRenderers = defaultMaxActiveRenderers,
  });

  /// Local safety policy wins over any preference. It is not enough to run a script: the platform also needs a
  /// verified backend (ADR 0032).
  bool get scriptExecutionAllowed => scriptExecution && visualExecutionReleased;

  SurfaceDeviceSettings copyWith({bool? scriptExecution, SurfaceInlineHeight? inlineHeight}) => SurfaceDeviceSettings(
    scriptExecution: scriptExecution ?? this.scriptExecution,
    inlineHeight: inlineHeight ?? this.inlineHeight,
    maxActiveRenderers: maxActiveRenderers,
  );

  Map<String, dynamic> toJson() => {
    'customScripts': scriptExecution,
    'inlineHeight': inlineHeight.name,
    'maxActiveRenderers': maxActiveRenderers,
  };

  factory SurfaceDeviceSettings.fromJson(Map<String, dynamic> json) {
    final renderers = json['maxActiveRenderers'];
    return SurfaceDeviceSettings(
      // On unless switched off here: earlier versions saved `scriptExecution: false` without anyone choosing it.
      scriptExecution: json['customScripts'] != false,
      inlineHeight:
          SurfaceInlineHeight.values.where((height) => height.name == json['inlineHeight']).firstOrNull ??
          SurfaceInlineHeight.full,
      maxActiveRenderers: renderers is int && renderers > 0 ? renderers : defaultMaxActiveRenderers,
    );
  }
}

class SurfaceDeviceSettingsNotifier extends StateNotifier<SurfaceDeviceSettings> {
  final File? _customStorageFile;
  final SurfaceDeviceWebStorage? _webStorage;

  /// [webStorage] is the browser's storage, used instead of ~/.piframe on the web.
  SurfaceDeviceSettingsNotifier({File? storageFile, this._webStorage = platformSurfaceDeviceWebStorage})
    : _customStorageFile = storageFile,
      super(const SurfaceDeviceSettings()) {
    _load();
  }

  File? _storageFile() {
    if (_customStorageFile != null) return _customStorageFile;
    if (!usesHomeDirectoryStorage) return null;
    final env = Platform.environment;
    final home = Platform.isWindows ? (env['USERPROFILE'] ?? 'C:\\Users\\Default') : (env['HOME'] ?? '/tmp');
    return File('$home/.piframe/surface_device_settings.json');
  }

  void _load() {
    try {
      final file = _webStorage == null ? _storageFile() : null;
      final stored = _webStorage?.read() ?? (file != null && file.existsSync() ? file.readAsStringSync() : null);
      final map = jsonDecode(stored ?? '');
      if (map is Map<String, dynamic>) state = SurfaceDeviceSettings.fromJson(map);
    } catch (_) {
      // Nothing saved yet, or unreadable: the defaults apply.
    }
  }

  void _save(SurfaceDeviceSettings next) {
    state = next;
    final value = jsonEncode(next.toJson());
    final web = _webStorage;
    if (web != null) {
      web.write(value);
      return;
    }
    try {
      _storageFile()
        ?..parent.createSync(recursive: true)
        ..writeAsStringSync(value);
    } catch (_) {}
  }

  void setInlineHeight(SurfaceInlineHeight height) => _save(state.copyWith(inlineHeight: height));

  void setScriptExecution(bool value) => _save(state.copyWith(scriptExecution: value));
}

final surfaceDeviceSettingsProvider = StateNotifierProvider<SurfaceDeviceSettingsNotifier, SurfaceDeviceSettings>(
  (ref) => SurfaceDeviceSettingsNotifier(),
);
