// The iPhone status bar takes its colour from the page's theme-color and background, which were fixed to the
// default dark theme's background (#161c27). They now follow the active theme, while the bar stays opaque, so
// nothing on the page moves.
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame/data/platform/theme_chrome.dart';
import 'package:pi_frame/data/theme/theme_providers.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

ThemeRepository _repository() {
  final repo = ThemeRepository();
  for (final id in ['piframe-dark', 'piframe-light', 'nord-dark']) {
    repo.registerThemeJson(File('assets/themes/$id.json').readAsStringSync());
  }
  return repo..setActiveTheme('piframe-light');
}

void main() {
  test('the page chrome takes the active theme background, and follows a theme change', () {
    final written = <({String color, bool dark})>[];
    final container = ProviderContainer(
      overrides: [
        themeStorageProvider.overrideWithValue(MemoryThemeStorage('piframe-light')),
        themeRepositoryProvider.overrideWithValue(_repository()),
        themeChromeWriterProvider.overrideWithValue(
          (color, {required dark}) => written.add((color: color, dark: dark)),
        ),
      ],
    );
    addTearDown(container.dispose);
    container.listen(themeChromeProvider, (_, _) {});
    expect(written, [(color: '#f1f3f7', dark: false)]);

    container.read(activeThemeSpecProvider.notifier).setTheme('nord-dark');
    container.read(themeChromeProvider);
    expect(written.last, (color: '#2e3440', dark: true));
  });

  test('the home-screen app runs Flutter in a host as high as the screen, not the shorter window', () {
    // On the phone the window is 797 px high on an 844 px screen under the translucent bar (measured), and
    // Flutter in the whole page sizes itself to the window, leaving an empty band at the bottom.
    final bootstrap = File('web/flutter_bootstrap.js').readAsStringSync().replaceAll('\r\n', '\n');
    expect(bootstrap, contains("window.matchMedia('(display-mode: standalone)').matches"));
    expect(bootstrap, contains('initializeEngine(host ? { hostElement: host } : undefined)'));
    expect(bootstrap, contains("host.style.cssText = 'position:fixed;left:0;top:0;width:100%;height:100lvh'"));
    expect(bootstrap, contains('window.innerHeight - vv.height'), reason: 'the host shrinks above the keyboard');
  });

  group('web/index.html', () {
    final html = File('web/index.html').readAsStringSync().replaceAll('\r\n', '\n');
    final head = html.substring(0, html.indexOf('</head>'));

    test('the status bar is translucent, so it shows the strip the app paints and follows a theme at once', () {
      expect(html, contains('<meta name="apple-mobile-web-app-status-bar-style" content="black-translucent">'));
      expect(head, contains('window.$kStatusBarInsetReader = function'));
      expect(head, contains('height:env(safe-area-inset-top, 0px)'));
    });

    test('only the home-screen app is laid out under the bar, over the whole screen, so touches match', () {
      expect(html, contains('user-scalable=no, viewport-fit=cover">'), reason: 'in the HTML, before iOS sizes the page');
      expect(head, contains("if (window.matchMedia('(display-mode: standalone)').matches) {"));
      expect(head, contains("content ? content + ', viewport-fit=cover'"));
      expect(
        head,
        contains('new MutationObserver(ensureCover).observe(document.head'),
        reason: 'Flutter rewrites the viewport meta at startup, which would drop viewport-fit=cover',
      );
      final style = head.substring(head.indexOf('<style>'), head.indexOf('</style>'));
      expect(style, contains('@media (display-mode: standalone) {\n      html, body { height: 100lvh; }'));
    });

    test('restores the last theme colour in <head>, before the page paints, and offers the setter to the app', () {
      final script = head.indexOf('piframe.themeChrome');
      expect(script, greaterThan(0), reason: 'the stored colour is read in <head>');
      expect(head, contains('window.$kThemeChromeSetter = function'));
      expect(head.indexOf('piframe.themeChrome'), lessThan(head.indexOf('<style>')));
    });

    test('paints the page, the splash and the status panel with the theme colour, the dark one only as fallback', () {
      final style = head.substring(head.indexOf('<style>'), head.indexOf('</style>'));
      expect(style, isNot(contains('background-color: #161c27;')));
      expect(style, isNot(contains('background: #161c27;')));
      expect(RegExp(r'background(-color)?: var\(--pf-chrome, #161c27\)').allMatches(style).length, 2);
    });

    test('gives the startup panels dark text once a light theme colour is restored', () {
      final style = head.substring(head.indexOf('<style>'), head.indexOf('</style>'));
      expect(head, contains("root.setAttribute('data-pf-chrome', dark ? 'dark' : 'light');"));
      expect(
        style,
        contains(
          'html[data-pf-chrome="light"] #pf-splash, html[data-pf-chrome="light"] #pf-status { color: #0f172a; }',
        ),
      );
    });
  });
}
