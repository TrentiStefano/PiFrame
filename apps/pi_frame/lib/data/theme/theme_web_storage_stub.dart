/// Reads and writes the theme settings JSON in the browser's storage.
typedef ThemeWebStorage = ({String? Function() read, void Function(String value) write});

/// Non-web builds keep the theme settings in ~/.piframe/theme_settings.json.
const ThemeWebStorage? platformThemeWebStorage = null;
