{{flutter_js}}
{{flutter_build_config}}

// PiFrame's loader (#230). pair_bootstrap.js injects this script at page start, in parallel with the session
// bootstrap check, so the app downloads and the engine initializes while the check runs. The Dart app itself
// runs only once pair_bootstrap.js opens window.pfLaunchGate: never for an unpaired phone, and never before
// the credential is stored. A failed download is reported to window.pfOnAppLoadFailed, which can call
// window.pfLoadApp again.
(function () {
  function gate() {
    return window.pfLaunchGate || Promise.resolve();
  }

  window.pfLoadApp = function () {
    return _flutter.loader
      .load({
        onEntrypointLoaded: function (engineInitializer) {
          return engineInitializer.initializeEngine().then(function (appRunner) {
            return gate().then(function () {
              return appRunner.runApp();
            });
          });
        }
      })
      .catch(function (err) {
        if (window.pfOnAppLoadFailed) window.pfOnAppLoadFailed(err);
      });
  };

  window.pfLoadApp();
})();
