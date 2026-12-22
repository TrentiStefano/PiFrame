/// Whether [userAgent] is a browser whose isolation of a custom visual was tested: a desktop Chromium or Firefox
/// (docs/prototypes/generated-surface-web/README.md). Safari, every browser of an iPhone or iPad, Android browsers and
/// anything unknown are not. Passing this is not enough: the browser also has to pass the run-time check.
bool isTestedVisualBrowser(String userAgent) {
  if (userAgent.contains(RegExp('Android|Mobile|iPhone|iPad|iPod'))) return false;
  final chromium = userAgent.contains('Chrome/');
  final firefox = userAgent.contains('Gecko/') && userAgent.contains('Firefox/');
  return chromium || firefox;
}
