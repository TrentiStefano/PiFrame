import 'package:web/web.dart' as web;

import 'web_reduced_motion_store_stub.dart' show ReducedMotionWebStorage;

export 'web_reduced_motion_store_stub.dart' show ReducedMotionWebStorage;

const _key = 'piframe.reducedMotion';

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

/// The web client has no ~/.piframe, so Reduce motion lives in localStorage.
const ReducedMotionWebStorage platformReducedMotionWebStorage = (read: _read, write: _write);
