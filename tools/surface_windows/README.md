# Windows generated surface prototype

[Issue #306](https://github.com/TrentiStefano/PiFrame/issues/306) evaluates a WebView2 backend using a fixed request queue fixture. Run it from this checkout on x64 Windows with the Evergreen WebView2 Runtime, Windows PowerShell or PowerShell 7, .NET Framework 4.8, Dart from the Flutter SDK, and Microsoft.Web.WebView2 `1.0.1418.22` in the local NuGet cache. The build uses the .NET Framework compiler and the SDK's x64 loader. It builds independently of the daemon.

From the repository root, build and run the real WebView2 checks. They take two to three minutes, use only loopback listeners and synthetic files, and need loopback port 9 to be free.

```powershell
pwsh -NoProfile -File tools/surface_windows/test.ps1
```

The script runs itself again on a private Windows desktop that is never switched to, so no probe window, popup or console appears and nothing takes the focus or the mouse. Probe windows are also off screen and never activated, but running `SurfaceProbe.exe --verify-egress open` directly can still show the popups of its control run. The preview below is a visible window.

Open the standalone Flutter preview with the app's normal Windows runner. This entry point starts without a Pi session or daemon. It initially shows a text summary. **Run local simulation** starts the fixed document and **Light theme** changes its palette. **Stop simulation** closes the renderer and restores the text summary.

```powershell
$helper = (Resolve-Path tools/surface_windows/bin/SurfaceProbe.exe).Path
Push-Location apps/pi_frame
flutter run --no-pub -d windows --target ../../tools/surface_windows/preview.dart --dart-define="SURFACE_PROBE_EXE=$helper"
Pop-Location
```

For the independent WebView2 window, run `tools/surface_windows/bin/SurfaceProbe.exe` after building. Pass `--light` to choose its light palette or `--disabled` to print the readable fallback with WebView2 disabled.

## What the prototype does

The helper process hosts one surface from a unique synthetic origin with a browser profile of its own, and places its window inside the Flutter view. Three things restrict it:

- **Document layer**: a content security policy (`default-src 'none'`, scripts from the synthetic origin only), a request filter that answers every other request with 403, and gates that cancel navigation, frames, new windows, downloads and permission requests.
- **Network layer**: browser switches that send all traffic to a loopback port which the helper holds and never listens on, forbid WebRTC UDP outside a proxy and map every host name to "not found".
- **Job Object**: kill on close, 512 MiB of committed memory for the helper and its browser together, and a hard processor cap of two logical processors. A supervisor replaces the surface with the text fallback when it does not answer for 10 seconds, its process fails, or memory reaches 90% of the limit.

## Evidence

The checks ran against WebView2 Runtime **159.0.4402.72** on Windows 11 with 22 logical processors, at 100% display scale.

The automated checks therefore ran without a visible screen. Every control of the egress probe still reached its listener there. Rendering and input were checked separately in a visible window, once.

Two captures of the running preview, taken from its window with `PrintWindow`: the [dark theme](evidence/embedded-dark.png) right after starting the simulation, and the [light theme](evidence/embedded-light.png) after a mouse click and two Right arrow presses on the slider and then the theme button. The Flutter line under the surface shows the value the bridge delivered. A hit test at the slider returned the WebView2 render window. The [text fallback capture](evidence/flutter-fallback.png) shows the preview before a surface starts.

Each egress path had its own loopback listener and ran arbitrary script in four configurations. With both layers off (the control) every listener below was reached except the service worker's, so silence elsewhere means the path was stopped.

| Path | Document layer alone | Network layer alone | Both |
| :--- | :--- | :--- | :--- |
| fetch (both modes), XHR, WebSocket, EventSource, beacon | blocked | blocked | blocked |
| image, stylesheet, script element, prefetch, hyperlink ping | blocked | blocked | blocked |
| preconnect | **reached** | blocked | blocked |
| dedicated and shared worker, fetch from an `about:blank` frame | blocked | blocked | blocked |
| iframe, download, form post, navigation | **reached** | blocked | blocked |
| popup from script or link, form post to a new window | blocked | blocked | blocked |
| WebRTC: STUN over UDP, TURN over TCP, direct peer candidate | **reached** | blocked | blocked |
| WebTransport | blocked | blocked | blocked |
| service worker registration | no control | no control | no control |

Defects of the earlier prototype that came out of this work and are fixed:

- Its WebRTC switch, `--force-webrtc-ip-handling-policy`, had no effect: UDP reached loopback with every protection on. The working switch is `--webrtc-ip-handling-policy=disable_non_proxied_udp`.
- Its proxy was port 9, which any local program could listen on and so receive a surface's requests. The helper now reserves its own port.
- The embedded view did not work in the Flutter app: the surface stayed one pixel wide and ignored the theme. Dart gives a child process an overlapped input pipe, and the .NET console reader receives neither lines nor end of input from it. The helper now reads that pipe asynchronously, and `pipe_probe.dart` checks it from a Dart parent. The same fix lets the helper exit and remove its profile when the app is killed.

## Verdict per protection

| Protection | Verdict | Evidence and limits |
| :--- | :--- | :--- |
| Bridge and host APIs | verified | Structured objects, unknown actions, out-of-range and fractional values and another instance's messages are discarded. Host objects are off and the helper gets no PiFrame credentials. |
| Separate storage per surface | verified with limits | A second profile could not read the first's `localStorage`. Other storage kinds were not probed. |
| Local files | verified with limits | Fetch, XHR, script, iframe and window of a synthetic file loaded nothing with either layer on. No control reached the file, so this rests on the browser's own rule for `https` pages. |
| Navigation, frames, popups, downloads | verified | Canceled by the gates; the network layer also stops their traffic. |
| Custom URL schemes | verified with limits | The gates canceled a top-level and a frame navigation to an unregistered scheme. This SDK version cannot observe an external launch, and without the gates nothing cancels one. |
| HTTP and WebSocket egress from script | verified with limits | Both layers together block every probed path, and the network layer does so alone. Both are settings inside the browser. |
| WebRTC egress | verified with limits | Only the one browser switch stops it. The document policy does not. |
| DNS lookups | verified with limits | A net log of prefetch, fetch and WebSocket for synthetic names held no system or DNS client lookup. There is no control, because a control would send a real query. |
| Service workers | not verified | Registration never succeeds from the synthetic origin, so nothing proves what a registered worker could reach. |
| Operating system egress policy | not verified (none exists) | No firewall rule or AppContainer. A compromised renderer or browser, or a browser path not probed here, is not contained. |
| Memory budget | verified with limits | With no supervisor, a tight allocation loop was stopped at 512 MiB (the allocation was refused or the renderer failed), and the supervisor replaced a slower one with the fallback. One surface uses about 170 to 230 MiB before any payload; no chart or 3D library was measured. |
| Processor budget | verified | Six busy workers used 2.0 processors against a cap of 2.0. |
| Runaway script and host responsiveness | verified | An endless loop was replaced by the fallback after 10 seconds and the browser process exited. The helper's UI thread never missed more than about half a second. |
| Fallback | verified | Printed when disabled, on startup failure and after termination. The preview shows its text summary when the helper exits. |
| Leftover profiles | verified | A killed helper leaves its profile; the next one removes it and leaves a running helper's profile alone. |
| Embedded view in Flutter | verified with limits | Rendering, theme, mouse and arrow keys work. The surface is a native child window above the Flutter view, so nothing Flutter draws can cover it. Focus traversal with Tab, screen readers, other display scales and scrolling were not checked. |

## Isolation decision

Keep generated code disabled in the production app. Nothing here enables it: the preview hosts its bundled fixture, with no payload input, registration or access to PiFrame history.

Windows can be considered for custom visuals on the strength of two browser-level layers and the Job Object. It does not meet a requirement for egress blocking enforced by the operating system: that is not present.

## What #324 must do to rely on this

The product renderer built from this list, with its own probes, is in
[apps/surface_host_windows](../../apps/surface_host_windows/README.md).

1. Run one helper process per surface, so that each has its own profile and budgets. Three active renderers can then commit up to 1.5 GiB; measure real payloads with the pinned libraries before keeping 512 MiB each.
2. Keep both layers. Serve generated documents and pinned libraries only from the synthetic origin, and keep `default-src 'none'` with no `connect-src` or `worker-src`. Inline or generated script needs a different `script-src` than the one tested, so rerun the probes with the payload served that way.
3. Check the network layer on the installed runtime before enabling: the Evergreen runtime updates itself and Chromium switches carry no compatibility promise. Run at least the STUN and HTTP listener probes at startup, or after a runtime version change, and fall back when either is reached.
4. Start the helper with a minimal environment, as the preview does, so that no `WEBVIEW2_*` variable changes the browser arguments. Policy set in the registry can still add arguments, which item 3 detects only for the paths it probes.
5. Never let a surface cover trusted controls. Hide it or show a static image while a dialog, menu or tooltip overlaps it or it scrolls out of view. Show the confirmation of an outgoing action outside the surface's rectangle.
6. Ship the helper and the SDK files with the installer, without the `--verify-*` and `--hold` switches, and treat any helper exit as the fallback.
7. Close the limits above that the feature needs: keyboard focus and screen reader access, display scaling, and resize and scroll behaviour in the transcript.
