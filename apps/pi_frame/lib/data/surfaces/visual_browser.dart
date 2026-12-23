/// Whether [userAgent] is a browser whose isolation of a custom visual was tested: a desktop Chromium or Firefox, or
/// WebKit on an iPhone (docs/prototypes/generated-surface-web/README.md). Safari on a Mac, an iPad, Android browsers and
/// anything unknown are not. Passing this is not enough: the browser also has to pass the run-time check, and an iPhone
/// has to run the home-screen app (`verifiedVisualBackendsProvider`).
bool isTestedVisualBrowser(String userAgent) {
  if (userAgent.contains(RegExp('Android|iPad|iPod'))) return false;
  if (userAgent.contains('iPhone')) return userAgent.contains('AppleWebKit/');
  if (userAgent.contains('Mobile')) return false;
  final chromium = userAgent.contains('Chrome/');
  final firefox = userAgent.contains('Gecko/') && userAgent.contains('Firefox/');
  return chromium || firefox;
}
