/// Non-web builds keep them in ~/.piframe/surface_device_settings.json.
const SurfaceDeviceWebStorage? platformSurfaceDeviceWebStorage = null;

/// Reads and writes the device's generated-surface settings in the browser's storage.
typedef SurfaceDeviceWebStorage = ({String? Function() read, void Function(String value) write});
