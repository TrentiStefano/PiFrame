import 'package:web/web.dart' as web;

import 'theme_web_storage_stub.dart' show ThemeWebStorage;

export 'theme_web_storage_stub.dart' show ThemeWebStorage;

const _key = 'piframe.theme';

String? _read() {
  try {
    return web.window.localStorage.getItem(_key);
  } catch (_) {
    return null;
  }
}

void _write(String value) {
  try {
    web.window.localStorage.setItem(_key, value);
  } catch (_) {}
}

/// The web client (a browser tab or the home-screen app) has no ~/.piframe, so its theme settings live in
/// localStorage and the next launch opens in the theme the user chose.
const ThemeWebStorage platformThemeWebStorage = (read: _read, write: _write);
