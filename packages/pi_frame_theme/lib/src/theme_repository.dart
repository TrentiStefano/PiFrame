import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'theme_spec.dart';
import 'vscode_theme_converter.dart';

class ThemeRepository {
  final Map<String, ThemeSpec> _rawThemes = {};
  final Map<String, ThemeSpec> _resolvedThemes = {};
  String _activeThemeId = 'piframe-dark';
  final _controller = StreamController<List<ThemeSpec>>.broadcast();
  StreamSubscription<FileSystemEvent>? _watcherSubscription;

  ThemeRepository() {
    _registerBuiltIns();
  }

  void _registerBuiltIns() {
    final darkBuiltIn = ThemeSpec(
      id: 'piframe-dark',
      name: 'PiFrame Dark',
      author: 'PiFrame',
      version: '1.0.0',
      variant: 'dark',
    );
    final lightBuiltIn = ThemeSpec(
      id: 'piframe-light',
      name: 'PiFrame Light',
      author: 'PiFrame',
      version: '1.0.0',
      variant: 'light',
    );

    _rawThemes['piframe-dark'] = darkBuiltIn;
    _rawThemes['piframe-light'] = lightBuiltIn;
    _resolveAll();
  }

  String get activeThemeId => _activeThemeId;
  ThemeSpec get activeTheme => _resolvedThemes[_activeThemeId] ?? _resolvedThemes['piframe-dark']!;

  List<ThemeSpec> get availableThemes => _resolvedThemes.values.toList();
  Stream<List<ThemeSpec>> watch() => _controller.stream;

  bool hasTheme(String id) => _resolvedThemes.containsKey(id) || _rawThemes.containsKey(id);

  void setActiveTheme(String id) {
    if (_resolvedThemes.containsKey(id) && _activeThemeId != id) {
      _activeThemeId = id;
      if (!_controller.isClosed) {
        _controller.add(availableThemes);
      }
    }
  }

  ThemeSpec? registerThemeJson(String jsonString) {
    try {
      final spec = VsCodeThemeConverter.parseAnyThemeJson(jsonString);
      _rawThemes[spec.id] = spec;
      _resolveAll();
      return _resolvedThemes[spec.id] ?? spec;
    } catch (e) {
      debugPrint('Error parsing theme JSON: $e');
      return null;
    }
  }

  void registerTheme(ThemeSpec spec) {
    _rawThemes[spec.id] = spec;
    _resolveAll();
  }

  void _resolveAll() {
    _resolvedThemes.clear();
    for (final id in _rawThemes.keys) {
      _resolvedThemes[id] = _resolveTheme(id, <String>{}, 0);
    }
    if (!_controller.isClosed) {
      _controller.add(availableThemes);
    }
  }

  ThemeSpec _resolveTheme(String id, Set<String> visited, int depth) {
    final raw = _rawThemes[id];
    if (raw == null) {
      return _rawThemes['piframe-dark']!;
    }

    if (raw.extendsTheme == null || raw.extendsTheme!.isEmpty) {
      return raw;
    }

    final parentId = raw.extendsTheme!;
    if (visited.contains(parentId) || depth >= 3) {
      // Cycle or depth limit exceeded
      raw.diagnostics.add(
        'Inheritance cycle or max depth exceeded for theme "$id" extending "$parentId". Aborting inheritance.',
      );
      return raw;
    }

    visited.add(id);
    final parentResolved = _resolveTheme(parentId, visited, depth + 1);
    return ThemeSpec.merge(parentResolved, raw);
  }

  void watchDirectory(Directory dir) {
    if (!dir.existsSync()) return;
    try {
      unawaited(_watcherSubscription?.cancel());
      _watcherSubscription = dir.watch().listen((event) {
        if (event.path.endsWith('.json')) {
          _reloadFromDirectory(dir);
        }
      });
    } catch (e) {
      debugPrint('ThemeDirectory watcher error: $e');
    }
  }

  void _reloadFromDirectory(Directory dir) {
    try {
      final files = dir.listSync().whereType<File>().where((f) => f.path.endsWith('.json'));
      for (final file in files) {
        final content = file.readAsStringSync();
        registerThemeJson(content);
      }
    } catch (e) {
      debugPrint('Failed to reload themes from directory: $e');
    }
  }

  void dispose() {
    unawaited(_watcherSubscription?.cancel());
    unawaited(_controller.close());
  }
}
