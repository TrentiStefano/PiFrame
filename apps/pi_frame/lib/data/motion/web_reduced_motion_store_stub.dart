/// Non-web builds keep Reduce motion in ~/.piframe/reduced_motion_settings.json.
const ReducedMotionWebStorage? platformReducedMotionWebStorage = null;

/// Reads and writes the Reduce motion JSON in the browser's storage.
typedef ReducedMotionWebStorage = ({String? Function() read, void Function(String value) write});
