/// Non-web builds keep Nerd stats in ~/.piframe/nerd_stats_settings.json.
const NerdStatsWebStorage? platformNerdStatsWebStorage = null;

/// Reads and writes the Nerd stats JSON in the browser's storage.
typedef NerdStatsWebStorage = ({String? Function() read, void Function(String value) write});
