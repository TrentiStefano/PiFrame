import 'package:web/web.dart' as web;

import 'web_nerd_stats_store_stub.dart' show NerdStatsWebStorage;

export 'web_nerd_stats_store_stub.dart' show NerdStatsWebStorage;

const _key = 'piframe.nerdStats';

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

/// The web client (a browser tab or the home-screen app) has no ~/.piframe, so Nerd stats lives in localStorage.
const NerdStatsWebStorage platformNerdStatsWebStorage = (read: _read, write: _write);
