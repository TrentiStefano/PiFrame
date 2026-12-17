import 'package:web/web.dart' as web;

import 'web_layout_store_stub.dart' show LayoutWebStorage;

export 'web_layout_store_stub.dart' show LayoutWebStorage;

const _key = 'piframe.layout';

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

/// The web client (a browser tab or the home-screen app) has no ~/.piframe, so the layout,
/// with the strip position and the last open session, lives in localStorage.
const LayoutWebStorage platformLayoutWebStorage = (read: _read, write: _write);
