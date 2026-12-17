/// Non-web builds keep the layout in ~/.piframe/layout.json.
const LayoutWebStorage? platformLayoutWebStorage = null;

/// Reads and writes the layout JSON in the browser's storage.
typedef LayoutWebStorage = ({String? Function() read, void Function(String value) write});
