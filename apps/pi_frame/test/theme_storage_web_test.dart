// The web client has no ~/.piframe, so its theme choice was dropped and every launch of the home-screen app
// started in PiFrame Dark, while the status bar already showed the theme of the last session. The settings now
// live in the browser's storage.
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame/data/theme/theme_storage.dart';

void main() {
  test('with web storage the theme settings are saved to it and loaded from it at the next launch', () async {
    String? stored;
    final web = (read: () => stored, write: (String value) => stored = value);

    await FileThemeStorage.web(web)
        .saveSettings(const ThemeSettings(activeThemeId: 'nord-dark', defaultLightThemeId: 'rose-pine-dawn'));
    expect(stored, contains('nord-dark'));

    final relaunched = FileThemeStorage.web(web);
    expect(relaunched.loadSettingsSync().activeThemeId, 'nord-dark');
    expect(relaunched.loadSettingsSync().defaultLightThemeId, 'rose-pine-dawn', reason: 'the light button keeps it');
    expect(relaunched.loadActiveThemeIdSync(), 'nord-dark');
  });

  test('saving the active theme keeps the other settings', () async {
    String? stored;
    final storage = FileThemeStorage.web((read: () => stored, write: (value) => stored = value));
    await storage.saveSettings(const ThemeSettings(defaultLightThemeId: 'solar-light'));

    await storage.saveActiveThemeId('catppuccin-mocha');
    expect(storage.loadSettingsSync().activeThemeId, 'catppuccin-mocha');
    expect(storage.loadSettingsSync().defaultLightThemeId, 'solar-light');
  });

  test('unreadable web storage loads the default settings', () {
    final storage = FileThemeStorage.web((read: () => '{not json', write: (_) {}));
    expect(storage.loadSettingsSync(), const ThemeSettings());
  });
}
