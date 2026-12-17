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

  // The home-screen app runs under a translucent status bar, where iOS makes the window 47 px shorter than the
  // screen (797 of 844 px on an iPhone 12) while the page fills it. Flutter in the whole page sizes itself to
  // the window and left an empty band at the bottom, so there it runs in a host as high as the screen. A host
  // gets no keyboard inset from Flutter, so the host shrinks above the keyboard instead. A browser tab keeps
  // the whole page.
  function appHost() {
    try {
      if (!window.matchMedia('(display-mode: standalone)').matches) return undefined;
    } catch (e) {
      return undefined;
    }
    var host = document.getElementById('pf-host');
    if (host) return host;
    host = document.createElement('div');
    host.id = 'pf-host';
    host.style.cssText = 'position:fixed;left:0;top:0;width:100%;height:100lvh';
    document.body.insertBefore(host, document.body.firstChild);
    var vv = window.visualViewport;
    if (vv) {
      var fit = function () {
        var keyboard = window.innerHeight - vv.height;
        host.style.height = keyboard > 1 ? Math.round(document.documentElement.clientHeight - keyboard) + 'px' : '100lvh';
      };
      vv.addEventListener('resize', fit);
      fit();
    }
    return host;
  }

  window.pfLoadApp = function () {
    return _flutter.loader
      .load({
        onEntrypointLoaded: function (engineInitializer) {
          var host = appHost();
          return engineInitializer.initializeEngine(host ? { hostElement: host } : undefined).then(function (appRunner) {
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
