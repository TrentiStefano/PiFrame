import 'dart:js_interop';

// The name is kThemeChromeSetter in theme_chrome.dart: web/index.html defines it in <head>.
@JS('pfSetThemeChrome')
external JSFunction? get _setThemeChrome;

/// Calls the page's setter, which updates theme-color and the page background and remembers the colour for the
/// next launch. A page without it (a test host) is left as it is.
void platformThemeChromeWriter(String color, {required bool dark}) {
  _setThemeChrome?.callAsFunction(null, color.toJS, dark.toJS);
}
