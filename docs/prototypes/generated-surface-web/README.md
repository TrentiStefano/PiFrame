# Generated surface iframe prototype

This is the standalone Flutter web prototype for [PiFrame #307](https://github.com/TrentiStefano/PiFrame/issues/307). It starts in text fallback and mounts a fixed, synthetic queue simulation when the user selects **Start simulation**. The production app keeps custom execution disabled on desktop web and in the iPhone home-screen app.

## Run locally

From the repository root, build the separate Flutter target. This assumes the normal Flutter dependencies are installed and uses the same Playwright installation as the [remote phone check](../../../tools/remote-e2e/README.md).

```sh
cd apps/pi_frame
flutter build web --target tool/generated_surface_web/main.dart --release --no-web-resources-cdn --pwa-strategy=none --output build/generated-surface-web
cd ../..
node tools/generated-surface-web/check.mjs
```

Set `PF_E2E_DIR` if Playwright lives outside its default directory, or `PF_SURFACE_SHOTS` to an existing folder to save real Flutter screenshots. For manual testing, run `node tools/generated-surface-web/serve.mjs` and open the loopback URL it prints.

To test a physical iPhone, copy the [standalone index](../../../tools/generated-surface-web/index.html) and [manifest](../../../tools/generated-surface-web/manifest.json) into the dedicated build output and serve that folder at the root of a separate HTTPS origin reachable by the phone. Use Safari's **Add to Home Screen**, then open the installed prototype. Check the full-screen layout, touch controls inside the frame and Flutter controls around it, theme changes, Stop, Stress test and restart. The sandbox and bridge regressions also need to be rerun in that target before treating its isolation as verified.

## Candidate boundary

The frame uses `srcdoc` and `sandbox="allow-scripts"`, which gives its document an opaque origin. The frame denies resource loads, connections, workers, child frames and form submission through its own content security policy. The host's `frame-src 'none'` policy blocks network navigation in the embedded frame. The tested browser top-level navigation and popup requests are denied by sandbox permissions. [HTML iframe sandbox](https://html.spec.whatwg.org/dev/iframe-embed-object.html), [CSP frame-src](https://developer.mozilla.org/en-US/docs/Web/HTTP/Reference/Headers/Content-Security-Policy/frame-src).

The bridge verifies the opaque sender origin, exact browser window identity and a fresh instance ID on every mount. It accepts a bounded JSON string with exactly four fields, protocol version 1 and either a known status or an integer queue limit in the range 1–5. The frame checks the parent's origin and window identity, and receives only its instance ID, protocol fields and the light or dark preference. The host uses a wildcard target for the opaque frame origin. The fixed fixture has no access to the daemon.

## Observations

| Target | Interaction and denial checks | Workload and teardown | Production execution |
| --- | --- | --- | --- |
| Playwright Chromium 158.0.8127.18 on Windows | Mouse control and theme change passed. Synthetic parent data, storage, cookies, sibling frame, popup, fetch, worker and navigation checks passed. Wrong origin, source, instance and malformed messages were ignored. | Stop, watchdog teardown, fallback and restart passed. The host's largest animation-frame gap was 683 ms in the recorded run. | Disabled |
| Playwright WebKit 27.2 on Windows, iPhone 12 profile at 390 × 844 CSS px | Emulated tap and the same theme, denial and bridge checks passed. | Stop, watchdog teardown, fallback and restart passed. The host's largest animation-frame gap was 729 ms in the recorded run. | Disabled |
| Physical iPhone home-screen app | Pending device verification. | Pending device verification. | Disabled |

The **Stress test** fixture reports that it is busy and executes a bounded 700 ms CPU exercise. The host's 200 ms watchdog could only remove the iframe after the host resumed scheduling work. This demonstrates that the iframe approach as tested cannot enforce an independent CPU deadline. The harness keeps the CPU exercise finite and makes no memory or process-isolation claim.

The screenshots show the running Flutter prototype after changing the local limit to four and the text fallback after the stress watchdog fired.

- Chromium [running simulation](chromium-running.png) and [text fallback](chromium-fallback.png)
- WebKit with emulated iPhone 12 touch [running simulation](webkit-running.png) and [text fallback](webkit-fallback.png)
