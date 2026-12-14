import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../platform/runtime_mode.dart';
import 'web_nerd_stats_store_stub.dart' if (dart.library.html) 'web_nerd_stats_store_html.dart';

export 'web_nerd_stats_store_stub.dart' show NerdStatsWebStorage;

@immutable
class NerdStatsSettings {
  final bool enabled;

  const NerdStatsSettings({this.enabled = false});

  NerdStatsSettings copyWith({bool? enabled}) {
    return NerdStatsSettings(enabled: enabled ?? this.enabled);
  }

  Map<String, dynamic> toJson() => {'enabled': enabled};

  factory NerdStatsSettings.fromJson(Map<String, dynamic>? json) {
    if (json == null) return const NerdStatsSettings();
    final raw = json['enabled'];
    return NerdStatsSettings(enabled: raw is bool ? raw : false);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is NerdStatsSettings && runtimeType == other.runtimeType && enabled == other.enabled;

  @override
  int get hashCode => enabled.hashCode;

  @override
  String toString() => 'NerdStatsSettings(enabled: $enabled)';
}

class NerdStatsSettingsNotifier extends StateNotifier<NerdStatsSettings> {
  final File? _customStorageFile;
  final NerdStatsWebStorage? _webStorage;

  /// [webStorage] is the browser's storage, used instead of ~/.piframe on the web.
  NerdStatsSettingsNotifier({File? storageFile, NerdStatsWebStorage? webStorage = platformNerdStatsWebStorage})
    : _customStorageFile = storageFile,
      _webStorage = webStorage,
      super(const NerdStatsSettings()) {
    _load();
  }

  File? _getStorageFile() {
    if (_customStorageFile != null) return _customStorageFile;
    if (!usesHomeDirectoryStorage) return null;
    try {
      final env = Platform.environment;
      final home = Platform.isWindows ? (env['USERPROFILE'] ?? 'C:\\Users\\Default') : (env['HOME'] ?? '/tmp');
      final dir = Directory('$home/.piframe');
      if (!dir.existsSync()) {
        dir.createSync(recursive: true);
      }
      return File('${dir.path}/nerd_stats_settings.json');
    } catch (_) {
      return null;
    }
  }

  void _load() {
    final web = _webStorage;
    if (web != null) {
      try {
        final map = jsonDecode(web.read() ?? '');
        if (map is Map<String, dynamic>) state = NerdStatsSettings.fromJson(map);
      } catch (_) {}
      return;
    }
    final file = _getStorageFile();
    if (file != null && file.existsSync()) {
      try {
        final content = file.readAsStringSync();
        final map = jsonDecode(content);
        if (map is Map<String, dynamic>) {
          state = NerdStatsSettings.fromJson(map);
        }
      } catch (_) {}
    }
  }

  void _save() {
    final web = _webStorage;
    if (web != null) {
      web.write(jsonEncode(state.toJson()));
      return;
    }
    final file = _getStorageFile();
    if (file != null) {
      try {
        final parent = file.parent;
        if (!parent.existsSync()) {
          parent.createSync(recursive: true);
        }
        file.writeAsStringSync(jsonEncode(state.toJson()));
      } catch (_) {}
    }
  }

  void setEnabled(bool value) {
    if (state.enabled != value) {
      state = state.copyWith(enabled: value);
      _save();
    }
  }
}

final nerdStatsSettingsProvider = StateNotifierProvider<NerdStatsSettingsNotifier, NerdStatsSettings>((ref) {
  return NerdStatsSettingsNotifier();
});
