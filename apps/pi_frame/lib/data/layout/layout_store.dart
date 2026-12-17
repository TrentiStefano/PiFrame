import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../platform/runtime_mode.dart';
import 'web_layout_store_stub.dart' if (dart.library.html) 'web_layout_store_html.dart';

export 'web_layout_store_stub.dart' show LayoutWebStorage;

/// Stores pane visibility, the sessions sidebar width, the single-pane strip's
/// pane and the last open session across restarts: in ~/.piframe/layout.json on the
/// desktop, in the browser's storage on the web. Like the other ~/.piframe preference
/// files, it is disabled under tests unless a file or a web storage is injected.
class LayoutStore {
  LayoutStore._();
  static final LayoutStore instance = LayoutStore._();

  File? _customFile;
  LayoutWebStorage? _webStorage = platformLayoutWebStorage;

  @visibleForTesting
  void setStorageFileForTesting(File? file) => _customFile = file;

  @visibleForTesting
  void setWebStorageForTesting(LayoutWebStorage? storage) => _webStorage = storage ?? platformLayoutWebStorage;

  File? _storageFile() {
    if (_customFile != null) return _customFile;
    if (!usesHomeDirectoryStorage) return null;
    try {
      final env = Platform.environment;
      final home = Platform.isWindows ? (env['USERPROFILE'] ?? 'C:\\Users\\Default') : (env['HOME'] ?? '/tmp');
      final dir = Directory('$home/.piframe');
      if (!dir.existsSync()) dir.createSync(recursive: true);
      return File('${dir.path}/layout.json');
    } catch (_) {
      return null;
    }
  }

  String? _read() {
    final file = _storageFile();
    if (file != null) return file.existsSync() ? file.readAsStringSync() : null;
    return _webStorage?.read();
  }

  Map<String, dynamic> load() {
    try {
      final text = _read();
      if (text == null) return const {};
      final decoded = jsonDecode(text);
      return decoded is Map ? Map<String, dynamic>.from(decoded) : const {};
    } catch (_) {
      return const {};
    }
  }

  void save(Map<String, dynamic> layout) {
    final encoded = jsonEncode(layout);
    final file = _storageFile();
    if (file != null) {
      try {
        file.writeAsStringSync(encoded);
      } catch (_) {}
      return;
    }
    _webStorage?.write(encoded);
  }
}
