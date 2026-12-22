import 'package:web/web.dart' as web;

import 'web_surface_device_store_stub.dart' show SurfaceDeviceWebStorage;

export 'web_surface_device_store_stub.dart' show SurfaceDeviceWebStorage;

const _key = 'piframe.surfaceDevice';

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

/// The web client has no ~/.piframe, so the surface settings live in localStorage.
const SurfaceDeviceWebStorage platformSurfaceDeviceWebStorage = (read: _read, write: _write);
